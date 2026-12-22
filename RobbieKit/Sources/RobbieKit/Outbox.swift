import Foundation

/**
 The offline outbox (spec §17.1 `pending_outbox`, §17.3).

 A recording becomes a row here the instant the microphone stops, before any network call is
 attempted. `uploadId` is persisted as soon as the session is opened, so a force-quit mid-upload
 resumes that session; `sentBytes` is a hint for progress only, the server's answer decides.
 */
public struct OutboxNote: Codable, Sendable, Identifiable, Equatable {

    public enum State: String, Codable, Sendable {
        case pending
        case sending
        case sent
        /// Terminal. The server refused in a way that repeating cannot fix.
        case refused
    }

    /// Generated on the device; also the recording's file name.
    public var id: String
    /// The name inside the recordings directory: iOS moves an app's container between launches.
    public var fileName: String
    public var mediaType: String
    public var byteSize: Int64
    /// SHA-256. The server refuses a mismatch at completion.
    public var contentHash: String
    public var durationMs: Int64
    /// Empty means not decided yet: kept, not sent.
    public var spaceId: String
    public var title: String?
    public var diarize: Bool
    /// When it was said, not when it was sent.
    public var recordedAtEpochMs: Int64
    public var uploadId: String?
    public var sentBytes: Int64
    public var state: State
    public var attempts: Int
    public var lastError: String?
    public var evidenceId: String?
    /// Whose it is. Nil only for rows written before accounts were recorded.
    public var accountId: String?
    /// The server's note list has shown it, so this row no longer has to stand in for it.
    public var listed: Bool
    /// The mission it was recorded for.
    public var missionId: String?

    public var recordedAt: Date { Date(timeIntervalSince1970: Double(recordedAtEpochMs) / 1000) }
    public var isQueued: Bool { state == .pending || state == .sending }

    /// No upload of it has started, so what it is sent as can still change.
    public var awaitsUpload: Bool { uploadId == nil && (state == .pending || state == .refused) }

    public init(
        id: String = UUID().uuidString.lowercased(),
        fileName: String,
        mediaType: String,
        byteSize: Int64,
        contentHash: String,
        durationMs: Int64,
        spaceId: String,
        title: String? = nil,
        diarize: Bool = false,
        recordedAtEpochMs: Int64,
        uploadId: String? = nil,
        sentBytes: Int64 = 0,
        state: State = .pending,
        attempts: Int = 0,
        lastError: String? = nil,
        evidenceId: String? = nil,
        accountId: String? = nil,
        listed: Bool = false,
        missionId: String? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.mediaType = mediaType
        self.byteSize = byteSize
        self.contentHash = contentHash
        self.durationMs = durationMs
        self.spaceId = spaceId
        self.title = title
        self.diarize = diarize
        self.recordedAtEpochMs = recordedAtEpochMs
        self.uploadId = uploadId
        self.sentBytes = sentBytes
        self.state = state
        self.attempts = attempts
        self.lastError = lastError
        self.evidenceId = evidenceId
        self.accountId = accountId
        self.listed = listed
        self.missionId = missionId
    }

