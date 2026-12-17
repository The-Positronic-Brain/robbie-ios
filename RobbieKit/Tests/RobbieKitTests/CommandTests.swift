import XCTest
@testable import RobbieKit

/**
 The command queue: its digest, its payloads, how it drains, and how it is kept on disk.

 The digest vectors were produced by `hashPayload` in `packages/domain/src/hashing.ts`, the
 function the server checks against, and Android pins the same ones. They are pinned rather than
 recomputed because the property under test is that three implementations agree.
 */
final class CommandHashTests: XCTestCase {

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testMatchesTheServerForAnEmptyPayload() throws {
        XCTAssertEqual(hashPayload(try json("{}")), "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a")
    }

    func testMatchesTheServerForAFlatObject() throws {
        XCTAssertEqual(
            hashPayload(try json(#"{"kind":"text","text":"hello"}"#)),
            "46cee8b8f442bfcd66f664c7e73416bd0120c5741b5dd0e486a67d7d6911bcbb"
        )
    }

    func testSortsNestedKeysAndLeavesArraysAlone() throws {
        let value = try json(#"{"outer":{"z":1,"a":2},"arr":[3,1,2]}"#)
        XCTAssertEqual(canonicalJSON(value), #"{"arr":[3,1,2],"outer":{"a":2,"z":1}}"#)
        XCTAssertEqual(hashPayload(value), "080faf3d157990f81b5a57a5b42e0391714d3649214639bc3abd0e841bade082")
    }

    func testANullValueIsAValue() throws {
        XCTAssertEqual(
            hashPayload(try json(#"{"a":1,"b":null}"#)),
            "46e0ff59f6164548317489fbea1133a48f7a83c325c3535e44559c9619afb76b"
        )
    }

    func testEscapesTheWayTheServerEscapes() throws {
        XCTAssertEqual(
            hashPayload(try json(#"{"text":"transcripción — \"quoted\", tab\tand newline\n"}"#)),
            "5e0e52d2f0f14b9fdfc37f600296a18061c29039827ae29d34c012d8330ffd85"
        )
    }

    func testKeyOrderInTheSourceMakesNoDifference() throws {
        XCTAssertEqual(
            hashPayload(try json(#"{"kind":"text","text":"hello"}"#)),
            hashPayload(try json(#"{"text":"hello","kind":"text"}"#))
        )
    }
}

final class CommandPayloadTests: XCTestCase {

    func testAcceptSendsTheAssertionOnlyWhenItIsOne() {
        let plain = claimAcceptCommand(spaceId: "s", claimId: "c1", onMyWord: false)
        let asserted = claimAcceptCommand(spaceId: "s", claimId: "c1", onMyWord: true)
        XCTAssertEqual(canonicalJSON(plain.payload), #"{"claim_id":"c1"}"#)
        XCTAssertEqual(canonicalJSON(asserted.payload), #"{"claim_id":"c1","user_assertion":true}"#)
        XCTAssertEqual(plain.commandType, "claim.accept")
        XCTAssertEqual(plain.decidedClaimId, "c1")
    }

    func testWithdrawTrimsTheReason() {
        let command = claimRetractCommand(spaceId: "s", claimId: "c2", reason: "  It was wrong. \n")
        XCTAssertEqual(canonicalJSON(command.payload), #"{"claim_id":"c2","reason":"It was wrong."}"#)
        XCTAssertEqual(command.decidedClaimId, "c2")
    }

    func testAWrittenNoteIsMarkdownAndTheTitleIsOptional() {
        let titled = textCaptureCommand(spaceId: "s", text: " # Plan\n\nShip it. ", title: " Plan ")
        let untitled = textCaptureCommand(spaceId: "s", text: "Just text", title: "   ")
        XCTAssertEqual(
            canonicalJSON(titled.payload),
            ##"{"kind":"text","media_type":"text/markdown","text":"# Plan\n\nShip it.","title":"Plan"}"##
        )
        XCTAssertNil(untitled.payload["title"])
        XCTAssertNil(titled.decidedClaimId)
        // What the person types is theirs: no provenance label lowers it (ADR 0024).
        XCTAssertNil(titled.payload["source_type"])
    }

    func testTheDigestIsTakenOnceOverWhatWillBeSent() {
        let command = textCaptureCommand(spaceId: "s", text: "hello", title: nil)
        XCTAssertEqual(command.payloadHash, hashPayload(command.payload))
        XCTAssertEqual(command.payloadHash.count, 64)
    }
}

final class ReviewQueueDecodingTests: XCTestCase {

    func testReadsSupportCountAsTextOrNumber() throws {
        let body = """
        {"items":[
          {"id":"c1","space_id":"s","mission_id":null,"statement":"Held.","claim_type":"fact",
           "review_state":"accepted","confidence":0.9,"source_type":"user","model_id":null,
           "needs_review_reason":"A premise was withdrawn","needs_review_since":"2026-12-17T10:00:00Z",
           "created_at":"2026-12-16T10:00:00Z","support_count":"2"},
          {"id":"c2","space_id":"s","statement":"Proposed.","review_state":"proposed",
           "created_at":"2026-12-16T10:00:00Z","support_count":0}
        ]}
        """
        let queue = try JSONDecoder().decode(ReviewQueue.self, from: Data(body.utf8))
        XCTAssertEqual(queue.items.map(\.supportCount), [2, 0])
        XCTAssertTrue(queue.items[0].inDoubt)
        XCTAssertTrue(queue.items[0].acceptNeedsAssertion)
        XCTAssertFalse(queue.items[1].inDoubt)
        XCTAssertTrue(queue.items[1].acceptNeedsAssertion)
    }
}

// MARK: - Draining

private actor MemoryStore: CommandStoring {
    var rows: [PendingCommand] = []

    func seed(_ commands: PendingCommand...) { rows.append(contentsOf: commands) }
    func row(_ id: String) -> PendingCommand? { rows.first { $0.id == id } }

    func pending(limit: Int) -> [PendingCommand] {
        Array(rows.filter { $0.state == .pending }.sorted { $0.issuedAtMs < $1.issuedAtMs }.prefix(limit))
    }
    func markSent(id: String) { update(id) { $0.state = .sent } }
    func markRefused(id: String, reason: String) {
        update(id) {
            $0.state = .refused
            $0.refusedReason = reason
            $0.attempts += 1
        }
    }
    func markDeferred(id: String, error: String) {
        update(id) {
            $0.lastError = error
            $0.attempts += 1
        }
    }
    private func update(_ id: String, _ change: (inout PendingCommand) -> Void) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        change(&rows[i])
    }
}

private final class FakeApi: CommandApi, @unchecked Sendable {
    var deviceId: String? = "device-1"
    var reachable = true
    var answer: (CommandEnvelope) -> BatchedCommandResult? = {
        BatchedCommandResult(clientCommandId: $0.clientCommandId, status: "accepted")
    }
    private(set) var sent: [CommandEnvelope] = []

    func me() async throws -> MeResponse {
        guard reachable else { throw BrainError(ProblemDetails(title: "offline", status: 0)) }
        let device = deviceId.map { #""device_id":"\#($0)","# } ?? ""
        let body = #"{"user":{"id":"u","display_name":"A"},\#(device)"organizations":[],"spaces":[]}"#
        return try JSONDecoder().decode(MeResponse.self, from: Data(body.utf8))
    }

    func submitClientCommands(_ commands: [CommandEnvelope]) async throws -> ClientCommandBatchResult {
        sent.append(contentsOf: commands)
        return ClientCommandBatchResult(results: commands.compactMap(answer))
    }
}

final class CommandSenderTests: XCTestCase {

    private func command(_ id: String, at seconds: TimeInterval) -> PendingCommand {
        PendingCommand(
            id: id,
            spaceId: "s",
            commandType: "claim.accept",
            payload: .object(["claim_id": .string("c-\(id)")]),
            issuedAt: Date(timeIntervalSince1970: seconds)
        )
    }

    func testSendsInTheOrderThePersonDecidedAndMarksThemSent() async {
        let store = MemoryStore()
        await store.seed(command("b", at: 20), command("a", at: 10))
        let api = FakeApi()

        let result = await CommandSender(store: store) { api }.drain()

        XCTAssertEqual(result, .init(sent: 2))
        XCTAssertEqual(api.sent.map(\.clientCommandId), ["a", "b"])
        XCTAssertEqual(api.sent.first?.deviceId, "device-1")
        XCTAssertEqual(api.sent.first?.payloadHash, hashPayload(.object(["claim_id": .string("c-a")])))
        let a = await store.row("a")
        XCTAssertEqual(a?.state, .sent)
    }

    func testARefusalIsKeptWithTheServersWords() async {
        let store = MemoryStore()
        await store.seed(command("a", at: 10))
        let api = FakeApi()
        api.answer = {
            BatchedCommandResult(
                clientCommandId: $0.clientCommandId,
                status: "rejected",
                problem: ProblemDetails(title: "Bad", status: 400, detail: "This claim is already accepted."),
                retryable: false
            )
        }

        let result = await CommandSender(store: store) { api }.drain()

        XCTAssertEqual(result, .init(refused: 1))
        let row = await store.row("a")
        XCTAssertEqual(row?.state, .refused)
        XCTAssertEqual(row?.refusedReason, "This claim is already accepted.")
    }

    func testARetryableRejectionAndAMissingAnswerStayQueued() async {
        let store = MemoryStore()
        await store.seed(command("a", at: 10), command("b", at: 20))
        let api = FakeApi()
        api.answer = { envelope in
            envelope.clientCommandId == "a"
                ? BatchedCommandResult(clientCommandId: "a", status: "rejected", retryable: true)
                : nil
        }

        let result = await CommandSender(store: store) { api }.drain()

        XCTAssertEqual(result, .init(deferred: 2))
        let a = await store.row("a")
        let b = await store.row("b")
        XCTAssertEqual(a?.state, .pending)
        XCTAssertEqual(b?.state, .pending)
        XCTAssertEqual(b?.lastError, "The server did not answer for this.")
    }

    func testAnUnreachableServerTouchesNothing() async {
        let store = MemoryStore()
        await store.seed(command("a", at: 10))
        let api = FakeApi()
        api.reachable = false

        let result = await CommandSender(store: store) { api }.drain()

        XCTAssertEqual(result, .init(deferred: 1))
        XCTAssertTrue(api.sent.isEmpty)
        let row = await store.row("a")
        XCTAssertEqual(row?.attempts, 0)
    }

    func testASessionWithNoDeviceCannotDescribeItsQueue() async {
        let store = MemoryStore()
        await store.seed(command("a", at: 10))
        let api = FakeApi()
        api.deviceId = nil

        let result = await CommandSender(store: store) { api }.drain()

        XCTAssertEqual(result, .init(refused: 1))
        XCTAssertTrue(api.sent.isEmpty)
    }

    func testNothingQueuedMeansNoClientIsBuilt() async {
        let store = MemoryStore()
        let result = await CommandSender(store: store) {
            XCTFail("no client should be needed for an empty queue")
            return nil
        }.drain()
        XCTAssertEqual(result, .init())
    }
}

final class CommandStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("robbie-commands-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testAQueuedNoteSurvivesARestartWithItsDigestIntact() async throws {
        let note = textCaptureCommand(spaceId: "s", text: "Written offline — \"quoted\".", title: "Train")
        try await CommandStore(directory: directory).insert(note)

        let reopened = CommandStore(directory: directory)
        let rows = await reopened.pending(limit: 50)
        XCTAssertEqual(rows, [note])
        XCTAssertEqual(rows.first.map { hashPayload($0.payload) }, note.payloadHash)
    }

    func testOnlyARefusedDecisionCanBeDismissed() async throws {
        let store = CommandStore(directory: directory)
        let waiting = claimAcceptCommand(spaceId: "s", claimId: "c1", onMyWord: false)
        let refused = claimAcceptCommand(spaceId: "s", claimId: "c2", onMyWord: false)
        try await store.insert(waiting)
        try await store.insert(refused)
        await store.markRefused(id: refused.id, reason: "No.")

        await store.dismiss(id: waiting.id)
        await store.dismiss(id: refused.id)

        let left = await store.unsent().map(\.id)
        XCTAssertEqual(left, [waiting.id])
    }

    func testSentRowsAreNotKept() async throws {
        let store = CommandStore(directory: directory)
        let command = claimAcceptCommand(spaceId: "s", claimId: "c1", onMyWord: false)
        try await store.insert(command)
        await store.markSent(id: command.id)

        let unsent = await store.unsent()
        let reopened = await CommandStore(directory: directory).unsent()
        XCTAssertTrue(unsent.isEmpty)
        XCTAssertTrue(reopened.isEmpty)
    }
}
