import XCTest
@testable import RobbieKit

/// An upload server that lets a test act while a session is being asked for or a chunk is on the way.
private actor NamingUploads: UploadApi {
    private(set) var declarations: [CreateUploadBody] = []
    private var sizes: [String: Int64] = [:]
    private var received: [String: Int64] = [:]
    private var onCreate: @Sendable () async -> Void = {}
    private var onChunk: @Sendable () async -> Void = {}

    func whileCreating(_ body: @escaping @Sendable () async -> Void) { onCreate = body }
    func whileSending(_ body: @escaping @Sendable () async -> Void) { onChunk = body }

    private func session(_ id: String) -> UploadSession {
        let size = sizes[id] ?? 0, got = received[id] ?? 0
        return UploadSession(
            uploadId: id, spaceId: "space-1", status: got >= size ? "completed" : "open", byteSize: size,
            receivedBytes: got, maxChunkBytes: 1024 * 1024, expiresAt: "2099-01-01T00:00:00.000Z",
            evidenceId: got >= size ? "ev-\(id)" : nil
        )
    }

    func createUpload(_ body: CreateUploadBody) async throws -> UploadSession {
        declarations.append(body)
        let id = "up-\(declarations.count)"
        sizes[id] = body.byteSize
        await onCreate()
        return session(id)
    }

    func uploadStatus(uploadId: String) async throws -> UploadSession { session(uploadId) }

    func uploadChunk(uploadId: String, offset: Int64, chunk: Data) async throws -> UploadSession {
        await onChunk()
        onChunk = {}
        received[uploadId] = offset + Int64(chunk.count)
        return session(uploadId)
    }
}

final class RenameUploadTests: XCTestCase {

    private var directory: URL!
    private var store: OutboxStore!
    private let server = NamingUploads()

    override func setUp() {
        directory = temporaryDirectory(self)
        store = OutboxStore(directory: directory)
    }

    private var uploader: Uploader { Uploader(store: store, clientFor: { [server] in server }) }

    private func queue(_ id: String, at: Int64, uploadId: String? = nil, state: OutboxNote.State = .pending) async throws {
        let file = directory.appendingPathComponent("\(id).m4a")
        try Data(repeating: 7, count: 1000).write(to: file)
        try await store.insert(OutboxNote(
            id: id, fileName: "\(id).m4a", mediaType: "audio/mp4", byteSize: 1000,
            contentHash: try sha256Of(fileAt: file), durationMs: 3_000, spaceId: "space-1", title: "old",
            recordedAtEpochMs: at, uploadId: uploadId, state: state
        ))
    }

    func testARecordingRenamedAfterTheQueueWasReadGoesOutUnderTheNewNameAndVoices() async throws {
        try await queue("first", at: 1)
        try await queue("second", at: 2)
        let uploader = uploader
        let answer = Box<LocalRename?>(nil)
        await server.whileSending {
            // The gate is held around each chunk, so this is asked here and answered after it.
            let asked = Task { await uploader.rename(id: "second", title: "Porto", diarize: true) }
            Task { answer.value = await asked.value }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        _ = await uploader.drain()
        let sent = await server.declarations
        XCTAssertEqual(sent.map(\.title), ["old", "Porto"])
        XCTAssertEqual(sent.map(\.diarize), [nil, true])
    }

    func testARenameAskedWhileTheUploadIsBeingOpenedIsRefused() async throws {
        try await queue("first", at: 1)
        let uploader = uploader
        let asked = Box<Task<LocalRename, Never>?>(nil)
        await server.whileCreating {
            asked.value = Task { await uploader.rename(id: "first", title: "Porto", diarize: true) }
            // Long enough for the rename to get in, were nothing holding it back.
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        _ = await uploader.drain()
        let answer = await asked.value?.value
        // Refused while it waits to be sent, or told where it went if it had already arrived.
        XCTAssertTrue(answer == .started || answer == .sent("ev-up-1"), "\(String(describing: answer))")
        let row = await store.all().first
        XCTAssertEqual(row?.title, "old")
        XCTAssertEqual(row?.diarize, false)
    }

    func testOnlyARecordingWhoseUploadHasNotStartedIsRenamedHere() async throws {
        try await queue("waiting", at: 1)
        try await queue("refused", at: 2, state: .refused)
        try await queue("going", at: 3, uploadId: "up-9", state: .sending)
        let waiting = await uploader.rename(id: "waiting", title: nil, diarize: true)
        XCTAssertEqual(waiting, .renamed)
        let refused = await uploader.rename(id: "refused", title: "Porto", diarize: false)
        XCTAssertEqual(refused, .renamed)
        let going = await uploader.rename(id: "going", title: "Porto", diarize: true)
        XCTAssertEqual(going, .started)
        let missing = await uploader.rename(id: "nothing", title: "Porto", diarize: true)
        XCTAssertEqual(missing, .gone)
        _ = await store.markSent(id: "going", evidenceId: "ev-1")
        let sent = await uploader.rename(id: "going", title: "Porto", diarize: true)
        XCTAssertEqual(sent, .sent("ev-1"))
        let rows = await store.all()
        let titles = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.title) })
        XCTAssertEqual(titles, ["waiting": nil, "refused": "Porto", "going": "old"])
    }
}

final class RenameWrittenTests: XCTestCase {

    func testAWrittenNoteIsRenamedOnlyBeforeItIsSubmitted() async throws {
        let store = CommandStore(directory: temporaryDirectory(self))
        let note = textCaptureCommand(spaceId: "space-1", text: "The gate is shut.", title: "old")
        try await store.insert(note)
        let sender = CommandSender(store: store, clientFor: { nil })

        let first = await sender.rename(id: note.id, title: "Gate")
        XCTAssertEqual(first, .renamed)
        var row = await store.all()[0]
        XCTAssertEqual(row.payload["title"]?.content, "Gate")
        XCTAssertEqual(row.payloadHash, hashPayload(row.payload))
        let cleared = await sender.rename(id: note.id, title: nil)
        XCTAssertEqual(cleared, .renamed)
        row = await store.all()[0]
        XCTAssertNil(row.payload["title"])
        XCTAssertEqual(row.payload["text"]?.content, "The gate is shut.")

        await store.markSubmitted(id: note.id)
        let late = await sender.rename(id: note.id, title: "Late")
        XCTAssertEqual(late, .started)
        await store.setEvidence(id: note.id, evidenceId: "ev-1")
        await store.markSent(id: note.id)
        let sent = await sender.rename(id: note.id, title: "Late")
        XCTAssertEqual(sent, .sent("ev-1"))
    }
}

final class NoteNameTests: XCTestCase {

    func testATypedNameIsTrimmedAndCarriesNoControlCharacters() {
        XCTAssertEqual(noteName("  Porto\nin\tspring \u{7}"), "Porto in spring")
        XCTAssertNil(noteName(" \n "))
        XCTAssertEqual(noteName(String(repeating: "a", count: 600))?.count, 500)
    }

    func testWhyANameWasNotSaved() {
        XCTAssertEqual(renameProblem(failure(403)), "You may read this note but not rename it.")
        XCTAssertEqual(renameProblem(failure(400, "Validation Failed", "title is too long")), "title is too long")
        XCTAssertEqual(renameProblem(failure(503)), "The name was not saved: the server could not be reached.")
    }
}
