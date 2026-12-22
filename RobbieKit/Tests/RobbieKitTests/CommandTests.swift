import XCTest
@testable import RobbieKit

/**
 The digest vectors were produced by `hashPayload` in `packages/domain/src/hashing.ts`, the
 function the server checks against, and Android pins the same ones.
 */
final class CommandHashTests: XCTestCase {

    func testMatchesTheServerForAnEmptyPayload() {
        XCTAssertEqual(hashPayload(json("{}")), "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a")
    }

    func testMatchesTheServerForAFlatObject() {
        XCTAssertEqual(
            hashPayload(json(#"{"kind":"text","text":"hello"}"#)),
            "46cee8b8f442bfcd66f664c7e73416bd0120c5741b5dd0e486a67d7d6911bcbb"
        )
    }

    func testSortsNestedKeysAndLeavesArraysAlone() {
        let value = json(#"{"outer":{"z":1,"a":2},"arr":[3,1,2]}"#)
        XCTAssertEqual(canonicalJSON(value), #"{"arr":[3,1,2],"outer":{"a":2,"z":1}}"#)
        XCTAssertEqual(hashPayload(value), "080faf3d157990f81b5a57a5b42e0391714d3649214639bc3abd0e841bade082")
    }

    func testANullValueIsAValue() {
        XCTAssertEqual(
            hashPayload(json(#"{"a":1,"b":null}"#)),
            "46e0ff59f6164548317489fbea1133a48f7a83c325c3535e44559c9619afb76b"
        )
    }

    func testEscapesTheWayTheServerEscapes() {
        XCTAssertEqual(
            hashPayload(json(#"{"text":"transcripción — \"quoted\", tab\tand newline\n"}"#)),
            "5e0e52d2f0f14b9fdfc37f600296a18061c29039827ae29d34c012d8330ffd85"
        )
    }

    func testKeyOrderInTheSourceMakesNoDifference() {
        XCTAssertEqual(
            hashPayload(json(#"{"kind":"text","text":"hello"}"#)),
            hashPayload(json(#"{"text":"hello","kind":"text"}"#))
        )
    }
}

final class CommandPayloadTests: XCTestCase {

    func testATranscriptCorrectionCarriesOnlyWhatChanged() {
        let command = transcriptCorrectionCommand(spaceId: "space-1", evidenceId: "ev-1", patches: [
            TranscriptPatch(id: "seg-1", content: "Robbie will need the column"),
            TranscriptPatch(id: "seg-2", speaker: "speaker_2"),
        ])
        XCTAssertEqual(command.commandType, "transcript.correct")
        // Absent, not null: the server reads an omitted field as "leave this alone".
        XCTAssertEqual(
            canonicalJSON(command.payload),
            #"{"evidence_id":"ev-1","segments":[{"content":"Robbie will need the column","id":"seg-1"},{"id":"seg-2","speaker":"speaker_2"}]}"#
        )
    }

    func testTheStoredDigestMatchesThePinnedVector() {
        let command = transcriptCorrectionCommand(
            spaceId: "space-1", evidenceId: "ev-1",
            patches: [TranscriptPatch(id: "seg-1", content: "Robbie will need the column")]
        )
        XCTAssertEqual(command.payloadHash, "0e9662c1775137e06fe89683f30f5a2142d8dc9902791dce470e29e85edb4510")
    }

    func testAClaimProposalCitesTheRecordingAndTheLine() {
        let command = claimProposalCommand(
            spaceId: "space-1", statement: "  The budget is fixed at 50k.  ", claimType: "constraint",
            missionId: "mission-1", evidenceId: "ev-1", segmentId: "seg-1", excerpt: "fifty thousand, fixed"
        )
        XCTAssertEqual(command.commandType, "claim.propose")
        XCTAssertEqual(command.payload["statement"]?.content, "The budget is fixed at 50k.")
        XCTAssertEqual(command.payload["mission_id"]?.content, "mission-1")
        let support = command.payload["support"]?.arrayValue?.first
        XCTAssertEqual(support?["evidence_id"]?.content, "ev-1")
        XCTAssertEqual(support?["segment_id"]?.content, "seg-1")
        XCTAssertEqual(support?["excerpt"]?.content, "fifty thousand, fixed")
        // Optional, not nullable.
        let loose = claimProposalCommand(
            spaceId: "s", statement: "Anything.", claimType: "fact", missionId: nil,
            evidenceId: "ev-1", segmentId: "seg-1", excerpt: "x"
        )
        XCTAssertNil(loose.payload["mission_id"])
    }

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
        XCTAssertNil(transcriptCorrectionCommand(spaceId: "s", evidenceId: "ev", patches: []).decidedClaimId)
    }

    func testAWrittenNoteIsMarkdownAndTheTitleIsOptional() {
        let titled = textCaptureCommand(spaceId: "s", text: " # Plan\n\nShip it. ", title: " Plan ")
        let untitled = textCaptureCommand(spaceId: "s", text: "Just text", title: "   ")
        XCTAssertEqual(
            canonicalJSON(titled.payload),
            ##"{"kind":"text","media_type":"text/markdown","text":"# Plan\n\nShip it.","title":"Plan"}"##
        )
        XCTAssertNil(untitled.payload["title"])
        // What the person types is theirs: no provenance label lowers it (ADR 0024).
        XCTAssertNil(titled.payload["source_type"])
        XCTAssertEqual(titled.payloadHash, hashPayload(titled.payload))
    }
}

// MARK: - Draining

private final class FakeCommandServer: CommandApi, @unchecked Sendable {
    var deviceId: String? = "device-1"
    var reachable = true
    var submitFails: (any Error)?
    var answer: (CommandEnvelope) -> BatchedCommandResult? = {
        BatchedCommandResult(clientCommandId: $0.clientCommandId, status: "accepted")
    }
    private(set) var sent: [CommandEnvelope] = []

    func me() async throws -> MeResponse {
        guard reachable else { throw failure(0, "unreachable") }
        return MeResponse(user: User(id: "u-1", displayName: "Ines"), deviceId: deviceId)
    }

    func submitClientCommands(_ commands: [CommandEnvelope]) async throws -> ClientCommandBatchResult {
        if let submitFails { throw submitFails }
        sent += commands
        return ClientCommandBatchResult(results: commands.compactMap(answer))
    }
}

final class CommandSenderTests: XCTestCase {

    private func command(_ type: String, at: TimeInterval) -> PendingCommand {
        PendingCommand(
            spaceId: "space-b", commandType: type, payload: .object(["statement": .string(type)]),
            issuedAt: Date(timeIntervalSince1970: at)
        )
    }

    private func store(_ commands: PendingCommand...) async throws -> CommandStore {
        let store = CommandStore(directory: temporaryDirectory(self))
        for command in commands { try await store.insert(command) }
        return store
    }

    private func state(_ store: CommandStore, _ command: PendingCommand) async -> PendingCommand? {
        await store.all().first { $0.id == command.id }
    }

    func testAnEmptyQueueBuildsNoClient() async throws {
        let store = try await store()
        let result = await CommandSender(store: store) {
            XCTFail("no client should be needed for an empty queue")
            return nil
        }.drain()
        XCTAssertEqual(result, .init())
    }

    func testSendsInTheOrderThePersonMadeThem() async throws {
        let store = try await store(command("a", at: 0.3), command("b", at: 0.1), command("c", at: 0.2))
        let server = FakeCommandServer()
        await CommandSender(store: store) { server }.drain()
        // Queue order, which is the order they were put in.
        XCTAssertEqual(server.sent.map { $0.payload["statement"]?.content }, ["a", "b", "c"])
        XCTAssertEqual(server.sent.first?.deviceId, "device-1")
        XCTAssertEqual(server.sent.first?.issuedAt, "1970-01-01T00:00:00.300Z")
    }

    func testAcceptedAndReplayedCountAsSent() async throws {
        let first = command("claim.propose", at: 1), second = command("claim.propose", at: 2)
        let store = try await store(first, second)
        let server = FakeCommandServer()
        server.answer = {
            BatchedCommandResult(clientCommandId: $0.clientCommandId, status: $0.clientCommandId == first.id ? "replayed" : "accepted")
        }
        let result = await CommandSender(store: store) { server }.drain()
        XCTAssertEqual(result, .init(sent: 2))
        let left = await store.pending()
        XCTAssertTrue(left.isEmpty)
        XCTAssertEqual(server.sent.first?.payloadHash, hashPayload(server.sent.first!.payload))
    }

    func testARefusalIsTerminalAndKeepsItsReason() async throws {
        let queued = command("claim.propose", at: 1)
        let store = try await store(queued)
        let server = FakeCommandServer()
        server.answer = {
            BatchedCommandResult(
                clientCommandId: $0.clientCommandId, status: "rejected",
                problem: ProblemDetails(title: "Not Found", status: 404, detail: "No such claim."), retryable: false
            )
        }
        let result = await CommandSender(store: store) { server }.drain()
        XCTAssertEqual(result, .init(refused: 1))
        let row = await state(store, queued)
        XCTAssertEqual(row?.state, .refused)
        XCTAssertEqual(row?.refusedReason, "No such claim.")
    }

    func testARetryableRejectionAndSilenceStayQueued() async throws {
        let busy = command("claim.propose", at: 1), unanswered = command("claim.propose", at: 2)
        let store = try await store(busy, unanswered)
        let server = FakeCommandServer()
        server.answer = { envelope in
            envelope.clientCommandId == busy.id
                ? BatchedCommandResult(clientCommandId: busy.id, status: "rejected", retryable: true)
                : nil
        }
        let result = await CommandSender(store: store) { server }.drain()
        XCTAssertEqual(result, .init(deferred: 2))
        let left = await store.pending()
        XCTAssertEqual(left.count, 2)
        XCTAssertEqual(left.last?.lastError, "The server did not answer for this.")
    }

    func testOneRefusalDoesNotTakeTheRestWithIt() async throws {
        let good = command("claim.propose", at: 1), bad = command("claim.propose", at: 2)
        let alsoGood = command("transcript.correct", at: 3)
        let store = try await store(good, bad, alsoGood)
        let server = FakeCommandServer()
        server.answer = {
            BatchedCommandResult(clientCommandId: $0.clientCommandId, status: $0.clientCommandId == bad.id ? "rejected" : "accepted")
        }
        let result = await CommandSender(store: store) { server }.drain()
        XCTAssertEqual(result, .init(sent: 2, refused: 1))
    }

    func testAnUnreachableServerTouchesNothing() async throws {
        let queued = command("claim.propose", at: 1)
        let store = try await store(queued)
        let server = FakeCommandServer()
        server.reachable = false
        let result = await CommandSender(store: store) { server }.drain()
        XCTAssertEqual(result, .init(deferred: 1))
        let row = await state(store, queued)
        XCTAssertEqual(row?.attempts, 0)
        XCTAssertEqual(row?.state, .pending)
    }

    func testARefusedBatchRefusesNothing() async throws {
        let queued = command("claim.propose", at: 1)
        let store = try await store(queued)
        let server = FakeCommandServer()
        server.submitFails = failure(400, "Bad Request", "Too many.")
        let result = await CommandSender(store: store) { server }.drain()
        XCTAssertEqual(result, .init(deferred: 1))
        let row = await state(store, queued)
        XCTAssertEqual(row?.state, .pending)
        XCTAssertEqual(row?.lastError, "Too many.")
    }

    func testASessionWithNoDeviceCannotDescribeItsQueue() async throws {
        let store = try await store(command("claim.propose", at: 1))
        let server = FakeCommandServer()
        server.deviceId = nil
        let result = await CommandSender(store: store) { server }.drain()
        XCTAssertEqual(result, .init(refused: 1))
        XCTAssertTrue(server.sent.isEmpty)
    }

    func testOnlyTheSignedInAccountsRowsWithADestinationAreSent() async throws {
        let mine = command("claim.propose", at: 1).owned(by: "ines")
        let theirs = command("claim.propose", at: 2).owned(by: "lucia")
        var undecided = command("claim.propose", at: 3).owned(by: "ines")
        undecided.spaceId = ""
        let store = try await store(mine, theirs, undecided)
        let server = FakeCommandServer()
        await CommandSender(store: store, accountFor: { "ines" }) { server }.drain()
        XCTAssertEqual(server.sent.map(\.clientCommandId), [mine.id])
    }

    func testEvidenceAndDecisionVersionAreRememberedFromTheAnswer() async throws {
        let note = textCaptureCommand(spaceId: "s", text: "hello", title: nil)
        let link = missionNoteCommand(.linkNote, spaceId: "s", missionId: "m", evidenceId: "e")
        let store = try await store(note, link)
        let server = FakeCommandServer()
        server.answer = {
            BatchedCommandResult(
                clientCommandId: $0.clientCommandId, status: "accepted",
                result: $0.clientCommandId == note.id ? json(#"{"evidenceId":"ev-9"}"#) : json(#"{"decision_version":4}"#)
            )
        }
        await CommandSender(store: store) { server }.drain()
        let rows = await store.all()
        XCTAssertEqual(rows.map(\.evidenceId), ["ev-9", nil])
        XCTAssertEqual(rows.map(\.decisionVersion), [nil, 4])
    }

    func testAWrittenNoteDeletedBeforeItIsSentNeverIs() async throws {
        let queued = command("capture.create", at: 1)
        let store = try await store(queued)
        let server = FakeCommandServer()
        let sender = CommandSender(store: store) { server }
        let removal = await sender.delete(id: queued.id)
        XCTAssertEqual(removal, .erased)
        await sender.drain()
        XCTAssertTrue(server.sent.isEmpty)
    }

    func testALostAnswerIsSettledBySendingAgain() async throws {
        let queued = command("capture.create", at: 1)
        let store = try await store(queued)
        let server = FakeCommandServer()
        server.submitFails = failure(0, "dropped")
        let sender = CommandSender(store: store) { server }
        await sender.drain()

        var removal = await sender.delete(id: queued.id)
        XCTAssertEqual(removal, .unsure)
        let row = await state(store, queued)
        XCTAssertNotNil(row)

        server.submitFails = nil
        server.answer = {
            BatchedCommandResult(
                clientCommandId: $0.clientCommandId, status: "accepted",
                result: .object(["evidenceId": .string("ev-1")])
            )
        }
        removal = await sender.delete(id: queued.id)
        XCTAssertEqual(removal, .sent("ev-1"))
    }

}

final class CommandStoreTests: XCTestCase {

    func testAQueuedNoteSurvivesARestartWithItsDigestIntact() async throws {
        let directory = temporaryDirectory(self)
        let note = textCaptureCommand(spaceId: "s", text: "Written offline — \"quoted\".", title: "Train")
        try await CommandStore(directory: directory).insert(note)

        let rows = await CommandStore(directory: directory).pending()
        XCTAssertEqual(rows.map(\.id), [note.id])
        XCTAssertEqual(rows.first.map { hashPayload($0.payload) }, note.payloadHash)
    }

    func testAQueueTheFirstIosAppWroteIsStillRead() async throws {
        let directory = temporaryDirectory(self)
        let old = """
        [{"id":"c1","spaceId":"s","commandType":"capture.create","payload":{"kind":"text","text":"a"},
          "payloadHash":"h","issuedAtMs":1700000000000,"state":"pending","attempts":1},
         {"id":"c2","spaceId":"s","commandType":"claim.accept","payload":{"claim_id":"x"},
          "payloadHash":"h","issuedAtMs":1700000000001,"state":"sent","attempts":0}]
        """
        try Data(old.utf8).write(to: directory.appendingPathComponent("commands.json"))
        let rows = await CommandStore(directory: directory).all()
        XCTAssertEqual(rows.map(\.id), ["c1", "c2"])
        // What was already sent is not shown again as a note still on its way.
        XCTAssertEqual(rows.map(\.listed), [false, true])
    }

    func testOneUnreadableRowDoesNotTakeTheQueueWithIt() async throws {
        let directory = temporaryDirectory(self)
        let manifest = directory.appendingPathComponent("commands.json")
        let text = """
        [{"nonsense":true},
         {"id":"c1","spaceId":"s","commandType":"x","payload":{},"payloadHash":"h","issuedAtMs":1,"state":"pending"}]
        """
        try Data(text.utf8).write(to: manifest)
        let store = CommandStore(directory: directory)
        let rows = await store.all()
        XCTAssertEqual(rows.map(\.id), ["c1"])
        XCTAssertEqual(try Data(contentsOf: manifest.appendingPathExtension("unreadable")), Data(text.utf8))
    }
}
