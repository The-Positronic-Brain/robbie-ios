import XCTest
@testable import RobbieKit

/// What happens to the queues when their manifest cannot be read, or reads as damaged.
final class ManifestTests: XCTestCase {

    private var directory: URL!
    private var manifest: URL { directory.appendingPathComponent("outbox.json") }

    override func setUp() {
        directory = temporaryDirectory(self)
    }

    private func note(_ id: String) -> OutboxNote {
        OutboxNote(
            id: id, fileName: "\(id).m4a", mediaType: "audio/mp4", byteSize: 3, contentHash: "h",
            durationMs: 1, spaceId: "space-1", recordedAtEpochMs: 1, accountId: "ines"
        )
    }

    private func command(_ id: String) -> PendingCommand {
        var row = textCaptureCommand(spaceId: "space-1", text: "buy bread", title: nil)
        row.id = id
        return row
    }

    private func setReadable(_ url: URL, _ readable: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: readable ? 0o644 : 0o000], ofItemAtPath: url.path)
    }

    private func asideFiles(of name: String) throws -> [Data] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("\(name).unreadable") }
            .map { try Data(contentsOf: directory.appendingPathComponent($0)) }
    }

    func testAManifestThatCannotBeReadNowIsNeverOverwritten() async throws {
        try await OutboxStore(directory: directory).insert(note("old"))
        let before = try Data(contentsOf: manifest)
        try setReadable(manifest, false)

        // As before the first unlock: nothing may claim to be saved.
        let locked = OutboxStore(directory: directory)
        do {
            try await locked.insert(note("new"))
            XCTFail("claimed to be saved")
        } catch {}
        try setReadable(manifest, true)
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        XCTAssertTrue(try asideFiles(of: "outbox.json").isEmpty)

        // The same store picks up where it was once the file can be read.
        try await locked.insert(note("new"))
        let ids = await OutboxStore(directory: directory).all().map(\.id).sorted()
        XCTAssertEqual(ids, ["new", "old"])
    }

    func testACommandManifestThatCannotBeReadNowIsNeverOverwritten() async throws {
        try await CommandStore(directory: directory).insert(command("old"))
        let file = directory.appendingPathComponent("commands.json")
        try setReadable(file, false)
        let locked = CommandStore(directory: directory)
        do {
            try await locked.insert(command("new"))
            XCTFail("claimed to be saved")
        } catch {}
        try setReadable(file, true)
        let ids = await locked.all().map(\.id)
        XCTAssertEqual(ids, ["old"])
    }

    func testADamagedManifestIsSetAsideAndWhatCanBeReadIsKept() async throws {
        let store = OutboxStore(directory: directory)
        try await store.insert(note("first"))
        try await store.insert(note("second"))
        // Cut off in the middle of the second row.
        let whole = String(decoding: try Data(contentsOf: manifest), as: UTF8.self)
        let cut = whole.range(of: "second")!.upperBound
        let damaged = Data(whole[..<cut].utf8)
        try damaged.write(to: manifest)
        for name in ["first.m4a", "second.m4a", "live.m4a", "live.rec"] {
            try Data([1, 2, 3]).write(to: directory.appendingPathComponent(name))
        }

        let rows = await OutboxStore(directory: directory).all()
        XCTAssertEqual(rows.map(\.id).sorted(), ["first", "second"])
        XCTAssertEqual(rows.first { $0.id == "first" }?.accountId, "ines")
        // Its row is lost but its audio is not: it waits for someone to say whose it is.
        let found = rows.first { $0.id == "second" }
        XCTAssertNil(found?.accountId)
        XCTAssertEqual(found?.spaceId, "")
        XCTAssertEqual(found?.byteSize, 3)
        XCTAssertEqual(found?.contentHash, try sha256Of(fileAt: directory.appendingPathComponent("second.m4a")))
        XCTAssertEqual(try asideFiles(of: "outbox.json"), [damaged])
        // Saved at once: the next launch needs no recovery.
        let again = await OutboxStore(directory: directory).all().map(\.id).sorted()
        XCTAssertEqual(again, ["first", "second"])
    }

    func testASecondDamagedManifestDoesNotReplaceTheFirstOneSetAside() async throws {
        for text in ["garbage one", "garbage two"] {
            try Data(text.utf8).write(to: manifest)
            try await OutboxStore(directory: directory).insert(note(text))
        }
        XCTAssertEqual(
            try asideFiles(of: "outbox.json").map { String(decoding: $0, as: UTF8.self) }.sorted(),
            ["garbage one", "garbage two"]
        )
    }

    private func core(durationOf: @escaping @Sendable (URL) async -> Int64?) throws -> AppCore {
        let recordings = directory.appendingPathComponent("recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: recordings.appendingPathComponent("outbox.json"))
        try Data([1, 2, 3]).write(to: recordings.appendingPathComponent("lost.m4a"))
        return AppCore(
            directory: directory, sessions: InMemorySessionStore(), key: InMemorySigningKey(), durationOf: durationOf
        )
    }

    func testARecoveredRecordingGetsTheLengthTheAudioTells() async throws {
        let core = try core(durationOf: { _ in 5_000 })
        await core.recoverRecordings()
        let rows = await core.outbox.all()
        XCTAssertEqual(rows.map(\.durationMs), [5_000])
        // And it is saved.
        let again = await OutboxStore(directory: core.recordingsDirectory).all()
        XCTAssertEqual(again.map(\.durationMs), [5_000])
    }

    func testARecordingWhoseLengthIsUnknownIsListedAndSentWithoutOne() async throws {
        let core = try core(durationOf: { _ in nil })
        await core.recoverRecordings()
        let rows = await core.outbox.all()
        XCTAssertEqual(rows.map(\.durationMs), [0])
        XCTAssertEqual(localNotes(rows, []).map(\.item.durationMs), [nil])

        await core.outbox.claim(id: "lost", accountId: "ines")
        await core.outbox.setSpace(id: "lost", spaceId: "space-1")
        let server = FakeBrain()
        server.handler.value = { _ in (400, #"{"title":"Bad Request","status":400}"#) }
        let client = try BrainClient(
            baseURL: "https://brain.example", organizationId: "o", accessToken: { _ in "t" }, transport: server.transport
        )
        await Uploader(store: core.outbox, accountFor: { "ines" }) { client }.drain()
        let declared = try XCTUnwrap(server.requests("/v1/uploads").first)
        XCTAssertFalse(String(decoding: declared.body, as: UTF8.self).contains("duration_ms"))
    }
}