    private enum CodingKeys: String, CodingKey {
        case id, fileName, mediaType, byteSize, contentHash, durationMs, spaceId, title, diarize
        case recordedAtEpochMs, uploadId, sentBytes, state, attempts, lastError, evidenceId
        case accountId, listed, missionId
        /// What the first iOS app wrote instead of `recordedAtEpochMs`.
        case recordedAt
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        fileName = try values.decode(String.self, forKey: .fileName)
        mediaType = try values.decode(String.self, forKey: .mediaType)
        byteSize = try values.decode(Int64.self, forKey: .byteSize)
        contentHash = try values.decode(String.self, forKey: .contentHash)
        durationMs = try values.decode(Int64.self, forKey: .durationMs)
        spaceId = try values.decode(String.self, forKey: .spaceId)
        title = try values.decodeIfPresent(String.self, forKey: .title)
        diarize = try values.decodeIfPresent(Bool.self, forKey: .diarize) ?? false
        if let millis = try values.decodeIfPresent(Int64.self, forKey: .recordedAtEpochMs) {
            recordedAtEpochMs = millis
        } else {
            recordedAtEpochMs = epochMillis(of: try values.decode(String.self, forKey: .recordedAt))
        }
        uploadId = try values.decodeIfPresent(String.self, forKey: .uploadId)
        sentBytes = try values.decodeIfPresent(Int64.self, forKey: .sentBytes) ?? 0
        state = try values.decode(State.self, forKey: .state)
        attempts = try values.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        lastError = try values.decodeIfPresent(String.self, forKey: .lastError)
        evidenceId = try values.decodeIfPresent(String.self, forKey: .evidenceId)
        accountId = try values.decodeIfPresent(String.self, forKey: .accountId)
        // A row from before this field: what was already sent has long been listed.
        listed = try values.decodeIfPresent(Bool.self, forKey: .listed) ?? (state == .sent)
        missionId = try values.decodeIfPresent(String.self, forKey: .missionId)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(fileName, forKey: .fileName)
        try values.encode(mediaType, forKey: .mediaType)
        try values.encode(byteSize, forKey: .byteSize)
        try values.encode(contentHash, forKey: .contentHash)
        try values.encode(durationMs, forKey: .durationMs)
        try values.encode(spaceId, forKey: .spaceId)
        try values.encodeIfPresent(title, forKey: .title)
        try values.encode(diarize, forKey: .diarize)
        try values.encode(recordedAtEpochMs, forKey: .recordedAtEpochMs)
        try values.encodeIfPresent(uploadId, forKey: .uploadId)
        try values.encode(sentBytes, forKey: .sentBytes)
        try values.encode(state, forKey: .state)
        try values.encode(attempts, forKey: .attempts)
        try values.encodeIfPresent(lastError, forKey: .lastError)
        try values.encodeIfPresent(evidenceId, forKey: .evidenceId)
        try values.encodeIfPresent(accountId, forKey: .accountId)
        try values.encode(listed, forKey: .listed)
        try values.encodeIfPresent(missionId, forKey: .missionId)
    }
}

// MARK: - Files

/// The JSON files behind the queues and the cache: atomic, readable while the phone is locked.
enum StoreFile {
    static func prepare(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(iOS) || os(watchOS) || os(tvOS)
        // A background upload runs while the phone is locked, so not `.complete`.
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: directory.path
        )
        #endif
    }

    static func write(_ data: Data, to url: URL) throws {
        #if os(iOS) || os(watchOS) || os(tvOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /**
     The rows of a manifest, one by one, so that one that cannot be read does not take the queue
     with it. Nil when the file cannot be read now (as before the first unlock) or cannot be set
     aside: nothing may be written over it then. A damaged manifest is copied aside, under a name
     nothing else holds, before the caller writes what was recovered over it.
     */
    static func readRows<Row: Decodable>(_ type: Row.Type, from url: URL) -> (rows: [Row], damaged: Bool)? {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return ([], false) }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        let whole = try? decoder.decode([Lossy<Row>].self, from: data)
        if let whole, whole.allSatisfy({ $0.value != nil }) { return (whole.compactMap(\.value), false) }

        guard setAside(data, of: url) else { return nil }
        if let whole { return (whole.compactMap(\.value), true) }
        return (objects(in: data).compactMap { try? decoder.decode(Row.self, from: $0) }, true)
    }

    /// Keeps a copy of a damaged file under a name nothing else holds.
    static func setAside(_ data: Data, of url: URL) -> Bool {
        var aside = url.appendingPathExtension("unreadable")
        var number = 1
        while FileManager.default.fileExists(atPath: aside.path) {
            number += 1
            aside = url.appendingPathExtension("unreadable-\(number)")
        }
        return (try? write(data, to: aside)) != nil
    }

    /// The complete objects directly inside an array that does not parse as a whole.
    private static func objects(in data: Data) -> [Data] {
        var found: [Data] = []
        var depth = 0
        var start = data.startIndex
        var quoted = false
        var escaped = false
        for index in data.indices {
            let byte = data[index]
            if quoted {
                if escaped { escaped = false }
                else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { quoted = false }
            } else if byte == UInt8(ascii: "\"") {
                quoted = true
            } else if byte == UInt8(ascii: "{") {
                if depth == 0 { start = index }
                depth += 1
            } else if byte == UInt8(ascii: "}"), depth > 0 {
                depth -= 1
                if depth == 0 { found.append(data[start...index]) }
            }
        }
        return found
    }

    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }
}

