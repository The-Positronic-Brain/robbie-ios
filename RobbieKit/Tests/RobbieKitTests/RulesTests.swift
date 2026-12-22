import XCTest
@testable import RobbieKit

final class TextMatchTests: XCTestCase {

    func testIgnoresAccentsAndCaseInBothDirections() {
        XCTAssertTrue(containsFolded("La reunión se canceló", "reunion"))
        XCTAssertTrue(containsFolded("La reunion se cancelo", "REUNIÓN"))
        XCTAssertTrue(containsFolded("anything", "   "))
        XCTAssertFalse(containsFolded("The delivery is in March", "april"))
    }
}

final class HomeSummaryTests: XCTestCase {

    private func note(_ state: String) -> AudioEvidence {
        AudioEvidence(id: state, spaceId: "s", title: "Porto visit", ingestState: state, createdAt: "2026-12-01T10:00:00Z")
    }

    private func claim(_ id: String, inDoubt: Bool = false) -> ReviewClaim {
        ReviewClaim(
            id: id, spaceId: "s", statement: "Ines owns the Halcyon rollout",
            needsReviewSince: inDoubt ? "2026-12-01T10:00:00Z" : nil
        )
    }

    private func queued(_ state: OutboxNote.State) -> OutboxNote {
        OutboxNote(
            id: "\(state)", fileName: "x.m4a", mediaType: "audio/mp4", byteSize: 1, contentHash: "h",
            durationMs: 1000, spaceId: "s", recordedAtEpochMs: 0, state: state
        )
    }

    private func command(_ state: PendingCommand.State) -> PendingCommand {
        var command = claimAcceptCommand(spaceId: "s", claimId: "c", onMyWord: false)
        command.state = state
        return command
    }

    private func summary(
        notes: [AudioEvidence] = [], queued: [OutboxNote] = [], commands: [PendingCommand] = [],
        review: [ReviewClaim]?, missions: [MissionListItem] = []
    ) -> HomeSummary {
        homeSummary(notes: notes, queued: queued, commands: commands, review: review, unread: 0, missions: missions)
    }

    func testAnUnreadReviewQueueIsUnknownNotClear() {
        let summary = summary(review: nil)
        XCTAssertNil(summary.proposals)
        XCTAssertFalse(summary.allClear)
        XCTAssertEqual(homeHeadline(summary), "Your notes, and what came of them.")
    }

    func testAnEmptyReviewQueueWithNothingWaitingIsAllClear() {
        let summary = summary(notes: [note("indexed")], review: [])
        XCTAssertTrue(summary.allClear)
        XCTAssertEqual(homeHeadline(summary), "All caught up.")
    }

    func testAttentionIsOrderedByUrgencyAndSkipsZeros() {
        let summary = summary(
            notes: ["failed", "parsed", "stored", "indexed"].map(note),
            queued: [queued(.pending), queued(.sent)],
            commands: [command(.refused), command(.pending)],
            review: [claim("p1"), claim("p2"), claim("d1", inDoubt: true)],
            missions: [
                MissionListItem(id: "m1", title: "Meridian launch", state: "active"),
                MissionListItem(id: "m2", title: "Porto office", state: "blocked"),
            ]
        )
        XCTAssertEqual(summary.attention, [
            AttentionItem(kind: .inDoubt, count: 1), AttentionItem(kind: .refused, count: 1),
            AttentionItem(kind: .proposals, count: 2), AttentionItem(kind: .failedNotes, count: 1),
            AttentionItem(kind: .waitingToSend, count: 2),
        ])
        XCTAssertEqual(summary.transcribing, 2)
        XCTAssertEqual(summary.activeMissions, 2)
        XCTAssertEqual(summary.attentionTotal, 7)
        XCTAssertEqual(homeHeadline(summary), "7 things need you.")
    }

    func testLabelsAgreeInNumber() {
        XCTAssertEqual(attentionLabel(AttentionItem(kind: .proposals, count: 1)), "1 proposal to review")
        XCTAssertEqual(attentionLabel(AttentionItem(kind: .unread, count: 3)), "3 unread messages")
        XCTAssertEqual(attentionLabel(AttentionItem(kind: .inDoubt, count: 2)), "2 claims in doubt")
        XCTAssertEqual(
            homeHeadline(summary(review: [claim("a", inDoubt: true), claim("b", inDoubt: true)])), "2 things need you."
        )
    }

    func testNoteStagesMapEveryServerState() {
        XCTAssertEqual(noteStage("received"), .waiting)
        XCTAssertEqual(noteStage("parsed"), .transcribing)
        XCTAssertEqual(noteStage("available"), .ready)
        XCTAssertEqual(noteStage("failed"), .failed)
        XCTAssertEqual(noteStage("something-new"), .waiting)
    }
}

final class OrganizationsTests: XCTestCase {

    private let personal = Space(id: "p", name: "Ines", kind: "personal", role: "owner", createdAt: "2026-03-01T00:00:00Z")
    private let meridian = Space(id: "m", name: "Meridian", role: "editor", createdAt: "2026-01-01T00:00:00Z")
    private let halcyon = Space(id: "h", name: "Halcyon", role: "reader", createdAt: "2026-01-01T00:00:00.500Z")
    private let porto = Space(id: "a", name: "Porto", role: "editor", createdAt: "2026-02-01T00:00:00Z")
    private var spaces: [Space] { [porto, halcyon, personal, meridian] }

    func testOnesOwnSpaceIsCalledPersonal() {
        XCTAssertEqual(personal.label, "Personal")
        XCTAssertEqual(meridian.label, "Meridian")
    }

    func testColoursFollowTheAgeOfTheOrganizationAndPersonalHasNone() {
        XCTAssertEqual(spaces.inDisplayOrder().map(\.id), ["p", "m", "h", "a"])
        XCTAssertEqual(spaces.colourIndex("m", palette: 2), 0)
        XCTAssertEqual(spaces.colourIndex("h", palette: 2), 1)
        XCTAssertEqual(spaces.colourIndex("a", palette: 2), 0)
        XCTAssertNil(spaces.colourIndex("p", palette: 2))
        XCTAssertNil(spaces.colourIndex("gone", palette: 2))
        XCTAssertEqual(spaceColour(spaces, "p"), personalColour)
        XCTAssertEqual(spaceColour(spaces, "m"), organizationPalette[0])
    }

    func testTheGraphOpensOnPersonalThenOnWhatWasLookedAtLast() {
        XCTAssertEqual(graphChoice(spaces, stored: nil), "p")
        XCTAssertEqual(graphChoice(spaces, stored: "h"), "h")
        XCTAssertNil(graphChoice(spaces, stored: graphAll))
        XCTAssertEqual(graphChoice(spaces, stored: "gone"), "p")
        XCTAssertEqual(graphChoice([personal], stored: graphAll), "p")
        XCTAssertNil(graphChoice([], stored: nil))
    }

    func testTheGraphChoiceIsRememberedApartFromTheListFilter() {
        let stored = Box<Data?>(nil)
        func open() -> AccountStore { AccountStore(read: { stored.value }, write: { stored.value = $0 }) }
        let first = open()
        first.signIn("ines", spaces)
        first.chooseGraphSpace("m")
        first.chooseViewFilter("h")
        XCTAssertEqual(open().book.data.graphSpace, "m")
        open().chooseGraphSpace(nil)
        XCTAssertEqual(open().book.data.graphSpace, graphAll)
        open().chooseGraphSpace("h")
        open().signIn("ines", [personal, meridian])
        XCTAssertNil(open().book.data.graphSpace)
    }
}
