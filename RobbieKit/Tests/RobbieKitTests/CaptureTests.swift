import XCTest
@testable import RobbieKit

@MainActor
private final class FakeMic: Microphone {
    var events: [String] = []
    var starts = true
    private var file: URL?

    private func sidecar(_ file: URL) -> String {
        (try? String(contentsOf: file.deletingPathExtension().appendingPathExtension("rec"), encoding: .utf8)) ?? ""
    }

    func start(writingTo file: URL) -> Bool {
        // The owner is on disk before the microphone opens.
        XCTAssertTrue(sidecar(file).contains("\"accountId\":\"ines\""))
        try? Data(repeating: 1, count: 8).write(to: file)
        self.file = file
        events.append("mic on")
        return starts
    }

    func stop() async -> Bool {
        XCTAssertTrue(sidecar(file!).contains("\"stopping\":true"))
        events.append("mic off")
        return true
    }
}

@MainActor
final class CaptureSessionTests: XCTestCase {

    private var directory: URL!
    private var store: OutboxStore!
    private var recordings: FinishedRecordings!
    private var session: CaptureSession!
    private var time: Int64 = 0
    private var filed = 0
    private let spaces = [Space(id: "porto", name: "Porto", role: "editor")]
    private let target = CaptureTarget(accountId: "ines", spaceId: "porto")

    override func setUp() async throws {
        directory = temporaryDirectory(self)
        store = OutboxStore(directory: directory)
        let spaces = spaces
        recordings = FinishedRecordings(store: store, spacesOf: { _ in spaces })
        session = CaptureSession(recordings: recordings, elapsed: { [unowned self] in time }, onFiled: { [unowned self] in filed += 1 })
    }

    private func audio(_ name: String) -> URL { directory.appendingPathComponent("\(name).m4a") }

    private func press(_ name: String) {
        session.tap { session.request(file: audio(name), to: target, startedAtEpochMs: 500) }
    }

    private func begin(_ mic: FakeMic) async {
        session.begin(mic)
        await session.settle()
    }

    func testAnyStopKeepsTheTitleAndVoicesChoice() async {
        press("a")
        await begin(FakeMic())
        session.describe(title: "Call with Mariana", diarize: true)
        time = 900
        session.stop()
        await session.settle()
        let row = await store.all().first
        XCTAssertEqual(row?.title, "Call with Mariana")
        XCTAssertEqual(row?.diarize, true)
        XCTAssertEqual(row?.durationMs, 900)
        XCTAssertEqual(row?.accountId, "ines")
        XCTAssertEqual(row?.spaceId, "porto")
        XCTAssertEqual(filed, 1)
        XCTAssertEqual(session.phase, .idle)
    }

    func testTheLastQueuedRecordingIsKnownUntilAnotherStarts() async {
        press("a")
        await begin(FakeMic())
        XCTAssertNil(session.filed)
        session.stop()
        await session.settle()
        XCTAssertEqual(session.filed, "a")
        press("b")
        XCTAssertNil(session.filed)
    }

    func testVoicesChosenBeforeTheMicrophoneOpensAreKept() async {
        press("a")
        session.describe(title: nil, diarize: true)
        await begin(FakeMic())
        session.stop()
        await session.settle()
        let row = await store.all().first
        XCTAssertEqual(row?.diarize, true)
    }

    func testATakeThatCannotBeQueuedIsReportedAndItsAudioKept() async throws {
        // A directory where the manifest goes: every insert throws.
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("outbox.json/blocked"), withIntermediateDirectories: true
        )
        press("a")
        await begin(FakeMic())
        time = 900
        session.stop()
        await session.settle()
        XCTAssertEqual(session.unsaved, 1)
        XCTAssertEqual(filed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio("a").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("a.rec").path))
        XCTAssertEqual(session.phase, .idle)
    }

    func testATapWhileStartingMeansStopAndTheMicrophoneStaysShut() async {
        let mic = FakeMic()
        press("a")
        XCTAssertEqual(session.phase, .starting)
        press("b")
        XCTAssertEqual(session.phase, .closing)
        press("c")
        await begin(mic)
        XCTAssertTrue(mic.events.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("a.rec").path))
        XCTAssertEqual(session.phase, .idle)
    }

    func testATapWhileClosingIsIgnoredAndStartsNoSecondTake() async {
        let mic = FakeMic()
        press("a")
        await begin(mic)
        XCTAssertEqual(session.phase, .recording)
        press("b")
        XCTAssertEqual(session.phase, .closing)
        press("c")
        XCTAssertFalse(session.request(file: audio("d"), to: target, startedAtEpochMs: 500))
        await session.settle()
        let ids = await store.all().map(\.id)
        XCTAssertEqual(ids, ["a"])
        XCTAssertEqual(mic.events, ["mic on", "mic off"])
    }

    func testAMicrophoneThatWillNotStartLeavesNothing() async {
        let mic = FakeMic()
        mic.starts = false
        press("a")
        await begin(mic)
        XCTAssertEqual(session.phase, .idle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audio("a").path))
        let rows = await store.all()
        XCTAssertTrue(rows.isEmpty)
    }
}

