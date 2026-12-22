import XCTest
@testable import RobbieKit

final class WireShapeTests: XCTestCase {

    func testATranscriptReportsWhichLinesAPersonCorrected() throws {
        let detail = try decode(AudioEvidenceDetail.self, """
            {"id":"ev-1","space_id":"space-1","ingest_state":"segmented","created_at":"2026-09-02T10:00:00Z",
             "transcript_edited_at":"2026-09-02T11:00:00Z","transcript":[
              {"id":"seg-1","ordinal":0,"content":"as heard","start_ms":0,"end_ms":1000,"speaker":null,
               "original_content":null,"original_speaker":null,"edited_at":null},
              {"id":"seg-2","ordinal":1,"content":"as fixed","start_ms":1000,"end_ms":2000,"speaker":"speaker_1",
               "original_content":"as misheard","original_speaker":null,"edited_at":"2026-09-02T11:00:00Z"}]}
            """)
        XCTAssertFalse(detail.transcript[0].corrected)
        XCTAssertTrue(detail.transcript[1].corrected)
        XCTAssertEqual(detail.transcript[1].originalContent, "as misheard")
        XCTAssertEqual(detail.transcriptEditedAt, "2026-09-02T11:00:00Z")
    }

    func testBeliefsDecodeWithNullsAndExtraFields() throws {
        let beliefs = try decode(Beliefs.self, """
            {"known_at":"2026-12-17 16:40:01.5-05","valid_at":"2026-12-17 16:40:01.5-05","truncated":true,
             "items":[{"id":"c1","space_id":"s1","mission_id":null,"statement":"The delivery is in March",
              "claim_type":"fact","confidence":null,"sensitivity":"internal","accepted_at":"2026-12-17T15:35:46.649Z",
              "retracted_at":null,"superseded_at":null,"valid_from":"2026-12-17T15:35:46.649Z","valid_to":null}]}
            """)
        XCTAssertTrue(beliefs.truncated)
        XCTAssertEqual(beliefs.items.first?.statement, "The delivery is in March")
        XCTAssertNil(beliefs.items.first?.confidence)
    }

