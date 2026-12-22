import XCTest
@testable import RobbieKit

private let reason = SuggestionReason(kind: "name", terms: ["Halcion"])
private let at = "2026-09-01T10:00:00Z"

private func decide(_ decision: NoteDecision, _ note: String, _ when: Int64, mission: String = "m1") -> PendingCommand {
    var command = missionNoteCommand(decision, spaceId: "porto", missionId: mission, evidenceId: note)
    command.issuedAtMs = when
    command.queueOrder = when
    return command
}

private func waiting(_ id: String) -> WaitingNote {
    WaitingNote(evidenceId: id, spaceId: "porto", createdAt: at, missions: [
        SuggestedMission(missionId: "m1", title: "Lease", reason: reason),
        SuggestedMission(missionId: "m2", title: "Move", reason: reason),
    ])
}

private final class Suggestions: MissionSuggestionsApi, @unchecked Sendable {
    var status = 200
    var asked: [(Int, String?)] = []
    var answer: ([String], String?) -> MissionSuggestionList

    init(_ answer: @escaping ([String], String?) -> MissionSuggestionList) { self.answer = answer }

    func missionSuggestions(spaceIds: [String], cursor: String?) async throws -> MissionSuggestionList {
        if status != 200 { throw failure(status) }
        asked.append((spaceIds.count, cursor))
        return answer(spaceIds, cursor)
    }
}

final class MissionNotesTests: XCTestCase {

    private func snapshot(_ linked: [LinkedNote]?, _ suggested: [SuggestedNote] = []) -> MissionSnapshot {
        MissionSnapshot(mission: Mission(id: "m1", spaceId: "porto", title: "Lease"), linkedNotes: linked, suggestedNotes: suggested)
    }