final class FinishedRecordingsTests: XCTestCase {

    private let spaces = [
        Space(id: "ines-private", name: "Ines", kind: "personal", role: "owner"),
        Space(id: "porto", name: "Porto", role: "editor"),
    ]

    private var directory: URL!
    private var store: OutboxStore!

    override func setUp() {
        directory = temporaryDirectory(self)
        store = OutboxStore(directory: directory)
    }

    private func recordings(durationOf: @escaping @Sendable (URL) async -> Int64? = { _ in nil }) -> FinishedRecordings {
        let spaces = spaces
        return FinishedRecordings(store: store, spacesOf: { _ in spaces }, durationOf: durationOf)
    }

    @discardableResult
    private func record(_ recordings: FinishedRecordings, _ name: String, owner: String? = "ines", space: String = "porto") throws -> URL {
        let file = directory.appendingPathComponent("\(name).m4a")
        try recordings.begin(file, to: CaptureTarget(accountId: owner, spaceId: space), mediaType: "audio/mp4", startedAtEpochMs: 500)
        try Data(repeating: 1, count: 8).write(to: file)
        return file
    }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }

    func testAFinishedRecordingIsFiledOnceAndRecoveredOnlyWhenItsOwnerIsKnown() async throws {
        let first = recordings()
        let closed = try record(first, "closed")
        first.describe(closed, title: "Call", diarize: true)
        try first.finish(closed, durationMs: 900)
        try first.finish(try record(first, "ownerless", owner: nil), durationMs: 900)
        try Data(repeating: 1, count: 8).write(to: directory.appendingPathComponent("stray.m4a"))

        let after = recordings()
        let count = await after.recover(directory)
        XCTAssertEqual(count, 1)
        let row = await store.all().first
        XCTAssertEqual(row?.title, "Call")
        XCTAssertEqual(row?.diarize, true)
        XCTAssertEqual(row?.recordedAtEpochMs, 500)
        let again = try await after.file(closed)
        XCTAssertFalse(again)
        let more = await after.recover(directory)
        XCTAssertEqual(more, 0)
        XCTAssertTrue(exists("stray.m4a"))
    }

    func testWhatThisProcessIsStillRecordingIsLeftAlone() async throws {
        let live = recordings { _ in 1000 }
        try record(live, "open")
        let count = await live.recover(directory)
        XCTAssertEqual(count, 0)
        XCTAssertTrue(exists("open.m4a"))
    }

    func testAfterADeadProcessWhatPlaysIsFiledAndWhatDoesNotIsDroppedUnlessItDiedStopping() async throws {
        let first = recordings()
        let closed = try record(first, "closed")
        try first.stopping(closed)
        try first.stopping(try record(first, "broken"))
        try record(first, "cut")
        try record(first, "silent")

        let interrupted = Box<[Bool]>([])
        let after = recordings { ["broken.m4a", "silent.m4a"].contains($0.lastPathComponent) ? nil : 1234 }
        let count = await after.recover(directory) { kept in interrupted.change { $0.append(kept) } }
        XCTAssertEqual(count, 2)
        let ids = await store.all().map(\.id).sorted()
        XCTAssertEqual(ids, ["closed", "cut"])
        XCTAssertTrue(exists("broken.m4a"))
        XCTAssertFalse(exists("silent.m4a"))
        XCTAssertEqual(interrupted.value.sorted { !$0 && $1 }, [false, true])
    }

    func testLosingAccessWhileRecordingFilesItAsRefused() async throws {
        let first = recordings()
        let file = try record(first, "gone", space: "halcyon")
        try first.finish(file, durationMs: 5)
        try await first.file(file)
        let row = await store.all().first
        XCTAssertEqual(row?.state, .refused)
        XCTAssertNotNil(row?.lastError)
    }
}