    func testACutListMissesOnlyOlderClaimsWhenTheServerKeptTheNewest() throws {
        func misses(_ text: String) throws -> Bool { try decode(Beliefs.self, text).missesOnlyOlder }
        XCTAssertTrue(try misses(#"{"items":[],"truncated":true,"order":"newest"}"#))
        XCTAssertFalse(try misses(#"{"items":[],"truncated":true}"#))
        XCTAssertFalse(try misses(#"{"items":[],"truncated":true,"order":"oldest"}"#))
        XCTAssertTrue(try misses(#"{"items":[]}"#))
    }

    func testASearchResponseDecodesWithItsQuotedPassages() throws {
        let response = try decode(SearchResponse.self, """
            {"hits":[{"evidence_id":"e1","space_id":"s1","title":"Standup","score":0.8,"matched_by":["lexical"],
              "citations":[{"segment_id":"g1","evidence_id":"e1","start_offset":0,"end_offset":5,"snippet":"ship the release"}],
              "created_at":"2026-12-17T10:00:00Z","source_type":"device"}],
             "searched_space_ids":["s1"],"total_candidates":1,"took_ms":3,"degraded":["no semantic index"]}
            """)
        XCTAssertEqual(response.hits.first?.citations.first?.snippet, "ship the release")
        XCTAssertEqual(response.degraded, ["no semantic index"])
    }

    func testSharedTextBecomesADraftWithTheSubjectAsTitleOnlyWhenThereIsOne() {
        let plain = sharedDraft(subject: nil, text: "  Page\nhttps://example.org ")
        XCTAssertEqual(plain?.title, "")
        XCTAssertEqual(plain?.body, "Page\nhttps://example.org")
        XCTAssertEqual(sharedDraft(subject: "  A  long\ttitle ", text: "body")?.title, "A long title")
        XCTAssertNil(sharedDraft(subject: "subject only", text: "   "))
        XCTAssertNil(sharedDraft(subject: nil, text: nil))
    }
}

final class OpenLoopsTests: XCTestCase {

    private let page = """
        {"items":[
          {"id":"l1","space_id":"s","mission_id":"m1","mission_title":"Halcyon audit","question":"Who signs off?",
           "loop_type":"waiting_on","status":"open","blocked_on":"Lucia","due_at":null,"answer":null,"answered_at":null,
           "proposal":{"is_proposal":true,"answer":"Ines signs","proposed_at":"2026-12-02T00:00:00Z","proposed_by_agent_id":"a1"},
           "created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-02T00:00:00Z"},
          {"id":"l2","space_id":"s","mission_id":null,"mission_title":null,"question":"Call Mariana about Porto?",
           "loop_type":"question","status":"open","blocked_on":null,"due_at":"2026-12-30T00:00:00Z","answer":null,
           "answered_at":null,"proposal":null,"created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-01T00:00:00Z"}
        ],"next_cursor":"c2","something_new":1}
        """

    func testTheListDecodesAndAProposalIsNeverReadAsAnAnswer() throws {
        let list = try decode(OpenLoopList.self, page)
        XCTAssertEqual(list.nextCursor, "c2")
        let first = list.items[0].toOpenQuestion()
        XCTAssertEqual(first.loop.proposedAnswer, "Ines signs")
        XCTAssertEqual(openQuestionState(first.loop), .proposed)
        XCTAssertEqual(first.missionId, "m1")
        XCTAssertEqual(first.missionTitle, "Halcyon audit")
        let loose = list.items[1].toOpenQuestion()
        XCTAssertNil(loose.missionId)
        XCTAssertNil(loose.missionTitle)
        XCTAssertEqual(openQuestionState(loose.loop, now: parseInstant("2026-12-21T00:00:00Z")!), .open)
    }

    func testPagesAreAccumulatedUntilThereIsNoCursorOrOneRepeatsOrTheLimit() async {
        let pages: [String: ([Int], String?)] = ["": ([1, 2], "a"), "a": ([3, 4], "b"), "b": ([5], nil)]
        var seen: [String?] = []
        let all = await collectAllPages { cursor -> ([Int], String?) in
            seen.append(cursor)
            return pages[cursor ?? ""]!
        }
        XCTAssertEqual(all, [1, 2, 3, 4, 5])
        XCTAssertEqual(seen, [nil, "a", "b"])
        var calls = 0
        let repeated = await collectAllPages { _ -> ([Int], String?) in
            calls += 1
            return ([calls], "same")
        }
        XCTAssertEqual(repeated, [1, 2])
        calls = 0
        _ = await collectAllPages(maxPages: 3) { _ -> ([Int], String?) in
            calls += 1
            return ([calls], "c\(calls)")
        }
        XCTAssertEqual(calls, 3)
    }

    func testTheHomeCountsEveryOpenQuestionNotOnlyThoseOnMissions() throws {
        let mission = try decode(MissionListItem.self, #"{"id":"m","title":"Halcyon","state":"active","open_loop_count":"1"}"#)
        let summary = homeSummary(
            notes: [], queued: [], commands: [], review: [], unread: 0, missions: [mission], openQuestionCount: 4
        )
        XCTAssertEqual(summary.openQuestions, 4)
        XCTAssertEqual(summary.attention.first { $0.kind == .openQuestions }?.count, 4)
    }

    func testATransitionNamesTheMissionInThePayloadAndTheRevisionInTheEnvelope() throws {
        let command = missionTransitionCommand(spaceId: "s", missionId: "m1", toState: "blocked", reason: " waiting on Lucia ", expectedVersion: 4)
        XCTAssertEqual(
            canonicalJSON(command.payload), #"{"mission_id":"m1","reason":"waiting on Lucia","to_state":"blocked"}"#
        )
        XCTAssertEqual(command.expectedVersion, 4)
        func wire(_ version: Int?) throws -> String {
            let envelope = CommandEnvelope(
                clientCommandId: "c", deviceId: "d", issuedAt: "2026-12-21T00:00:00Z", spaceId: "s",
                commandType: "mission.create", payloadHash: "h", payload: .object([:]), expectedVersion: version
            )
            return String(decoding: try JSONEncoder().encode(envelope), as: UTF8.self)
        }
        XCTAssertTrue(try wire(4).contains(#""expected_version":4"#))
        XCTAssertFalse(try wire(nil).contains("expected_version"))
    }

    func testARefusedCreationKeepsItsReasonAndLeavesThePendingOnes() {
        var create = missionCreateCommand(spaceId: "s", title: "Lucia's move", objective: "Find a flat", definitionOfDone: "", startAfterCreate: true)
        create.state = .refused
        create.refusedReason = "Created as a draft; start it."
        XCTAssertTrue(pendingMissions([create]).isEmpty)
        XCTAssertEqual(refusedMissions([create]).map(\.title), ["Lucia's move"])
        XCTAssertEqual(refusedMissions([create]).map(\.reason), ["Created as a draft; start it."])
    }

    func testCreateAndStartWritesTheStartOnceAndADraftWritesNone() async throws {
        final class Server: CommandApi, @unchecked Sendable {
            var sent: [CommandEnvelope] = []
            func me() async throws -> MeResponse {
                MeResponse(user: User(id: "u", displayName: "Ines"), deviceId: "d")
            }
            func submitClientCommands(_ commands: [CommandEnvelope]) async throws -> ClientCommandBatchResult {
                sent += commands
                return ClientCommandBatchResult(results: commands.map {
                    BatchedCommandResult(
                        clientCommandId: $0.clientCommandId, status: "accepted",
                        result: $0.commandType == "mission.create" ? json(#"{"missionId":"m-new","version":1}"#) : nil
                    )
                })
            }
        }
        for (start, moves) in [(true, 1), (false, 0)] {
            let store = CommandStore(directory: temporaryDirectory(self))
            try await store.insert(missionCreateCommand(spaceId: "s", title: "Porto office", objective: "Sign", definitionOfDone: nil, startAfterCreate: start))
            let server = Server()
            await CommandSender(store: store) { server }.drain()
            let rows = await store.all().filter { $0.commandType == "mission.transition" }
            XCTAssertEqual(rows.count, moves)
            if start {
                XCTAssertEqual(rows.first?.payload["mission_id"]?.content, "m-new")
                XCTAssertEqual(rows.first?.payload["to_state"]?.content, "active")
                XCTAssertEqual(rows.first?.state, .sent)
                XCTAssertEqual(server.sent.last?.expectedVersion, 1)
            }
        }
    }

    func testARefusedMoveSaysWhy() {
        let conflict = ProblemDetails(title: "Conflict", status: 409, detail: "version 3")
        XCTAssertTrue(refusalReason("mission.transition", conflict).contains("changed somewhere else"))
        let forbidden = refusalReason("mission.transition", ProblemDetails(title: "Forbidden", status: 403, detail: "Agents cannot close."))
        XCTAssertTrue(forbidden.contains("as a person") && forbidden.contains("Agents cannot close."))
        XCTAssertEqual(refusalReason("claim.accept", ProblemDetails(status: 404, detail: "No such claim.")), "No such claim.")
    }
}