    func testDecisionsStateAnOutcomeSoNoneNamesAVersion() {
        let commands = NoteDecision.allCases.map { missionNoteCommand($0, spaceId: "porto", missionId: "m1", evidenceId: "n1") }
            + [missionEntitiesCommand(spaceId: "porto", missionId: "m1", entityIds: ["e1"])]
        XCTAssertEqual(
            commands.map(\.commandType),
            ["mission.link_note", "mission.unlink_note", "mission.dismiss_note", "mission.set_entities"]
        )
        XCTAssertTrue(commands.allSatisfy { $0.expectedVersion == nil && $0.spaceId == "porto" })
        XCTAssertEqual(canonicalJSON(commands[0].payload), #"{"evidence_id":"n1","mission_id":"m1"}"#)
    }

    func testQueuedDecisionsShowAtOnceTheLatestWinningAndRefusedOnesDoNot() {
        let view = snapshot(
            ["a", "b"].map { LinkedNote(evidenceId: $0, createdAt: at) },
            ["c", "d"].map { SuggestedNote(evidenceId: $0, createdAt: at, reason: reason) }
        )
        var refused = decide(.dismissNote, "d", 3)
        refused.state = .refused
        let commands = [
            decide(.unlinkNote, "a", 1), decide(.linkNote, "c", 2), refused,
            decide(.unlinkNote, "b", 4), decide(.linkNote, "b", 5), decide(.linkNote, "z", 6, mission: "other"),
        ]
        let shown = missionNotes(view, decisions: pendingNoteDecisions(commands))
        XCTAssertEqual(shown?.linked.map(\.evidenceId), ["c", "b"])
        XCTAssertEqual(shown?.linked.map(\.waiting), [true, false])
        XCTAssertEqual(shown?.suggested.map(\.evidenceId), ["d"])
        XCTAssertNil(missionNotes(snapshot(nil), decisions: pendingNoteDecisions(commands)))
    }

    func testANoteIsOfferedOnlyOpenMissionsOfItsSpaceThatItIsNotIn() {
        let missions = [("m1", "Lease", "active", "porto"), ("m2", "Move", "active", "porto"),
                        ("m3", "Closed", "done", "porto"), ("m4", "Private", "active", "ines-private")]
            .map { MissionListItem(id: $0.0, title: $0.1, state: $0.2, spaceId: $0.3) }
        let answer = NoteMissions(
            evidenceId: "n1", confirmed: [NoteMission(missionId: "m1", title: "Lease")],
            suggested: [SuggestedMission(missionId: "m2", title: "Move", reason: reason)]
        )
        func choices(_ decisions: [NoteLink: NoteDecision]) -> NoteMissionChoices {
            noteMissionChoices(evidenceId: "n1", spaceId: "porto", answer: answer, missions: missions, decisions: decisions)
        }
        let before = choices([:])
        XCTAssertEqual(before.addable.map(\.id), ["m2"])
        XCTAssertEqual(before.suggested.map(\.missionId), ["m2"])
        let after = choices(pendingNoteDecisions([decide(.linkNote, "n1", 1, mission: "m2")]))
        XCTAssertEqual(after.linked.map(\.missionId), ["m2", "m1"])
        XCTAssertEqual(after.linked.map(\.waiting), [true, false])
        XCTAssertTrue(after.suggested.isEmpty && after.addable.isEmpty)
    }

    func testTheWaitingCountReadsPastEmptyPagesAndAnOlderServerHasNone() async throws {
        let server = Suggestions { _, cursor in
            switch cursor {
            case nil: return MissionSuggestionList(nextCursor: "1")
            case "1": return MissionSuggestionList(items: [waiting("a")], nextCursor: "2")
            default: return MissionSuggestionList(items: [waiting("b")])
            }
        }
        let found = try await server.waitingNotes(spaceIds: ["porto"])
        XCTAssertEqual(found?.map(\.evidenceId), ["a", "b"])
        let none = try await server.waitingNotes(spaceIds: [])
        XCTAssertEqual(none, [])
        server.status = 404
        let old = try await server.waitingNotes(spaceIds: ["porto"])
        XCTAssertNil(old)
        server.status = 500
        do {
            _ = try await server.waitingNotes(spaceIds: ["porto"])
            XCTFail("should have thrown")
        } catch {}
        let left = stillWaiting(
            [waiting("a"), waiting("b")],
            decided: pendingNoteDecisions([decide(.linkNote, "a", 1), decide(.dismissNote, "b", 2)])
        )
        XCTAssertEqual(left.map(\.evidenceId), ["b"])
        XCTAssertEqual(left.first?.missions.map(\.missionId), ["m2"])
    }

    func testSuggestionsAreAskedTenSpacesAtATimeEachWithItsOwnCursor() async throws {
        let server = Suggestions { spaces, cursor in
            cursor == nil
                ? MissionSuggestionList(nextCursor: "after-\(spaces[0])")
                : MissionSuggestionList(items: [waiting("note-\(spaces[0])")])
        }
        let found = try await server.waitingNotes(spaceIds: (1...23).map { "s\($0)" })
        XCTAssertEqual(server.asked.map { "\($0.0) \($0.1 ?? "-")" }, [
            "10 -", "10 after-s1", "10 -", "10 after-s11", "3 -", "3 after-s21",
        ])
        XCTAssertEqual(Set(found?.map(\.evidenceId) ?? []), ["note-s1", "note-s11", "note-s21"])
    }

    func testALateDismissSaysTheNoteWasAlreadyLinked() {
        let conflict = ProblemDetails(title: "Conflict", status: 409)
        XCTAssertTrue(refusalReason("mission.dismiss_note", conflict).contains("already linked"))
        XCTAssertTrue(refusalReason("mission.link_note", conflict).contains("more recently"))
        XCTAssertTrue(refusalReason("mission.transition", conflict).contains("mission changed"))
    }

    func testAnOlderMissionAnswerDecodesWithNotesAbsentANewerOneWithThem() throws {
        let mission = #""mission":{"id":"m","space_id":"porto","title":"Lease"}"#
        XCTAssertNil(try decode(MissionSnapshot.self, "{\(mission)}").linkedNotes)
        let newer = try decode(MissionSnapshot.self, """
            {\(mission),"linked_notes":[],"suggested_notes":[{"evidence_id":"n","title":null,
             "kind":"audio","created_at":"\(at)",
             "reason":{"kind":"entity","terms":["Halcyon"],"entity":{"id":"e","name":"Halcyon"},"claim":null}}]}
            """)
        XCTAssertEqual(newer.linkedNotes, [])
        XCTAssertEqual(reasonText(newer.suggestedNotes[0].reason), "Mentions Halcyon, which the mission is about.")
    }

    func testACaptureMadeForAMissionCarriesItToTheOutboxTheQueueAndTheList() async throws {
        let directory = temporaryDirectory(self)
        let store = OutboxStore(directory: directory)
        let audio = directory.appendingPathComponent("one.m4a")
        try Data([1]).write(to: audio)
        let recordings = FinishedRecordings(store: store, spacesOf: { _ in nil })
        try recordings.begin(audio, to: CaptureTarget(accountId: "ines", spaceId: "porto", missionId: "m1"), mediaType: "audio/mp4", startedAtEpochMs: 0)
        try recordings.finish(audio, durationMs: 5)
        try await recordings.file(audio)
        let rows = await store.all()
        XCTAssertEqual(rows.first?.missionId, "m1")
        let typed = textCaptureCommand(spaceId: "porto", text: "words", title: nil, missionId: "m1")
        XCTAssertEqual(localNotes(rows, [typed]).map(\.item.missionId), ["m1", "m1"])
        XCTAssertNil(textCaptureCommand(spaceId: "porto", text: "words", title: nil).payload["mission_id"])
    }

    @MainActor
    func testARefreshThatFailedDoesNotHoldBackAnEarlierOneThatSucceeds() async {
        let latest = LatestOnly()
        let older = latest.begin(), newer = latest.begin()
        var shown = ""
        var done = await latest.unlessSuperseded(newer) { shown = "cache" }
        XCTAssertTrue(done)
        done = await latest.publish(older) { shown = "older" }
        XCTAssertTrue(done)
        done = await latest.publish(newer) { shown = "newer" }
        XCTAssertTrue(done)
        done = await latest.unlessSuperseded(older) { shown = "cache" }
        XCTAssertFalse(done)
        XCTAssertEqual(shown, "newer")
    }

    func testACursorIsGoodOnlyForTheQueryItCameFrom() async throws {
        final class TwoPages: NotesApi, @unchecked Sendable {
            var asked = 0
            func notes(_ query: NotesQuery, cursor: String?, limit: Int) async throws -> NoteList {
                asked += 1
                if cursor == nil { return NoteList(nextCursor: "next", total: 1) }
                return NoteList(items: [NoteListItem(id: "a", spaceId: "porto", kind: "text", capturedAt: at)], total: 1)
            }
            func listVoiceNotes(spaceIds: [String]) async throws -> AudioEvidenceList { AudioEvidenceList() }
        }
        let server = TwoPages()
        let page = try await server.firstPage(NotesQuery(spaceIds: ["porto", "ines-private"]))
        var next = try await server.nextPage(NotesQuery(spaceIds: ["porto", "ines-private"], text: "lease"), page)
        XCTAssertEqual(next, page)
        next = try await server.nextPage(NotesQuery(spaceIds: ["porto"]), page)
        XCTAssertEqual(next, page)
        XCTAssertEqual(server.asked, 1)
        next = try await server.nextPage(NotesQuery(spaceIds: ["ines-private", "porto"]), page)
        XCTAssertEqual(next.items.count, 1)

        // A page nobody shows confirms nothing; one that is shown, only after it is on screen.
        let commands = CommandStore(directory: temporaryDirectory(self))
        var sent = textCaptureCommand(spaceId: "porto", text: "words", title: nil)
        sent.state = .sent
        sent.evidenceId = "a"
        try await commands.insert(sent)
        let outbox = OutboxStore(directory: temporaryDirectory(self))
        let query = NotesQuery(spaceIds: ["porto", "ines-private"])
        await server.moreNotes(query, page, outbox: outbox, commands: commands) { _ in false }
        var listed = await commands.all().first?.listed
        XCTAssertEqual(listed, false)
        await server.moreNotes(query, page, outbox: outbox, commands: commands) { _ in
            let before = await commands.all().first?.listed
            XCTAssertEqual(before, false)
            return true
        }
        listed = await commands.all().first?.listed
        XCTAssertEqual(listed, true)
    }

    func testEachDecisionQueuedOnAPairNamesTheOneBeforeIt() async throws {
        let store = CommandStore(directory: temporaryDirectory(self))
        let pair = NoteLink(missionId: "m1", evidenceId: "n1")
        @discardableResult
        func queue(_ decision: NoteDecision, _ seen: Int?, account: String = "ines") async throws -> Int? {
            try await queueNoteDecision(store, decision, spaceId: "porto", link: pair, seen: seen, accountId: account)
                .payload["expected_decision_version"]?.content.flatMap { Int($0) }
        }
        var expected = try await queue(.linkNote, 3)
        XCTAssertEqual(expected, 3)
        expected = try await queue(.unlinkNote, 3)
        XCTAssertEqual(expected, 4, "behind an unsent one")
        expected = try await queue(.linkNote, nil)
        XCTAssertEqual(expected, 5, "the undo, with nothing on screen")
        expected = try await queue(.linkNote, 3, account: "lucia")
        XCTAssertEqual(expected, 3, "another account's queue does not count")
        var rows = await store.all()
        await store.setDecisionVersion(id: rows[2].id, version: 6)
        await store.markSent(id: rows[2].id)
        expected = try await queue(.unlinkNote, 3)
        XCTAssertEqual(expected, 6, "what the server answered, over a stale screen")
        rows = await store.all()
        await store.setDecisionVersion(id: rows[4].id, version: 7)
        await store.markSent(id: rows[4].id)
        expected = try await queue(.linkNote, 9)
        XCTAssertEqual(expected, 9, "a screen newer than the answer")
    }

    func testNoVersionIsMadeUpWhenTheServerGaveNone() async throws {
        let store = CommandStore(directory: temporaryDirectory(self))
        let pair = NoteLink(missionId: "m1", evidenceId: "n1")
        for _ in 0..<2 {
            let command = try await queueNoteDecision(store, .linkNote, spaceId: "porto", link: pair, seen: nil, accountId: "ines")
            XCTAssertNil(command.payload["expected_decision_version"])
        }
    }

    func testTwoDecisionsInOneMillisecondKeepTheOrderTheyWereTakenIn() async throws {
        let store = CommandStore(directory: temporaryDirectory(self))
        for decision in [NoteDecision.linkNote, .unlinkNote] {
            var command = missionNoteCommand(decision, spaceId: "porto", missionId: "m1", evidenceId: "n1")
            command.issuedAtMs = 7
            try await store.insert(command)
        }
        let rows = await store.all()
        XCTAssertLessThan(rows[0].queueOrder, rows[1].queueOrder)
        XCTAssertEqual(pendingNoteDecisions(rows.reversed())[NoteLink(missionId: "m1", evidenceId: "n1")], .unlinkNote)
    }

    func testTheServersDecisionVersionIsReadAndKept() throws {
        let read = try decode(NoteMissions.self, """
            {"evidence_id":"n","confirmed":[{"mission_id":"m","title":"Lease","decision_version":2}],"suggested":[],
             "dismissed":[{"mission_id":"d","title":"Move","state":"active","decision_version":4}]}
            """)
        let choices = noteMissionChoices(evidenceId: "n", spaceId: "porto", answer: read, missions: [], decisions: [:])
        XCTAssertEqual(choices.linked.first?.decisionVersion, 2)
        XCTAssertEqual(choices.addableVersions, ["d": 4])
    }

    func testOnlyTheLastQuestionsAnswerIsTakenAndOnlyForItsOwnSpace() {
        var requests = LatestRequest<String>()
        let porto = requests.begin("porto")
        let meridian = requests.begin("meridian")
        XCTAssertFalse(requests.isCurrent(porto, "porto"))
        XCTAssertFalse(requests.isCurrent(meridian, "porto"))
        XCTAssertTrue(requests.isCurrent(meridian, "meridian"))
        let choices = EntityChoices(spaceId: "porto", items: [EntitySummary(id: "e", spaceId: "porto", name: "Halcyon")])
        XCTAssertNil(choices.of("meridian"))
        XCTAssertEqual(choices.of("porto")?.count, 1)
    }

    func testTheQueueIsReadIntoWhatTheScreensShow() {
        let view = queuedView([
            decide(.linkNote, "n1", 1), missionEntitiesCommand(spaceId: "porto", missionId: "m1", entityIds: ["e1"]),
            openLoopAnswerCommand(spaceId: "porto", openLoopId: "q1", answer: "yes"),
        ])
        XCTAssertEqual(view.noteDecisions[NoteLink(missionId: "m1", evidenceId: "n1")], .linkNote)
        XCTAssertEqual(view.entities["m1"], ["e1"])
        XCTAssertEqual(view.answeredLoops, ["q1"])
    }
}
