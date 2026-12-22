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

    @discardableResult
    public func drain() async -> Result {
        guard let client = clientFor() else { return Result() }
        var result = Result()
        let account = accountFor()
        for note in await store.pending() where note.accountId == account && !note.spaceId.isEmpty {
            switch await send(client, note) {
            case .sent: result.sent += 1
            case .refused: result.refused += 1
            case .deferred:
                // The next note would fail the same way.
                result.deferred += 1
                return result
            }
        }
        return result
    }

    private enum Outcome { case sent, refused, deferred }

    private func send(_ client: any UploadApi, _ note: OutboxNote) async -> Outcome {
        let file = store.fileURL(for: note)
        guard FileManager.default.fileExists(atPath: file.path) else {
            await store.markFailure(id: note.id, state: .refused, error: "The recording is no longer on this device.")
            return .refused
        }
        do {
            let session = try await openOrResume(client, note)
            if session.status == "completed", let evidenceId = session.evidenceId {
                await finish(note, evidenceId: evidenceId)
                return .sent
            }

            var offset = session.receivedBytes
            let chunkSize = min(session.maxChunkBytes, Uploader.chunkBytes)
            var latest = session

            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            while offset < note.byteSize {
                try handle.seek(toOffset: UInt64(offset))
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
                latest = try await client.uploadChunk(uploadId: session.uploadId, offset: offset, chunk: chunk)
                offset += Int64(chunk.count)
                await store.markProgress(id: note.id, sent: offset)
            }

            guard let evidenceId = latest.evidenceId else {
                await store.markFailure(id: note.id, state: .pending, error: "The upload finished without producing a note.")
                return .deferred
            }
            await finish(note, evidenceId: evidenceId)
            return .sent
        } catch let error as BrainError {
            if error.isRetryable {
                await store.markFailure(id: note.id, state: .pending, error: error.localizedDescription)
                return .deferred
            }
            // The server's considered answer; the recording stays so the reason can be acted on.
            await store.markFailure(id: note.id, state: .refused, error: error.localizedDescription)
            return .refused
        } catch {
            await store.markFailure(id: note.id, state: .pending, error: error.localizedDescription)
            return .deferred
        }
    }

    /// The stored session if the server still knows it, else a new one: an expired or aborted
    /// session is not a failure.
    private func openOrResume(_ client: any UploadApi, _ note: OutboxNote) async throws -> UploadSession {
        if let existing = note.uploadId {
            do {
                return try await client.uploadStatus(uploadId: existing)
            } catch let error as BrainError where !error.isRetryable {
                // Fall through to a fresh session.
            }
        }
        let session = try await client.createUpload(CreateUploadBody(
            spaceId: note.spaceId,
            mediaType: note.mediaType,
            byteSize: note.byteSize,
            contentHash: note.contentHash,
            title: note.title,
            durationMs: note.durationMs,
            missionId: note.missionId,
            diarize: note.diarize ? true : nil,
            occurredAt: isoInstant(millis: note.recordedAtEpochMs)
        ))
        await store.markSession(id: note.id, uploadId: session.uploadId)
        return session
    }

    /// The server holds it: the file goes, the row stays until the server's list shows it.
    private func finish(_ note: OutboxNote, evidenceId: String) async {
        await store.markSent(id: note.id, evidenceId: evidenceId)
        await store.discardRecording(id: note.id)
    }
}
