import XCTest
@testable import RobbieKit

private actor FakeUploads: UploadApi {
    let declared: Int64
    var existing: String?
    var received: Int64
    var failWith: BrainError?
    private(set) var sessionsOpened = 0
    private(set) var attempts = 0
    private(set) var firstOffset: Int64?
    private(set) var declarations: [CreateUploadBody] = []
    /// How the server sees a session opened earlier; a chunk to one that is not open gets a 409.
    private var existingStatus = "open"
    private var existingExpiry = "2099-01-01T00:00:00.000Z"
    /// The first chunks that find their session ended under them, and what it then reports.
    private var chunksToRefuse = 0
    private var endedAs = "aborted"
    private var ended: [String: String] = [:]

    func stored(status: String = "open", expiresAt: String = "2099-01-01T00:00:00.000Z") {
        existingStatus = status
        existingExpiry = expiresAt
    }

    func endSessions(_ count: Int, as status: String = "aborted") {
        chunksToRefuse = count
        endedAs = status
    }

    init(declared: Int64 = 40_000, existing: String? = nil, received: Int64 = 0, failWith: BrainError? = nil) {
        self.declared = declared
        self.existing = existing
        self.received = received
        self.failWith = failWith
    }

    private func session(_ id: String, status: String = "open") -> UploadSession {
        UploadSession(
            uploadId: id, spaceId: "space-1", status: status, byteSize: declared, receivedBytes: received,
            maxChunkBytes: 1024 * 1024, expiresAt: "2099-01-01T00:00:00.000Z",
            evidenceId: received >= declared ? "ev-1" : nil
        )
    }

    func createUpload(_ body: CreateUploadBody) throws -> UploadSession {
        attempts += 1
        if let failWith { throw failWith }
        declarations.append(body)
        sessionsOpened += 1
        received = 0
        return session("up-new")
    }

    func uploadStatus(uploadId: String) throws -> UploadSession {
        attempts += 1
        if let failWith { throw failWith }
        if let status = ended[uploadId] {
            var answer = session(uploadId, status: status)
            if status == "completed" { answer.evidenceId = "ev-1" }
            return answer
        }
        if uploadId != existing { throw failure(404, "Not Found") }
        var answer = session(uploadId, status: existingStatus)
        answer.expiresAt = existingExpiry
        return answer
    }

    func uploadChunk(uploadId: String, offset: Int64, chunk: Data) throws -> UploadSession {
        if let failWith { throw failWith }
        if chunksToRefuse > 0 {
            chunksToRefuse -= 1
            ended[uploadId] = endedAs
            throw failure(409, "Conflict", "Upload session is \(endedAs).")
        }
        if uploadId == existing && existingStatus != "open" {
            throw failure(409, "Conflict", "Upload session is \(existingStatus).")
        }
        if firstOffset == nil { firstOffset = offset }
        received = offset + Int64(chunk.count)
        return session(uploadId, status: received >= declared ? "completed" : "open")
    }
}

/// Accepts chunks one at a time and lets a test act while one is on the way.
private actor SlowUploads: UploadApi {
    let byteSize: Int64
    private var received: Int64 = 0
    private(set) var chunks = 0
    private var during: @Sendable (Int) async -> Void = { _ in }

    init(byteSize: Int64) { self.byteSize = byteSize }

    func onChunk(_ body: @escaping @Sendable (Int) async -> Void) { during = body }

    private func session() -> UploadSession {
        UploadSession(
            uploadId: "up-new", spaceId: "space-1", status: received >= byteSize ? "completed" : "open",
            byteSize: byteSize, receivedBytes: received, maxChunkBytes: Int(Uploader.chunkBytes),
            expiresAt: "2099-01-01T00:00:00.000Z", evidenceId: received >= byteSize ? "ev-1" : nil
        )
    }

    func createUpload(_ body: CreateUploadBody) async throws -> UploadSession { session() }
    func uploadStatus(uploadId: String) async throws -> UploadSession { session() }

    func uploadChunk(uploadId: String, offset: Int64, chunk: Data) async throws -> UploadSession {
        chunks += 1
        await during(chunks)
        received = offset + Int64(chunk.count)
        return session()
    }
}

