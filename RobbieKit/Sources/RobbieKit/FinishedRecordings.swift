import Foundation

/// What is written beside a recording while it has no outbox row.
public struct RecordingNote: Codable, Sendable, Equatable {
    public var accountId: String?
    public var spaceId: String
    public var mediaType: String
    public var startedAtEpochMs: Int64
    /// Set when the recorder closed the file properly.
    public var durationMs: Int64?
    public var title: String?
    @Default<Defaults.False> public var diarize: Bool
    /// The recorder was told to close the file; it may or may not have finished.
    @Default<Defaults.False> public var stopping: Bool
    public var missionId: String?
}

private let audioExtensions = ["m4a", "caf", "ogg", "aac"]

/**
 From a closed microphone to an outbox row, without depending on any screen. Whose the recording
 is goes to disk before it starts. The row's id is the file's name and is inserted only if
 absent, so filing twice is harmless.
 */
public final class FinishedRecordings: @unchecked Sendable {

    private let store: OutboxStore
    /// The last known spaces of an account, nil if it is not known.
    private let spacesOf: @Sendable (String) -> [Space]?
    /// The length of a closed audio file, nil when it is not playable.
    private let durationOf: @Sendable (URL) async -> Int64?

    private struct Draft {
        var title: String?
        var diarize = false
    }

    private let lock = NSLock()
    /// Recordings this process is still working on, with what the person has said about them.
    private var live: [String: Draft] = [:]

    public init(
        store: OutboxStore,
        spacesOf: @escaping @Sendable (String) -> [Space]?,
        durationOf: @escaping @Sendable (URL) async -> Int64? = { _ in nil }
    ) {
        self.store = store
        self.spacesOf = spacesOf
        self.durationOf = durationOf
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func sidecar(_ file: URL) -> URL { file.deletingPathExtension().appendingPathExtension("rec") }
    private func id(_ file: URL) -> String { file.deletingPathExtension().lastPathComponent }

    private func write(_ file: URL, _ note: RecordingNote) throws {
        try StoreFile.write(JSONEncoder().encode(note), to: sidecar(file))
    }

    private func read(_ file: URL) -> RecordingNote? {
        guard let data = try? Data(contentsOf: sidecar(file)) else { return nil }
        return try? JSONDecoder().decode(RecordingNote.self, from: data)
    }

    /// No disk access: from here on `describe` is remembered and `recover` keeps its hands off.
    public func open(_ file: URL) {
        locked { if live[id(file)] == nil { live[id(file)] = Draft() } }
    }

    /// The title and voices choice as they stand, so that any way of stopping keeps them.
    public func describe(_ file: URL, title: String?, diarize: Bool) {
        locked {
            if live[id(file)] != nil {
                live[id(file)] = Draft(title: title.flatMap { $0.isBlank ? nil : $0 }, diarize: diarize)
            }
        }
    }

    private func described(_ note: RecordingNote, _ file: URL) -> RecordingNote {
        guard let draft = locked({ live[id(file)] }) else { return note }
        var next = note
        next.title = draft.title
        next.diarize = draft.diarize
        return next
    }

    /// Returns once the owner is on disk.
    public func begin(_ file: URL, to target: CaptureTarget, mediaType: String, startedAtEpochMs: Int64) throws {
        open(file)
        StoreFile.prepare(file.deletingLastPathComponent())
        try write(file, RecordingNote(
            accountId: target.accountId, spaceId: target.spaceId, mediaType: mediaType,
            startedAtEpochMs: startedAtEpochMs, missionId: target.missionId
        ))
    }

    /// Written before the recorder is told to stop, so that dying inside the stop loses nothing.
    public func stopping(_ file: URL) throws {
        guard var note = read(file) else { return }
        note = described(note, file)
        note.stopping = true
        try write(file, note)
    }

    /// The recorder closed `file`.
    public func finish(_ file: URL, durationMs: Int64) throws {
        guard var note = read(file) else { return }
        note = described(note, file)
        note.durationMs = durationMs
        try write(file, note)
    }

    /// Nothing usable was captured.
    public func abandon(_ file: URL) {
        locked { _ = live.removeValue(forKey: id(file)) }
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: sidecar(file))
    }

    private func size(_ file: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Writes the row for a finished recording. False when there is nothing to write.
    @discardableResult
    public func file(_ file: URL) async throws -> Bool {
        guard let note = read(file), let duration = note.durationMs else { return false }
        let bytes = size(file)
        if bytes == 0 {
            try? FileManager.default.removeItem(at: sidecar(file))
            return false
        }
        // Access may have been taken away while the microphone was open.
        let writable = note.accountId.flatMap(spacesOf)?.writable()
        let refused = writable.map { open in
            open.isEmpty || (!note.spaceId.isEmpty && !open.contains { $0.id == note.spaceId })
        } ?? false
        try await store.insert(OutboxNote(
            id: id(file),
            fileName: file.lastPathComponent,
            mediaType: note.mediaType,
            byteSize: bytes,
            contentHash: try sha256Of(fileAt: file),
            durationMs: duration,
            spaceId: note.spaceId,
            title: note.title,
            diarize: note.diarize,
            recordedAtEpochMs: note.startedAtEpochMs,
            state: refused ? .refused : .pending,
            lastError: refused ? "Not sent: you can no longer write to that organization." : nil,
            accountId: note.accountId,
            missionId: note.missionId
        ))
        try? FileManager.default.removeItem(at: sidecar(file))
        locked { _ = live.removeValue(forKey: id(file)) }
        return true
    }

    /**
     Files what a dead process left behind. A file that plays is filed. One that does not was cut
     short: it is deleted, unless it died inside the stop, where it stays. `onInterrupted` says
     which happened: true when the audio was kept.
     */
    @discardableResult
    public func recover(_ directory: URL, onInterrupted: @Sendable (Bool) -> Void = { _ in }) async -> Int {
        var filed = 0
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names.sorted() where name.hasSuffix(".rec") {
            let base = directory.appendingPathComponent(String(name.dropLast(4)))
            let audio = audioExtensions.map { base.appendingPathExtension($0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
                ?? base.appendingPathExtension("m4a")
            if locked({ live[id(audio)] }) != nil { continue }
            guard let note = read(audio), note.accountId != nil else { continue }
            var cutShort = false
            if note.durationMs == nil {
                let duration = FileManager.default.fileExists(atPath: audio.path) ? await durationOf(audio) : nil
                guard let duration else {
                    if !note.stopping {
                        abandon(audio)
                        onInterrupted(false)
                    }
                    continue
                }
                // Never told to stop, yet it plays: the system closed it.
                cutShort = !note.stopping
                try? finish(audio, durationMs: duration)
            }
            if (try? await file(audio)) == true {
                filed += 1
                if cutShort { onInterrupted(true) }
            }
        }
        // Rows recovered from a damaged queue know their audio but not yet its length.
        for row in await store.all() where row.durationMs == 0 && row.state != .sent {
            let audio = store.fileURL(for: row)
            guard FileManager.default.fileExists(atPath: audio.path), let duration = await durationOf(audio)
            else { continue }
            await store.setDuration(id: row.id, ms: duration)
        }
        return filed
    }
}
