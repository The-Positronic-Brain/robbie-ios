import Foundation

/**
 What this phone remembers between connections (spec §17.1): a cache, not a replica. The notes
 and transcripts a person has looked at, the inbox, and the missions. Text only, never audio.
 */
public actor NoteCache {

    public static let noteLimit = 50
    public static let openedLimit = 50
    public static let notificationLimit = 100

    private struct Note: Codable {
        var note: AudioEvidence
        var occurredAtEpochMs: Int64
    }

    private struct Notice: Codable {
        var notification: BrainNotification
        var createdAtEpochMs: Int64
        var readAtEpochMs: Int64?
        var postedAtEpochMs: Int64?
    }

    private struct Mission: Codable {
        var id: String
        var title: String
        var state: String
        var spaceId: String?
    }

    private struct Item: Codable {
        var accountId: String
        var item: NoteListItem
        var capturedAtEpochMs: Int64
        var detail: NoteDetail?
        var openedAtEpochMs: Int64?
    }

    private struct Contents: Codable {
        var notes: [String: Note] = [:]
        var transcripts: [String: [TranscriptSegment]] = [:]
        var notifications: [String: Notice] = [:]
        var missions: [String: Mission] = [:]
        /// Keyed by account and then note id.
        var items: [String: [String: Item]] = [:]
    }

    private let file: URL?
    private let readable: @Sendable () -> Bool
    private let visible: @Sendable () -> Set<String>?
    private let now: @Sendable () -> Int64
    private var contents = Contents()

    /// `file` nil keeps it in memory.
    public init(
        file: URL?,
        readable: @escaping @Sendable () -> Bool = { true },
        visible: @escaping @Sendable () -> Set<String>? = { nil },
        now: @escaping @Sendable () -> Int64 = { epochMillis(Date()) }
    ) {
        self.file = file
        self.readable = readable
        self.visible = visible
        self.now = now
        if let file {
            StoreFile.prepare(file.deletingLastPathComponent())
            if let data = try? Data(contentsOf: file),
               let stored = try? JSONDecoder().decode(Contents.self, from: data) {
                contents = stored
            }
        }
    }

    private func storable(_ spaceId: String?) -> Bool {
        guard let visible = visible() else { return true }
        return spaceId.map(visible.contains) ?? false
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(contents) else { return }
        try? StoreFile.write(data, to: file)
    }

    private func pruneTranscripts() {
        let kept = Set(contents.notes.keys).union(contents.items.values.flatMap(\.keys))
        contents.transcripts = contents.transcripts.filter { kept.contains($0.key) }
    }

    // MARK: Voice notes

    public func putNotes(spaceIds: [String], _ notes: [AudioEvidence]) {
        for note in notes where storable(note.spaceId) {
            contents.notes[note.id] = Note(note: note, occurredAtEpochMs: epochMillis(of: note.occurredAt ?? note.createdAt))
        }
        let keep = Set(notes.map(\.id)), asked = Set(spaceIds)
        contents.notes = contents.notes.filter { keep.contains($0.key) || !asked.contains($0.value.note.spaceId) }
        pruneTranscripts()
        save()
    }

    public func notes(limit: Int = .max) -> [AudioEvidence] {
        guard readable() else { return [] }
        return contents.notes.values.sorted { $0.occurredAtEpochMs > $1.occurredAtEpochMs }.prefix(limit).map(\.note)
    }

    // MARK: All notes

    /// Returns the saved notes that should have been in the page and were not.
    @discardableResult
    public func putNoteItems(
        account: String, spaceId: String, _ items: [NoteListItem], complete: Bool = true, authoritative: Bool = true
    ) -> [String] {
        guard storable(spaceId) else { return [] }
        let saved = contents.items[account]?.filter { $0.value.item.spaceId == spaceId } ?? [:]
        let fresh = items.filter { $0.spaceId == spaceId }.map { note in
            Item(
                accountId: account, item: note, capturedAtEpochMs: epochMillis(of: note.capturedAt),
                detail: saved[note.id]?.detail, openedAtEpochMs: saved[note.id]?.openedAtEpochMs
            )
        }
        let listed = Set(fresh.map(\.item.id))
        let oldest = fresh.map(\.capturedAtEpochMs).min()
        let kept = saved.values
            .filter { $0.openedAtEpochMs != nil && !listed.contains($0.item.id) }
            .filter { row in
                if !authoritative { return true }
                guard !complete, let oldest else { return false }
                return row.capturedAtEpochMs <= oldest
            }
            .sorted { ($0.openedAtEpochMs ?? 0) > ($1.openedAtEpochMs ?? 0) }
            .prefix(Self.openedLimit)
        var mine = contents.items[account]?.filter { $0.value.item.spaceId != spaceId } ?? [:]
        for row in fresh + Array(kept) { mine[row.item.id] = row }
        contents.items[account] = mine
        pruneTranscripts()
        save()
        guard authoritative else { return [] }
        return saved.values
            .filter { row in
                if listed.contains(row.item.id) { return false }
                if complete { return true }
                guard let oldest else { return false }
                return row.capturedAtEpochMs > oldest
            }
            .map(\.item.id)
    }

    /// Marks a note as opened, so that it stays readable offline past the newest page.
    public func putOpened(account: String, _ note: NoteListItem) {
        guard storable(note.spaceId) else { return }
        var row = contents.items[account]?[note.id] ?? Item(
            accountId: account, item: note, capturedAtEpochMs: epochMillis(of: note.capturedAt)
        )
        row.openedAtEpochMs = now()
        contents.items[account, default: [:]][note.id] = row
        save()
    }

    public func rename(account: String, id: String, to name: NoteName) {
        guard readable() else { return }
        contents.items[account]?[id]?.item.title = name.title
        contents.items[account]?[id]?.item.titleIsAuto = name.titleIsAuto
        contents.items[account]?[id]?.detail?.title = name.title
        contents.items[account]?[id]?.detail?.titleIsAuto = name.titleIsAuto
        save()
    }

    public func forgetNote(account: String, id: String) {
        contents.items[account]?.removeValue(forKey: id)
        contents.notes.removeValue(forKey: id)
        contents.transcripts.removeValue(forKey: id)
        save()
    }

    public func forgetNotifications() {
        contents.notifications = [:]
        save()
    }

    public func forgetMission(_ id: String) {
        contents.missions.removeValue(forKey: id)
        save()
    }

    /// Asks about opened notes the listing no longer shows; a 404 forgets one.
    /// Returns those forgotten.
    @discardableResult
    public func forgetDeleted(
        account: String, listed: Set<String>, check: @Sendable (String) async throws -> Void
    ) async -> [String] {
        var gone: [String] = []
        let outside = savedRows(account).filter { $0.openedAtEpochMs != nil && !listed.contains($0.item.id) }
        for row in outside {
            do {
                try await check(row.item.id)
            } catch let error as BrainError where error.status == 404 {
                forgetNote(account: account, id: row.item.id)
                gone.append(row.item.id)
            } catch {
                return gone
            }
        }
        return gone
    }

    private func savedRows(_ account: String) -> [Item] {
        guard readable(), let rows = contents.items[account] else { return [] }
        return rows.values.filter { storable($0.item.spaceId) }.sorted { $0.capturedAtEpochMs > $1.capturedAtEpochMs }
    }

    public func noteItems(account: String) -> [NoteListItem] { savedRows(account).map(\.item) }

    public func putNoteDetail(account: String, _ detail: NoteDetail) {
        guard storable(detail.spaceId) else { return }
        var row = contents.items[account]?[detail.id] ?? Item(
            accountId: account,
            // No preview: only the server makes one, from redacted text.
            item: NoteListItem(
                id: detail.id, spaceId: detail.spaceId, kind: detail.kind, title: detail.title,
                titleIsAuto: detail.titleIsAuto, capturedAt: detail.capturedAt,
                ingestState: detail.ingestState, claims: detail.claims
            ),
            capturedAtEpochMs: epochMillis(of: detail.capturedAt)
        )
        // Text not yet scanned for secrets is shown while online and never stored.
        var stored = detail
        stored.unprocessedText = nil
        row.detail = stored
        row.openedAtEpochMs = now()
        contents.items[account, default: [:]][detail.id] = row
        save()
    }

    public func noteDetails(account: String) -> [String: NoteDetail] {
        Dictionary(savedRows(account).compactMap { row in row.detail.map { ($0.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Transcripts

    public func putTranscript(_ detail: AudioEvidenceDetail) {
        guard storable(detail.spaceId) else { return }
        contents.transcripts[detail.id] = detail.transcript
        save()
    }

    public func transcript(_ evidenceId: String) -> [TranscriptSegment]? {
        readable() ? contents.transcripts[evidenceId] : nil
    }

    public func applyCorrectionLocally(_ evidenceId: String, _ patches: [TranscriptPatch]) {
        guard let current = transcript(evidenceId) else { return }
        contents.transcripts[evidenceId] = applyCorrection(current, patches)
        save()
    }

    // MARK: Missions

    public func putMissions(_ missions: [MissionListItem]) {
        contents.missions = [:]
        for mission in missions where storable(mission.spaceId) {
            contents.missions[mission.id] = Mission(
                id: mission.id, title: mission.title, state: mission.state, spaceId: mission.spaceId
            )
        }
        save()
    }

    public func missions() -> [MissionListItem] {
        guard readable() else { return [] }
        return contents.missions.values.sorted { $0.title < $1.title }
            .map { MissionListItem(id: $0.id, title: $0.title, state: $0.state, spaceId: $0.spaceId) }
    }

    // MARK: Inbox

    private var newestNotices: [Notice] {
        contents.notifications.values.sorted { $0.createdAtEpochMs > $1.createdAtEpochMs }
    }

    public func putNotifications(_ notifications: [BrainNotification]) {
        for notification in notifications where notification.spaceId == nil || storable(notification.spaceId) {
            let local = contents.notifications[notification.id]
            contents.notifications[notification.id] = Notice(
                notification: notification,
                createdAtEpochMs: epochMillis(of: notification.createdAt),
                // The server's mark wins, and a local one survives its absence.
                readAtEpochMs: notification.readAt.map { epochMillis(of: $0) } ?? local?.readAtEpochMs,
                postedAtEpochMs: local?.postedAtEpochMs
            )
        }
        for old in newestNotices.dropFirst(Self.notificationLimit) {
            contents.notifications.removeValue(forKey: old.notification.id)
        }
        save()
    }

    public func markPosted(_ ids: [String]) {
        for id in ids { contents.notifications[id]?.postedAtEpochMs = now() }
        save()
    }

    public func notPostedYet(_ notifications: [BrainNotification]) -> [BrainNotification] {
        notifications.filter { contents.notifications[$0.id]?.postedAtEpochMs == nil }
    }

    private func stored(_ limit: Int) -> [BrainNotification] {
        newestNotices.prefix(limit).map { row in
            var notification = row.notification
            if let readAt = row.readAtEpochMs { notification.readAt = isoInstant(millis: readAt) }
            return notification
        }
    }

    public func notifications(limit: Int = NoteCache.notificationLimit) -> [BrainNotification] {
        readable() ? stored(limit) : []
    }

    public func unreadCount() -> Int {
        readable() ? contents.notifications.values.filter { $0.readAtEpochMs == nil }.count : 0
    }

    /// Nil marks everything.
    public func markRead(_ ids: [String]?) {
        for id in ids ?? Array(contents.notifications.keys)
        where contents.notifications[id]?.readAtEpochMs == nil {
            contents.notifications[id]?.readAtEpochMs = now()
        }
        save()
    }

    // MARK: Leaving

    public func keepOnly(_ spaceIds: Set<String>) {
        contents.notes = contents.notes.filter { spaceIds.contains($0.value.note.spaceId) }
        for (account, rows) in contents.items {
            contents.items[account] = rows.filter { spaceIds.contains($0.value.item.spaceId) }
        }
        pruneTranscripts()
        contents.missions = contents.missions.filter { $0.value.spaceId.map(spaceIds.contains) ?? false }
        contents.notifications = contents.notifications.filter {
            $0.value.notification.spaceId.map(spaceIds.contains) ?? true
        }
        save()
    }

    public func clear() {
        contents = Contents()
        save()
    }
}

/**
 The one lock around the cache, and the question every late answer must pass inside it: is this
 still the same pairing, and can the person still see what they could when it was asked?
 */
public final class CacheFence: Sendable {
    private let pairing: @Sendable () -> Int64
    private let membership: @Sendable () -> Int64
    private let mutex = AsyncLock()

    public init(pairing: @escaping @Sendable () -> Int64, membership: @escaping @Sendable () -> Int64) {
        self.pairing = pairing
        self.membership = membership
    }

    /// `version` nil for writes that do not depend on a space list.
    public func holds(_ started: Int64, _ version: Int64? = nil) -> Bool {
        started == pairing() && (version == nil || version == membership())
    }

    public func locked(_ body: @Sendable () async -> Void) async {
        await mutex.lock()
        await body()
        await mutex.unlock()
    }

    public func write(_ started: Int64, _ version: Int64? = nil, _ body: @Sendable () async -> Void) async {
        await locked { if holds(started, version) { await body() } }
    }
}