final class UploaderTests: XCTestCase {

    private var directory: URL!
    private var store: OutboxStore!

    override func setUp() {
        directory = temporaryDirectory(self)
        store = OutboxStore(directory: directory)
    }

    @discardableResult
    private func queue(
        _ id: String = "n1", bytes: Int = 40_000, uploadId: String? = nil, state: OutboxNote.State = .pending,
        sent: Int64 = 0, space: String = "space-1", account: String? = nil, at: Int64 = 1_700_000_000_000
    ) async throws -> OutboxNote {
        let file = directory.appendingPathComponent("\(id).m4a")
        try Data(repeating: 7, count: bytes).write(to: file)
        let note = OutboxNote(
            id: id, fileName: "\(id).m4a", mediaType: "audio/mp4", byteSize: Int64(bytes),
            contentHash: try sha256Of(fileAt: file), durationMs: 30_000, spaceId: space, title: "a note",
            recordedAtEpochMs: at, uploadId: uploadId, sentBytes: sent, state: state, accountId: account
        )
        try await store.insert(note)
        return note
    }

    private func drain(_ server: FakeUploads?, account: String? = nil) async -> Uploader.Result {
        await Uploader(store: store, accountFor: { account }) { server }.drain()
    }

    private func row(_ id: String = "n1") async -> OutboxNote? { await store.all().first { $0.id == id } }

