import XCTest
@testable import RobbieKit

private func mission(_ id: String, _ state: String, priority: Int? = nil, updated: String? = nil, loops: Int? = 0) throws -> MissionListItem {
    var fields = [#""id":"\#(id)""#, #""title":"Mission \#(id)""#, #""state":"\#(state)""#]
    if let priority { fields.append(#""priority":\#(priority)"#) }
    if let updated { fields.append(#""updated_at":"\#(updated)""#) }
    if let loops { fields.append(#""open_loop_count":"\#(loops)""#) }
    return try decode(MissionListItem.self, "{\(fields.joined(separator: ","))}")
}

final class MissionsTests: XCTestCase {

    func testTheListDecodesCountsSentAsStringsOrNumbers() throws {
        let list = try decode(MissionList.self, """
            {"items":[
              {"id":"m1","space_id":"s","title":"Meridian launch","objective":"Ship it","state":"review",
               "priority":2,"due_at":null,"created_at":"2026-12-01T00:00:00Z","updated_at":"2026-12-02T00:00:00Z",
               "open_loop_count":"3","claims_needing_review":"1"},
              {"id":"m2","title":"Porto office","state":"active","open_loop_count":0}
            ],"next_cursor":null}
            """)
        XCTAssertEqual(list.items[0].openLoopCount, 3)
        XCTAssertEqual(list.items[0].claimsInDoubt, 1)
        XCTAssertEqual(list.items[0].priority, 2)
        XCTAssertEqual(list.items[1].openLoopCount, 0)
        XCTAssertNil(list.items[1].claimsInDoubt)
    }

    func testTheSnapshotDecodesWithAProposedAnswer() throws {
        let snapshot = try decode(MissionSnapshot.self, """
            {"mission":{"id":"m1","organization_id":"o","space_id":"s","intent_id":null,"title":"Halcyon audit",
              "objective":"Close the audit","definition_of_done":"Signed report","state":"active","state_reason":null,
              "priority":0,"due_at":null,"closed_at":null,"created_by":null,"created_at":"2026-12-01T00:00:00Z",
              "updated_at":"2026-12-01T00:00:00Z","sensitivity":"internal"},
             "version":2,"revision":4,
             "open_loops":[{"id":"l1","question":"Who signs?","loop_type":"waiting_on","blocked_on":"Lucia",
               "due_at":null,"proposed_answer":"Ines signs","proposed_at":"2026-12-02T00:00:00Z"}],
             "recent_decisions":[],"verified_claims":[{"id":"c1","statement":"The report is due Friday","confidence":null}],
             "claims_needing_review":[],"open_contradictions":[],"artifacts":[]}
            """)
        XCTAssertEqual(snapshot.mission.definitionOfDone, "Signed report")
        XCTAssertEqual(snapshot.version, 2)
        XCTAssertEqual(snapshot.revision, 4)
        XCTAssertEqual(snapshot.openLoops.first?.proposedAnswer, "Ines signs")
        XCTAssertEqual(openQuestionState(try XCTUnwrap(snapshot.openLoops.first)), .proposed)
    }

    func testTransitionsMirrorTheServersStateMachine() {
        XCTAssertTrue(canTransitionMission(from: "draft", to: "active"))
        XCTAssertFalse(canTransitionMission(from: "draft", to: "blocked"))
        XCTAssertFalse(canTransitionMission(from: "active", to: "active"))
        XCTAssertTrue(canTransitionMission(from: "done", to: "active"))
        XCTAssertFalse(canTransitionMission(from: "done", to: "review"))
        XCTAssertTrue(transitionNeedsReason("done") && transitionNeedsReason("blocked"))
        XCTAssertFalse(transitionNeedsReason("review"))
        for state in MissionStates.all {
            let actions = missionActions(state)
            XCTAssertFalse(actions.isEmpty)
            for action in actions {
                XCTAssertTrue(canTransitionMission(from: state, to: action.toState), "\(state) -> \(action.toState)")
                XCTAssertEqual(action.needsReason, transitionNeedsReason(action.toState))
            }
            XCTAssertEqual(actions.filter(\.primary).count, 1)
        }
        XCTAssertEqual(missionActions("review").first?.label, "Mark done")
        XCTAssertEqual(missionActions("draft").first?.label, "Start")
        XCTAssertEqual(missionActions("abandoned").map(\.toState), ["active"])
        XCTAssertEqual(missionActions("active").first { $0.toState == "done" }?.closes, true)
    }

    func testMissionsGroupByWhatNeedsAPersonFirst() throws {
        let groups = groupMissions([
            try mission("a", "active", priority: 0, updated: "2026-12-01"),
            try mission("b", "active", priority: 0, updated: "2026-12-03"),
            try mission("c", "active", priority: 5, updated: "2026-11-01"),
            try mission("d", "done"), try mission("e", "review"), try mission("f", "draft"),
            try mission("g", "blocked"), try mission("h", "abandoned"),
        ])
        XCTAssertEqual(groups.map(\.kind), [.needsYou, .blocked, .active, .draft, .closed])
        XCTAssertEqual(groups.first { $0.kind == .active }?.missions.map(\.id), ["c", "b", "a"])
        XCTAssertEqual(Set(groups.last!.missions.map(\.id)), ["d", "h"])
        XCTAssertTrue(groupMissions([]).isEmpty)
    }

    func testOpenQuestionTotalsAreUnknownRatherThanZeroWhenACountIsMissing() throws {
        XCTAssertEqual(openQuestionTotal([try mission("a", "active", loops: 2), try mission("b", "review", loops: 3)]), 5)
        XCTAssertEqual(openQuestionTotal([try mission("a", "active", loops: 2), try mission("b", "done", loops: 9)]), 2)
        XCTAssertNil(openQuestionTotal([try mission("a", "active", loops: 2), try mission("b", "active", loops: nil)]))
        XCTAssertEqual(openQuestionTotal([]), 0)
    }

    func testHomeCountsOpenQuestionsAndMissionsWaitingToClose() throws {
        let summary = homeSummary(
            notes: [], queued: [], commands: [], review: [], unread: 0,
            missions: [try mission("a", "active", loops: 2), try mission("b", "review", loops: 0)]
        )
        XCTAssertEqual(summary.attention, [
            AttentionItem(kind: .openQuestions, count: 2), AttentionItem(kind: .missionsToClose, count: 1),
        ])
        XCTAssertEqual(attentionLabel(summary.attention[0]), "2 open questions")
        XCTAssertEqual(attentionLabel(summary.attention[1]), "1 mission ready to close")
    }

    func testOpenQuestionsAreOrderedProposalsOverdueThenByDueDate() throws {
        let now = try XCTUnwrap(parseInstant("2026-12-21T12:00:00Z"))
        func question(_ id: String, due: String? = nil, proposed: String? = nil) -> OpenQuestion {
            OpenQuestion(
                loop: OpenLoop(id: id, question: "Question \(id)", dueAt: due, proposedAnswer: proposed),
                missionId: "m", missionTitle: "Mission", spaceId: "s"
            )
        }
        let ordered = orderOpenQuestions([
            question("later", due: "2027-01-10T00:00:00Z"), question("none"),
            question("overdue", due: "2026-12-01T00:00:00Z"), question("proposed", proposed: "Porto"),
            question("soon", due: "2026-12-24T00:00:00Z"),
        ], now: now)
        XCTAssertEqual(ordered.map(\.loop.id), ["proposed", "overdue", "soon", "later", "none"])
        XCTAssertEqual(openQuestionState(ordered[1].loop, now: now), .overdue)
        XCTAssertEqual(openQuestionState(OpenLoop(id: "x", question: "?", proposedAnswer: "  "), now: now), .open)
    }

    func testAnswersAndDismissalsQueueAsCommandsNamingTheirLoop() {
        let answer = openLoopAnswerCommand(spaceId: "s", openLoopId: "l1", answer: "  Ines signs ")
        XCTAssertEqual(answer.commandType, "open_loop.answer")
        XCTAssertEqual(canonicalJSON(answer.payload), #"{"answer":"Ines signs","open_loop_id":"l1"}"#)
        XCTAssertEqual(answer.decidedOpenLoopId, "l1")
        let dismiss = openLoopDismissCommand(spaceId: "s", openLoopId: "l2")
        XCTAssertEqual(dismiss.commandType, "open_loop.dismiss_answer")
        XCTAssertEqual(dismiss.decidedOpenLoopId, "l2")
        XCTAssertNil(claimRetractCommand(spaceId: "s", claimId: "c", reason: "why").decidedOpenLoopId)
    }

    func testAQueuedCreationIsShownAndItsAcceptanceIsFollowedByTheStartOnce() {
        let create = missionCreateCommand(
            spaceId: "s", title: " Porto office ", objective: "Sign the lease", definitionOfDone: "  ", startAfterCreate: true
        )
        XCTAssertNil(create.payload["definition_of_done"])
        XCTAssertEqual(pendingMissions([create]).first?.willBe, "active")
        XCTAssertEqual(pendingMissions([create]).first?.title, "Porto office")
        let accepted = BatchedCommandResult(
            clientCommandId: create.id, status: "accepted", result: json(#"{"missionId":"m9","version":1}"#)
        )
        let follow = missionStartFollowUp(create, accepted)
        XCTAssertEqual(follow?.expectedVersion, 1)
        XCTAssertEqual(follow?.payload["to_state"]?.content, "active")
        XCTAssertEqual(follow?.id, missionStartFollowUp(create, accepted)?.id)
        XCTAssertEqual(pendingMissionMoves([follow!]), ["m9": "active"])
    }

    /// Java's `UUID.nameUUIDFromBytes("mission.start:abc".toByteArray())`.
    func testTheFollowUpIdIsTheOneAndroidWouldMake() {
        XCTAssertEqual(followUpCommandId("abc"), "8727ef60-be3f-3ca2-aaef-5774406566f8")
    }

    func testTheTimelineReadsAsSentencesNewestFirst() throws {
        let timeline = try decode(MissionTimeline.self, """
            {"items":[
              {"sequence":10,"event_type":"mission.created","aggregate_type":"mission","aggregate_id":"m",
               "actor_id":null,"occurred_at":"2026-12-01T00:00:00Z","payload":{"title":"Porto office"}},
              {"sequence":"12","event_type":"mission.transitioned","aggregate_type":"mission","aggregate_id":"m",
               "actor_id":"u","occurred_at":"2026-12-02T00:00:00Z","payload":{"from":"active","to":"blocked","reason":"Waiting on Mariana"}},
              {"sequence":11,"event_type":"open_loop.created","aggregate_type":"open_loop","aggregate_id":"l",
               "actor_id":"u","occurred_at":"2026-12-01T10:00:00Z","payload":{"loop_type":"risk","mission_id":"m"}},
              {"sequence":13,"event_type":"something.new","aggregate_type":"x","aggregate_id":"x",
               "actor_id":null,"occurred_at":"2026-12-03T00:00:00Z","payload":{}}
            ],"next_cursor":null}
            """)
        let newest = timelineNewestFirst(timeline.items)
        XCTAssertEqual(newest.map(\.sequence), [13, 12, 11, 10])
        let moved = describeTimeline(newest[1])
        XCTAssertEqual(moved.text, "Moved from Active to Blocked")
        XCTAssertEqual(moved.detail, "Waiting on Mariana")
        XCTAssertEqual(describeTimeline(newest[2]).text, "Risk raised")
        XCTAssertEqual(describeTimeline(newest[3]).detail, "Porto office")
        XCTAssertEqual(describeTimeline(newest[0]).text, "something new")
    }

    func testANewMissionNeedsANameAndAnObjective() throws {
        XCTAssertEqual(missionDraftProblem(title: " ", objective: "x"), "Give the mission a name.")
        XCTAssertEqual(missionDraftProblem(title: "Porto office", objective: ""), "Say what the mission is for.")
        XCTAssertNil(missionDraftProblem(title: "Porto office", objective: "Sign the lease"))
        let body = CreateMissionBody(clientCommandId: "id", spaceId: "s", title: "Porto office", objective: "Sign the lease")
        XCTAssertEqual(
            canonicalJSON(try JSONDecoder().decode(JSONValue.self, from: try JSONEncoder().encode(body))),
            #"{"client_command_id":"id","objective":"Sign the lease","space_id":"s","title":"Porto office"}"#
        )
    }

    func testClaimStandingFollowsTheServersFlagsContestedFirst() {
        var node = GraphNode(id: "c", kind: "claim", label: "x", spaceId: "s", detail: "fact", reviewState: "proposed")
        func standing() -> ClaimStanding { claimStatus(node, contradicted: [], doubtIds: []).standing }
        XCTAssertEqual(standing(), .proposed)
        node.reviewState = "accepted"
        node.needsReview = true
        XCTAssertEqual(standing(), .inDoubt)
        node.contested = true
        XCTAssertEqual(standing(), .contested)
        node = GraphNode(id: "c", kind: "claim", label: "x", spaceId: "s", detail: "fact")
        XCTAssertEqual(standing(), .held)
        XCTAssertEqual(ClaimStatus(state: .retracted, contested: true).standing, .withdrawn)
    }

    func testAutoTitlesDecodeAndDefaultToFalse() throws {
        let auto = try decode(AudioEvidence.self, """
            {"id":"e","space_id":"s","title":"About the Porto lease","title_is_auto":true,"ingest_state":"indexed","created_at":"2026-12-01T00:00:00Z"}
            """)
        XCTAssertTrue(auto.titleIsAuto)
        XCTAssertFalse(try decode(SearchHit.self, #"{"evidence_id":"e","space_id":"s","title":"Mine"}"#).titleIsAuto)
    }
}
