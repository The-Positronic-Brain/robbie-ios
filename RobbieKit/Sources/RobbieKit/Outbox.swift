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

    /// Rows are read one by one, so one that cannot be read does not take the queue with it. A
    /// manifest with anything unreadable is copied aside before the next save replaces it.
    static func readRows<Row: Decodable>(_ type: Row.Type, from url: URL) -> [Row] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        let rows = (try? decoder.decode([Lossy<Row>].self, from: data)) ?? []
        let read = rows.compactMap(\.value)
        if rows.isEmpty || read.count != rows.count {
            if String(decoding: data, as: UTF8.self).trimmed != "[]" {
                try? data.write(to: url.appendingPathExtension("unreadable"), options: .atomic)
            }
        }
        return read
    }

    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }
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
    private let manifest: URL
    private var notes: [OutboxNote]
    private var watchers = Watchers<[OutboxNote]>()

    public init(directory: URL) {
        self.directory = directory
        self.manifest = directory.appendingPathComponent("outbox.json")
        StoreFile.prepare(directory)
        self.notes = StoreFile.readRows(OutboxNote.self, from: manifest)
    }

    public nonisolated func fileURL(for note: OutboxNote) -> URL {
        directory.appendingPathComponent(note.fileName)
    }

    /// Every row, newest first.
    public func all() -> [OutboxNote] {
        notes.sorted { $0.recordedAtEpochMs > $1.recordedAtEpochMs }
    }

    /// What to send next, oldest first. `sending` rows too: a killed upload leaves one behind.
    public func pending() -> [OutboxNote] {
        notes.filter(\.isQueued).sorted { $0.recordedAtEpochMs < $1.recordedAtEpochMs }
    }

    public func changes() -> AsyncStream<[OutboxNote]> {
        watchers.stream(all()) { [weak self] token in Task { await self?.unwatch(token) } }
    }

    private func unwatch(_ token: UUID) { watchers.remove(token) }

    /// Returns only once the row is on disk; an id already queued is left alone.
    public func insert(_ note: OutboxNote) throws {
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

    public func markSent(id: String, evidenceId: String) {
        update(id) {
            $0.state = .sent
            $0.evidenceId = evidenceId
            $0.sentBytes = $0.byteSize
            $0.lastError = nil
        }
    }

    public func markFailure(id: String, state: OutboxNote.State, error: String) {
        update(id) {
            $0.state = state
            $0.attempts += 1
            $0.lastError = error
        }
    }

    public func setListed(id: String) { update(id) { $0.listed = true } }
    public func claim(id: String, accountId: String) { update(id) { $0.accountId = accountId } }
    public func setSpace(id: String, spaceId: String) { update(id) { $0.spaceId = spaceId } }
    public func clearTitle(id: String) { update(id) { $0.title = nil } }

    /// Forgets the row. The audio is the caller's to delete: see `discard`.
    public func delete(id: String) {
        guard notes.contains(where: { $0.id == id }) else { return }
        notes.removeAll { $0.id == id }
        try? save()
    }

    /// Row and audio together.
    public func discard(id: String) {
        discardRecording(id: id)
        delete(id: id)
    }

    /// Removes the audio once the server holds it. §17.1 allows a cache, not a second archive.
    public func discardRecording(id: String) {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: fileURL(for: note))
    }

    private func update(_ id: String, _ change: (inout OutboxNote) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        change(&notes[index])
        try? save()
    }

    private func save() throws {
        defer { watchers.send(all()) }
        try StoreFile.write(JSONEncoder().encode(notes), to: manifest)
    }
}