    private func exists(_ id: String = "n1") -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("\(id).m4a").path)
    }

    func testSendsAWholeRecordingAndDropsTheAudio() async throws {
        try await queue()
        let server = FakeUploads()
        let result = await drain(server)
        XCTAssertEqual(result, .init(sent: 1))
        let received = await server.received
        XCTAssertEqual(received, 40_000)
        let sent = await row()
        XCTAssertEqual(sent?.evidenceId, "ev-1")
        XCTAssertEqual(sent?.state, .sent)
        XCTAssertFalse(exists())
        let declared = await server.declarations.first
        XCTAssertEqual(declared?.kind, "audio")
        XCTAssertEqual(declared?.occurredAt, "2023-11-14T22:13:20Z")
    }

    func testResumesFromWhatTheServerReceived() async throws {
        try await queue(uploadId: "up-1", state: .sending, sent: 30_000)
        let server = FakeUploads(existing: "up-1", received: 20_000)
        _ = await drain(server)
        let offset = await server.firstOffset
        XCTAssertEqual(offset, 20_000)
        let received = await server.received
        XCTAssertEqual(received, 40_000)
        let opened = await server.sessionsOpened
        XCTAssertEqual(opened, 0)
    }

    func testOpensAFreshSessionWhenTheStoredOneExpired() async throws {
        try await queue(uploadId: "gone", state: .sending)
        let server = FakeUploads()
        let result = await drain(server)
        XCTAssertEqual(result.sent, 1)
        let opened = await server.sessionsOpened
        XCTAssertEqual(opened, 1)
    }

    func testAStoredSessionThatWasAbortedOrHasExpiredIsNotResumed() async throws {
        for (id, status, expiry) in [
            ("a", "aborted", "2099-01-01T00:00:00.000Z"), ("b", "expired", "2099-01-01T00:00:00.000Z"),
            ("c", "open", "2020-01-01T00:00:00.000Z"),
        ] {
            try await queue(id, uploadId: "up-1", state: .sending)
            let server = FakeUploads(existing: "up-1")
            await server.stored(status: status, expiresAt: expiry)
            let result = await drain(server)
            XCTAssertEqual(result, .init(sent: 1), "\(status) \(expiry)")
            let opened = await server.sessionsOpened
            XCTAssertEqual(opened, 1, "\(status) \(expiry)")
        }
    }

    func testASessionEndedWhileSendingIsReplaced() async throws {
        for status in ["aborted", "expired"] {
            try await queue(status)
            let server = FakeUploads()
            await server.endSessions(1, as: status)
            let result = await drain(server)
            XCTAssertEqual(result, .init(sent: 1), status)
            let opened = await server.sessionsOpened
            XCTAssertEqual(opened, 2, status)
        }
    }

    func testAConflictOnASessionThatCompletedOpensNoOther() async throws {
        try await queue()
        let server = FakeUploads()
        await server.endSessions(1, as: "completed")
        let result = await drain(server)
        XCTAssertEqual(result, .init(sent: 1))
        let opened = await server.sessionsOpened
        XCTAssertEqual(opened, 1)
    }

    func testReplacingSessionsIsBoundedAndNeverRefusesTheRecording() async throws {
        try await queue("n1", at: 1)
        try await queue("n2", at: 2)
        let server = FakeUploads()
        await server.endSessions(3)
        let result = await drain(server)
        XCTAssertEqual(result, .init(sent: 1, deferred: 1))
        let opened = await server.sessionsOpened
        XCTAssertEqual(opened, 4)
        let note = await row("n1")
        XCTAssertEqual(note?.state, .pending)
        XCTAssertTrue(exists("n1"))
    }

    func testTheAudioStaysUntilTheSentStateIsOnDisk() async throws {
        try await queue()
        let manifest = directory.appendingPathComponent("outbox.json")
        try FileManager.default.removeItem(at: manifest)
        try FileManager.default.createDirectory(
            at: manifest.appendingPathComponent("in-the-way"), withIntermediateDirectories: true
        )
        let result = await drain(FakeUploads())
        XCTAssertTrue(exists())
        XCTAssertEqual(result, .init(deferred: 1))

        // Once the disk takes it again the next round finishes the job.
        try FileManager.default.removeItem(at: manifest)
        let next = await drain(FakeUploads())
        XCTAssertEqual(next, .init(sent: 1))
        XCTAssertFalse(exists())
    }

    func testARefusalTheServerWillRepeatIsTerminalAndKeepsTheRecording() async throws {
        try await queue()
        let result = await drain(FakeUploads(failWith: failure(400, "Bad Request", "declared content_hash does not match")))
        XCTAssertEqual(result, .init(refused: 1))
        let note = await row()
        XCTAssertEqual(note?.state, .refused)
        XCTAssertTrue(exists())
    }

    func testANetworkFailureLeavesItQueued() async throws {
        for status in [0, 401, 502] {
            let id = "n\(status)"
            try await queue(id)
            let result = await drain(FakeUploads(failWith: failure(status)))
            XCTAssertEqual(result, .init(deferred: 1), "status \(status)")
            let note = await row(id)
            XCTAssertEqual(note?.state, .pending)
            XCTAssertTrue(exists(id))
            await store.discard(id: id)
        }
    }

    func testStopsAtTheFirstNetworkFailure() async throws {
        try await queue("n1", at: 1)
        try await queue("n2", bytes: 100, at: 2)
        let server = FakeUploads(failWith: failure(503))
        _ = await drain(server)
        let attempts = await server.attempts
        XCTAssertEqual(attempts, 1)
    }

    func testAMissingRecordingIsTerminal() async throws {
        try await queue()
        try FileManager.default.removeItem(at: directory.appendingPathComponent("n1.m4a"))
        let result = await drain(FakeUploads())
        XCTAssertEqual(result, .init(refused: 1))
    }

    func testDoesNothingWithoutASession() async throws {
        try await queue()
        let result = await drain(nil)
        XCTAssertEqual(result, .init())
        let note = await row()
        XCTAssertEqual(note?.state, .pending)
    }

    func testOnlyTheSignedInAccountsRecordingsWithADestinationAreSent() async throws {
        try await queue("mine", account: "ines")
        try await queue("theirs", account: "lucia")
        try await queue("nowhere", space: "", account: "ines")
        let result = await drain(FakeUploads(), account: "ines")
        XCTAssertEqual(result, .init(sent: 1))
        XCTAssertTrue(exists("theirs"))
        XCTAssertTrue(exists("nowhere"))
    }

    func testHashesAFileTheWayTheServerWill() throws {
        let file = directory.appendingPathComponent("x")
        try Data("hello world".utf8).write(to: file)
        XCTAssertEqual(try sha256Of(fileAt: file), "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9")
    }

    func testTheUploadDeclarationNamesItsKind() throws {
        let body = CreateUploadBody(spaceId: "space-1", mediaType: "audio/mp4", byteSize: 42)
        let text = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        XCTAssertTrue(text.contains(#""kind":"audio""#))
        XCTAssertFalse(text.contains("mission_id"))
    }

    func testDeletedBeforeItIsSentItNeverIs() async throws {
        try await queue()
        let server = FakeUploads()
        let removal = await Uploader(store: store, clientFor: { server }).delete(id: "n1")
        XCTAssertEqual(removal, .erased)
        _ = await drain(server)
        let opened = await server.sessionsOpened
        XCTAssertEqual(opened, 0)
        XCTAssertFalse(exists())
    }

    /// Deletes `n1` while its chunk `during` is on the way.
    private func deletingDuringChunk(_ during: Int, chunks: Int) async throws -> (Removal?, Int) {
        try await queue(bytes: chunks * Uploader.chunkBytes)
        let server = SlowUploads(byteSize: Int64(chunks * Uploader.chunkBytes))
        let uploader = Uploader(store: store, clientFor: { server })
        let asked = Box<Task<Removal, Never>?>(nil)
        await server.onChunk { number in
            guard number == during else { return }
            asked.value = Task { await uploader.delete(id: "n1") }
            // Time for the deletion to reach the gate, which this chunk holds.
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        _ = await uploader.drain()
        let removal = await asked.value?.value
        return (removal, await server.chunks)
    }

    func testDeletingBetweenChunksWaitsForTheChunkAndStopsThere() async throws {
        let (removal, chunks) = try await deletingDuringChunk(1, chunks: 3)
        XCTAssertEqual(removal, .erased)
        XCTAssertEqual(chunks, 1)
        let left = await store.all()
        XCTAssertTrue(left.isEmpty)
    }

    func testDeletingWhileTheLastChunkIsOnItsWayFindsItSent() async throws {
        let (removal, _) = try await deletingDuringChunk(1, chunks: 1)
        XCTAssertEqual(removal, .sent("ev-1"))
    }

    func testAnUnansweredLastChunkIsSettledByAskingTheServer() async throws {
        func unanswered() async throws {
            try await queue(uploadId: "up-1", state: .sending, sent: 40_000)
        }
        try await unanswered()
        let completed = FakeUploads(existing: "up-1", received: 40_000)
        await completed.stored(status: "completed")
        var removal = await Uploader(store: store, clientFor: { completed }).delete(id: "n1")
        XCTAssertEqual(removal, .sent("ev-1"))

        await store.discard(id: "n1")
        try await unanswered()
        let unreachable = FakeUploads(failWith: failure(503))
        removal = await Uploader(store: store, clientFor: { unreachable }).delete(id: "n1")
        XCTAssertEqual(removal, .unsure)
        removal = await Uploader(store: store, clientFor: { nil }).delete(id: "n1")
        XCTAssertEqual(removal, .unsure)
        XCTAssertTrue(exists())

        let short = FakeUploads(existing: "up-1", received: 10_000)
        removal = await Uploader(store: store, clientFor: { short }).delete(id: "n1")
        XCTAssertEqual(removal, .erased)
        XCTAssertFalse(exists())
    }

}
