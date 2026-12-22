import Foundation

/**
 Draining the outbox (spec §17.2, §17.3): one note at a time, oldest first, asking the server how
 far it got before sending what is missing from there.
 */
public struct Uploader: Sendable {

    public struct Result: Sendable, Equatable {
        public var sent: Int
        public var refused: Int
        public var deferred: Int

        public init(sent: Int = 0, refused: Int = 0, deferred: Int = 0) {
            self.sent = sent
            self.refused = refused
            self.deferred = deferred
        }
    }

    /// Small on purpose: a failed chunk is re-sent in full.
    public static let chunkBytes = 256 * 1024

    /// Sessions tried for one note in one pass, before it is left for the next.
    private static let sessionsPerPass = 3

    private let store: OutboxStore
    private let accountFor: @Sendable () -> String?
    private let clientFor: @Sendable () -> (any UploadApi)?

    /// Only the signed-in account's recordings are ever sent.
    public init(
        store: OutboxStore,
        accountFor: @escaping @Sendable () -> String? = { nil },
        clientFor: @escaping @Sendable () -> (any UploadApi)?
    ) {
        self.store = store
        self.accountFor = accountFor
        self.clientFor = clientFor
    }

    /**
     Deletes a recording not known to be on the server. Once this answers `.erased` no drain
     will send it: every chunk is preceded by a look for its row.
     */
    public func delete(id: String) async -> Removal {
        await store.sending.withLock {
            guard let note = await row(id) else { return Removal.erased }
            if note.state == .sent, let evidenceId = note.evidenceId { return .sent(evidenceId) }
            // The last chunk left and its answer was not seen: only the server knows.
            if let uploadId = note.uploadId, note.state != .refused, note.sentBytes >= note.byteSize {
                guard let client = clientFor() else { return .unsure }
                do {
                    let session = try await client.uploadStatus(uploadId: uploadId)
                    if session.status == "completed" {
                        guard let evidenceId = session.evidenceId else { return .unsure }
                        _ = await finish(note, evidenceId: evidenceId)
                        return .sent(evidenceId)
                    }
                    let expiry = epochMillis(of: session.expiresAt)
                    let open = session.status == "open" && (expiry == 0 || expiry > epochMillis(Date()))
                    if open && session.receivedBytes >= note.byteSize { return .unsure }
                } catch let error as BrainError where error.status == 404 {
                    // No such session: nothing was made of it.
                } catch {
                    return .unsure
                }
            }
            await store.erase(id: id)
            return .erased
        }
    }

    /// Renames a recording, unless its upload has started. A drain that is about to start one
    /// is waited for, or waits and sends the new name.
    public func rename(id: String, title: String?, diarize: Bool?) async -> LocalRename {
        await store.sending.withLock {
            guard let note = await row(id) else { return LocalRename.gone }
            if note.state == .sent, let evidenceId = note.evidenceId { return .sent(evidenceId) }
            return await store.rename(id: id, title: title, diarize: diarize) ? .renamed : .started
        }
    }

    private func row(_ id: String) async -> OutboxNote? { await store.all().first { $0.id == id } }

    @discardableResult
    public func drain() async -> Result {
        guard let client = clientFor() else { return Result() }
        var result = Result()
        let account = accountFor()
        for note in await store.pending() where note.accountId == account && !note.spaceId.isEmpty {
            // Deleted since the queue was read.
            if await row(note.id) == nil { continue }
            switch await send(client, note) {
            case .gone: break
            case .sent: result.sent += 1
            case .refused: result.refused += 1
            case .postponed: result.deferred += 1
            case .deferred:
                // The next note would fail the same way.
                result.deferred += 1
                return result
            }
        }
        return result
    }

    /// `postponed` is this note's trouble alone; `deferred` would be the next one's too.
    private enum Outcome { case sent, refused, deferred, postponed, gone }