/// The queue's file is there but cannot be read now, so nothing can be added to it.
struct StoreUnavailable: Error, LocalizedError {
    var errorDescription: String? { "The queue on this phone cannot be read right now. Try again." }
}

/// Observers of a store: each gets the latest snapshot, at once and after every change.
struct Watchers<Value: Sendable> {
    private var continuations: [UUID: AsyncStream<Value>.Continuation] = [:]

    mutating func stream(_ current: Value, onTermination: @escaping @Sendable (UUID) -> Void) -> AsyncStream<Value> {
        let token = UUID()
        let (stream, continuation) = AsyncStream<Value>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.yield(current)
        continuation.onTermination = { _ in onTermination(token) }
        continuations[token] = continuation
        return stream
    }

    mutating func remove(_ token: UUID) { continuations.removeValue(forKey: token) }

    func send(_ value: Value) {
        for continuation in continuations.values { continuation.yield(value) }
    }
}

// MARK: - Store

/**
 The recordings queue on disk: one JSON manifest rewritten atomically, the recordings as sibling
 files. Android's `OutboxDao`.
 */
public actor OutboxStore {

    public nonisolated let directory: URL
    /// Held around each chunk on its way, so that a deletion never runs beside one.
    public nonisolated let sending = AsyncLock()
    private let manifest: URL
    /// Empty, and never saved, while the manifest cannot be read.
    private var notes: [OutboxNote]
    private var readable: Bool
    private var watchers = Watchers<[OutboxNote]>()

    public init(directory: URL) {
        self.directory = directory
        self.manifest = directory.appendingPathComponent("outbox.json")
        StoreFile.prepare(directory)
        let found = Self.load(manifest, in: directory)
        self.notes = found ?? []
        self.readable = found != nil
    }

    private static func load(_ manifest: URL, in directory: URL) -> [OutboxNote]? {
        guard let found = StoreFile.readRows(OutboxNote.self, from: manifest) else { return nil }
        if !found.damaged { return found.rows }
        let rows = found.rows + orphans(in: directory, known: found.rows)
        if let data = try? JSONEncoder().encode(rows) { try? StoreFile.write(data, to: manifest) }
        return rows
    }

    /// Recordings whose rows were lost with the manifest. Whose they are is unknown, so they are
    /// kept unsent for the person to claim or delete.
    private static func orphans(in directory: URL, known: [OutboxNote]) -> [OutboxNote] {
        let types = ["m4a": "audio/mp4", "caf": "audio/x-caf", "ogg": "audio/ogg", "aac": "audio/aac"]
        let files = FileManager.default
        let taken = Set(known.map(\.fileName))
        let names = (try? files.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.sorted().compactMap { name in
            let file = directory.appendingPathComponent(name)
            let id = file.deletingPathExtension().lastPathComponent
            // One with a note beside it is still being recorded or filed.
            guard let mediaType = types[file.pathExtension], !taken.contains(name),
                  !names.contains("\(id).rec"),
                  let attributes = try? files.attributesOfItem(atPath: file.path),
                  let size = (attributes[.size] as? NSNumber)?.int64Value, size > 0,
                  let hash = try? sha256Of(fileAt: file)
            else { return nil }
            let written = attributes[.modificationDate] as? Date ?? Date()
            return OutboxNote(
                id: id, fileName: name, mediaType: mediaType, byteSize: size, contentHash: hash,
                durationMs: 0, spaceId: "", recordedAtEpochMs: epochMillis(written)
            )
        }
    }

    /// Reads the manifest if it could not be read before.
    @discardableResult
    private func open() -> Bool {
        if readable { return true }
        guard let found = Self.load(manifest, in: directory) else { return false }
        notes = found
        readable = true
        watchers.send(all())
        return true
    }

    public nonisolated func fileURL(for note: OutboxNote) -> URL {
        directory.appendingPathComponent(note.fileName)
    }

    /// Every row, newest first.
    public func all() -> [OutboxNote] {
        open()
        return notes.sorted { $0.recordedAtEpochMs > $1.recordedAtEpochMs }
    }

    /// What to send next, oldest first. `sending` rows too: a killed upload leaves one behind.
    public func pending() -> [OutboxNote] {
        open()
        return notes.filter(\.isQueued).sorted { $0.recordedAtEpochMs < $1.recordedAtEpochMs }
    }

    public func changes() -> AsyncStream<[OutboxNote]> {
        watchers.stream(all()) { [weak self] token in Task { await self?.unwatch(token) } }
    }

    private func unwatch(_ token: UUID) { watchers.remove(token) }

    /// Returns only once the row is on disk; an id already queued is left alone.
    public func insert(_ note: OutboxNote) throws {
        guard open() else { throw StoreUnavailable() }
        if notes.contains(where: { $0.id == note.id }) { return }
        notes.append(note)
        do {
            try save()
        } catch {
            notes.removeAll { $0.id == note.id }
            throw error
        }
    }

    public func markSession(id: String, uploadId: String) {
        update(id) { $0.uploadId = uploadId; $0.state = .sending }
    }

    public func markProgress(id: String, sent: Int64) {
        update(id) { $0.sentBytes = sent }
    }

    /// False when the sent state could not be saved; the row is then left as it was, and the
    /// audio must stay.
    @discardableResult
    public func markSent(id: String, evidenceId: String) -> Bool {
        guard open() else { return false }
        guard let before = notes.first(where: { $0.id == id }) else { return true }
        let saved = update(id) {
            $0.state = .sent
            $0.evidenceId = evidenceId
            $0.sentBytes = $0.byteSize
            $0.lastError = nil
        }
        if !saved, let index = notes.firstIndex(where: { $0.id == id }) {
            notes[index] = before
            watchers.send(all())
        }
        return saved
    }

    public func markFailure(id: String, state: OutboxNote.State, error: String) {
        update(id) {
            $0.state = state
            $0.attempts += 1
            $0.lastError = error
        }
    }

    public func setListed(id: String) { update(id) { $0.listed = true } }
    func setDuration(id: String, ms: Int64) { update(id) { $0.durationMs = ms } }
    public func claim(id: String, accountId: String) { update(id) { $0.accountId = accountId } }
    public func setSpace(id: String, spaceId: String) { update(id) { $0.spaceId = spaceId } }
    public func clearTitle(id: String) { update(id) { $0.title = nil } }

    /// Forgets the row. The audio is the caller's to delete: see `discard`.
    public func delete(id: String) {
        open()
        guard notes.contains(where: { $0.id == id }) else { return }
        notes.removeAll { $0.id == id }
        try? save()
    }

    /// Row and audio together.
    public func discard(id: String) {
        discardRecording(id: id)
        delete(id: id)
    }

    /// The recording, what was written beside it, and its row.
    public func erase(id: String) {
        open()
        guard let note = notes.first(where: { $0.id == id }) else { return }
        let file = fileURL(for: note)
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: file.deletingPathExtension().appendingPathExtension("rec"))
        delete(id: id)
    }

    /// "Send again": from the beginning, in a session of its own. Only for a refused one.
    /// The name and voices of a recording whose upload has not started. Callers hold `sending`,
    /// under which an upload reads them.
    @discardableResult
    public func rename(id: String, title: String?, diarize: Bool?) -> Bool {
        guard let note = all().first(where: { $0.id == id }), note.awaitsUpload else { return false }
        return update(id) { $0.title = title; $0.diarize = diarize ?? $0.diarize }
    }

    /// The server's name for a sent recording, shown here until its list shows the note.
    public func setName(evidenceId: String, title: String?) {
        for note in all() where note.evidenceId == evidenceId { _ = update(note.id) { $0.title = title } }
    }

    public func retry(id: String) {
        open()
        guard notes.contains(where: { $0.id == id && $0.state == .refused }) else { return }
        update(id) {
            $0.state = .pending
            $0.uploadId = nil
            $0.sentBytes = 0
            $0.attempts = 0
            $0.lastError = nil
        }
    }

    /// Removes the audio once the server holds it. §17.1 allows a cache, not a second archive.
    public func discardRecording(id: String) {
        open()
        guard let note = notes.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: fileURL(for: note))
    }

    @discardableResult
    private func update(_ id: String, _ change: (inout OutboxNote) -> Void) -> Bool {
        open()
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        change(&notes[index])
        return (try? save()) != nil
    }

    private func save() throws {
        guard readable else { throw StoreUnavailable() }
        defer { watchers.send(all()) }
        try StoreFile.write(JSONEncoder().encode(notes), to: manifest)
    }
}
