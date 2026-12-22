import XCTest
@testable import RobbieKit

private let own = Space(id: "ines-private", name: "Ines", kind: "personal", role: "owner")
private let porto = Space(id: "porto", name: "Porto", role: "editor")
private let meridian = Space(id: "meridian", name: "Meridian", role: "reader")
private let halcyon = Space(id: "halcyon", name: "Halcyon", role: "owner")

final class MovingTests: XCTestCase {

    func testAMissionMayGoToAnyOtherOrganizationThatCanBeWritten() {
        XCTAssertEqual(moveTargets([porto, meridian, halcyon, own], from: "porto").map(\.id), ["ines-private", "halcyon"])
    }

    func testTheWordsSayWhoWillSeeItWhoWillNotAndWhatStaysBehind() {
        XCTAssertEqual(
            moveWords(from: porto, to: halcyon, MissionMovePreview(canMove: true, notesUnlinked: 2, claimsUnlinked: 1)),
            [
                "Everybody in Halcyon will see it, with its questions and decisions.",
                "People in Porto will no longer see it.",
                "2 notes stay in Porto and leave the mission.",
                "1 claim stays in Porto and leaves the mission.",
                "Links to those notes are not restored if you move it back.",
            ]
        )
        XCTAssertEqual(
            moveWords(from: nil, to: own, MissionMovePreview(canMove: true)),
            ["Only you will see it, with its questions and decisions."]
        )
        XCTAssertEqual(moveWords(from: own, to: halcyon, MissionMovePreview(canMove: true)).count, 1)
    }

    func testAnythingOfThisMissionStillToBeSentHoldsTheMove() {
        let mine = [
            missionTransitionCommand(spaceId: "porto", missionId: "m1", toState: "blocked", reason: "rain", expectedVersion: 1),
            textCaptureCommand(spaceId: "porto", text: "Lucia", title: nil, missionId: "m1"),
            PendingCommand(spaceId: "porto", commandType: "open_loop.answer", payload: .object(["open_loop_id": .string("loop-1")])),
        ].map { $0.owned(by: "ines") }
        var sent = textCaptureCommand(spaceId: "porto", text: "sent", title: nil, missionId: "m1").owned(by: "ines")
        sent.state = .sent
        let others = [
            missionTransitionCommand(spaceId: "porto", missionId: "m2", toState: "blocked", reason: "rain", expectedVersion: 1)
                .owned(by: "ines"),
            PendingCommand(spaceId: "porto", commandType: "open_loop.answer", payload: .object(["open_loop_id": .string("loop-9")]))
                .owned(by: "ines"),
            sent,
            textCaptureCommand(spaceId: "porto", text: "another's", title: nil, missionId: "m1").owned(by: "lucia"),
        ]
        func recording(_ id: String, _ state: OutboxNote.State) -> OutboxNote {
            OutboxNote(
                id: id, fileName: "\(id).m4a", mediaType: "audio/mp4", byteSize: 1, contentHash: "h", durationMs: 1,
                spaceId: "porto", recordedAtEpochMs: 1, state: state, accountId: "ines", missionId: "m1"
            )
        }
        let recordings = [recording("r1", .pending), recording("r2", .sent)]
        XCTAssertEqual(
            heldForMission("m1", openLoopIds: ["loop-1"], commands: mine + others, recordings: recordings, accountId: "ines"), 4
        )
        XCTAssertEqual(heldForMission("m3", openLoopIds: [], commands: mine, recordings: recordings, accountId: "ines"), 0)
        XCTAssertTrue(heldWords(1).hasPrefix("1 change for this mission is"))
    }

    func testOnceMovedNothingThatStayedBehindIsStillShown() {
        let before = MissionSnapshot(
            mission: Mission(id: "m1", spaceId: "porto", title: "Water"), version: 3,
            verifiedClaims: [MissionClaim(id: "c1", statement: "Lucia fills it")], linkedNotes: []
        )
        let after = before.after(MissionMoved(spaceId: "halcyon", version: 4))
        XCTAssertEqual(after.mission.spaceId, "halcyon")
        XCTAssertEqual(after.version, 4)
        XCTAssertTrue(after.verifiedClaims.isEmpty)
        XCTAssertEqual(after.linkedNotes, [])
        var older = before
        older.linkedNotes = nil
        XCTAssertNil(older.after(MissionMoved(spaceId: "halcyon")).linkedNotes)
    }

    func testWhyAMissionWasNotMoved() {
        XCTAssertEqual(moveProblem(failure(409)), "The mission changed in the meantime. Try again.")
        XCTAssertEqual(moveProblem(failure(503)), "The mission was not moved: the server could not be reached.")
    }
}