    private func send(_ client: any UploadApi, _ note: OutboxNote) async -> Outcome {
        let file = store.fileURL(for: note)
        guard FileManager.default.fileExists(atPath: file.path) else {
            if await row(note.id) == nil { return .gone }
            await store.markFailure(id: note.id, state: .refused, error: "The recording is no longer on this device.")
            return .refused
        }
        do {
            guard var session = try await openOrResume(client, note) else { return .gone }
            var sessions = 1
            while true {
                if !Self.hasEnded(session) {
                    do {
                        session = try await transmit(client, note, file, session)
                    } catch let error as BrainError where error.status == 404 || error.status == 409 {
                        session = try await afterConflict(client, session)
                    }
                }
                if await row(note.id) == nil { return .gone }
                if !Self.hasEnded(session) { break }
                if sessions == Self.sessionsPerPass {
                    await store.markFailure(id: note.id, state: .pending, error: "The server ended the upload. It will be tried again.")
                    return .postponed
                }
                guard let next = try await open(client, note) else { return .gone }
                session = next
                sessions += 1
            }

            guard let evidenceId = session.evidenceId else {
                await store.markFailure(id: note.id, state: .pending, error: "The upload finished without producing a note.")
                return .deferred
            }
            return await finish(note, evidenceId: evidenceId) ? .sent : .deferred
        } catch let error as BrainError {
            if await row(note.id) == nil { return .gone }
            if error.isRetryable {
                await store.markFailure(id: note.id, state: .pending, error: error.localizedDescription)
                return .deferred
            }
            // The server's considered answer; the recording stays so the reason can be acted on.
            await store.markFailure(id: note.id, state: .refused, error: error.localizedDescription)
            return .refused
        } catch {
            if await row(note.id) == nil { return .gone }
            await store.markFailure(id: note.id, state: .pending, error: error.localizedDescription)
            return .deferred
        }
    }

    private static func hasEnded(_ session: UploadSession) -> Bool {
        session.status == "aborted" || session.status == "expired"
    }

    /// Sends what the server is missing. The answer is the session as the last chunk left it.
    private func transmit(
        _ client: any UploadApi, _ note: OutboxNote, _ file: URL, _ session: UploadSession
    ) async throws -> UploadSession {
        if session.status == "completed", session.evidenceId != nil { return session }
        var offset = session.receivedBytes
        let chunkSize = min(session.maxChunkBytes, Uploader.chunkBytes)
        var latest = session

        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        while offset < note.byteSize && !Self.hasEnded(latest) {
            try handle.seek(toOffset: UInt64(offset))
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            let from = offset
            let next = try await store.sending.withLock { () async throws -> UploadSession? in
                guard await row(note.id) != nil else { return nil }
                // Said before it leaves: an unanswered last chunk may have made the note.
                if from + Int64(chunk.count) >= note.byteSize {
                    await store.markProgress(id: note.id, sent: note.byteSize)
                }
                return try await client.uploadChunk(uploadId: session.uploadId, offset: from, chunk: chunk)
            }
            guard let next else { break }
            latest = next
            offset += Int64(chunk.count)
            await store.markProgress(id: note.id, sent: offset)
        }
        return latest
    }

    /// A chunk was turned away. The session may have completed all the same, and then a second
    /// one must not be opened; otherwise it is finished with. The server keeps calling an
    /// expired session open, so its status is not enough.
    private func afterConflict(_ client: any UploadApi, _ session: UploadSession) async throws -> UploadSession {
        var ended = session
        ended.status = "expired"
        do {
            let now = try await client.uploadStatus(uploadId: session.uploadId)
            return now.status == "completed" && now.evidenceId != nil ? now : ended
        } catch let error as BrainError where error.status == 404 {
            return ended
        }
    }

    /// The stored session if it can still be sent to, else a new one: an expired or aborted
    /// session is not a failure.
    private func openOrResume(_ client: any UploadApi, _ note: OutboxNote) async throws -> UploadSession? {
        if let existing = note.uploadId {
            do {
                let session = try await client.uploadStatus(uploadId: existing)
                let expiry = epochMillis(of: session.expiresAt)
                if session.status == "completed" { return session }
                if session.status == "open" && (expiry == 0 || expiry > epochMillis(Date())) { return session }
            } catch let error as BrainError where !error.isRetryable {
                // Fall through to a fresh session.
            }
        }
        return try await open(client, note)
    }

    /// Nil when the recording has been deleted. Under the gate, so that the name and voices sent
    /// are the ones on the row, and a rename either comes first or finds the upload started.
    private func open(_ client: any UploadApi, _ queued: OutboxNote) async throws -> UploadSession? {
        try await store.sending.withLock { () async throws -> UploadSession? in
            guard let note = await row(queued.id) else { return nil }
            let session = try await client.createUpload(CreateUploadBody(
                spaceId: note.spaceId,
                mediaType: note.mediaType,
                byteSize: note.byteSize,
                contentHash: note.contentHash,
                title: note.title,
                // Zero is "not known".
                durationMs: note.durationMs > 0 ? note.durationMs : nil,
                missionId: note.missionId,
                diarize: note.diarize ? true : nil,
                occurredAt: isoInstant(millis: note.recordedAtEpochMs)
            ))
            await store.markSession(id: note.id, uploadId: session.uploadId)
            return session
        }
    }

    /// The server holds it: once that is saved the file goes, and the row stays until the
    /// server's list shows it.
    private func finish(_ note: OutboxNote, evidenceId: String) async -> Bool {
        guard await store.markSent(id: note.id, evidenceId: evidenceId) else { return false }
        await store.discardRecording(id: note.id)
        return true
    }
}
