import XCTest
@testable import RobbieKit

final class ClaimsTests: XCTestCase {

    private func claim(_ extra: String = "") throws -> ReviewClaim {
        try decode(ReviewClaim.self, """
            {"id":"c1","space_id":"s1","statement":"Ines moves to Porto","review_state":"proposed",
             "created_at":"2026-01-01T00:00:00Z","support_count":"1"\(extra)}
            """)
    }

    private func corrected() throws -> ReviewClaim {
        try claim("""
            ,"version":3,"source_corrected":true,"source_corrected_at":"2026-01-02T00:00:00Z",
             "version_required":true,"replaces":[{"claim_id":"c0","statement":"Ines moves"}],
             "correction_of":{"claim_id":"c9","statement":"Ines stays"}
            """)
    }

    func testTheNewFieldsAreReadAndAnOlderServerSendsNone() throws {
        let new = try corrected()
        XCTAssertEqual(new.version, 3)
        XCTAssertTrue(new.sourceCorrected)
        XCTAssertTrue(new.versionRequired)
        XCTAssertEqual(new.replaces.map(\.claimId), ["c0"])
        XCTAssertEqual(new.correctionOf?.claimId, "c9")
        let old = try claim()
        XCTAssertNil(old.version)
        XCTAssertFalse(old.sourceCorrected)
        XCTAssertNil(old.correctionOf)
        XCTAssertTrue(old.replaces.isEmpty)
    }

    func testAnAcceptNamesTheVersionThePersonSaw() throws {
        XCTAssertEqual(try corrected().acceptCommand().expectedVersion, 3)
        XCTAssertEqual(try claim(#","version":0"#).acceptCommand().expectedVersion, 0)
        XCTAssertNil(try claim().acceptCommand().expectedVersion)
    }

    func testTheOldClaimIsReplacedOnlyWhenThePersonSaysSo() throws {
        XCTAssertNil(try corrected().acceptCommand().payload["replaces_claim_id"])
        XCTAssertNil(try corrected().acceptCommand().replacedClaimId)
        let replacing = try corrected().acceptCommand(replaceOld: true)
        XCTAssertEqual(replacing.replacedClaimId, "c9")
        XCTAssertEqual(replacing.decidedClaimId, "c1")
        XCTAssertNil(try claim().acceptCommand(replaceOld: true).replacedClaimId)
    }

    func testAConflictIsExplainedWithOrWithoutAVersion() {
        let conflict = ProblemDetails(type: "https://x/problems/version-conflict", status: 409)
        XCTAssertTrue(refusalReason("claim.accept", conflict).hasPrefix("The note was corrected"))
        XCTAssertTrue(refusalReason("claim.accept", conflict, versionSent: true).hasPrefix("This claim changed"))
        let other = ProblemDetails(type: "https://x/problems/idempotency-key-reused", status: 409, detail: "d")
        XCTAssertEqual(refusalReason("claim.accept", other), "d")
    }

    func testACorrectedSourceIsPutInWords() {
        XCTAssertNil(sourceCorrectedNotice(false, accepted: false))
        XCTAssertEqual(sourceCorrectedNotice(true, accepted: false)?.hasSuffix("proposed."), true)
        XCTAssertEqual(sourceCorrectedNotice(true, accepted: true)?.hasSuffix("accepted."), true)
    }

    func testNotesAreAskedForWhileThereAreMore() async {
        var answers = [RereadCorrectedResult(notes: 100, more: true), RereadCorrectedResult(notes: 2, doubted: 1)]
        let run = await rereadWhileMore { answers.removeFirst() }
        XCTAssertEqual(run.notes, 102)
        XCTAssertFalse(run.more)
        XCTAssertEqual(run.summary(), "102 notes queued to be read again. 1 accepted claim needs a second look.")
    }

    func testAServerThatAlwaysSaysMoreIsNotAskedForEver() async {
        var calls = 0
        let run = await rereadWhileMore(maxCalls: 5) {
            calls += 1
            return RereadCorrectedResult(more: true)
        }
        XCTAssertEqual(calls, 5)
        XCTAssertTrue(run.summary().hasSuffix("There are more; run it again."))
    }

    func testWhatWasQueuedBeforeAFailureIsStillCounted() async {
        var calls = 0
        let run = await rereadWhileMore {
            calls += 1
            if calls == 2 { throw failure(0, "offline", "offline") }
            return RereadCorrectedResult(notes: 4, more: true)
        }
        XCTAssertEqual(run.notes, 4)
        XCTAssertTrue(run.summary().hasPrefix("4 notes queued"))
        XCTAssertTrue(run.summary().contains("stopped before finishing: offline"))
    }

    func testALateAnswerNeverReachesAnotherScreen() {
        var requests = RequestGuard()
        let first = requests.next()
        XCTAssertTrue(requests.isCurrent(first))
        let second = requests.next()
        XCTAssertFalse(requests.isCurrent(first))
        XCTAssertTrue(requests.isCurrent(second))
        _ = requests.next()
        XCTAssertFalse(requests.isCurrent(second))
    }

    func testAReplacedProposalIsExplainedAndNamedByItsWords() throws {
        let superseded = ProblemDetails(status: 400, detail: "A 'superseded' claim cannot be accepted. Propose a new claim instead")
        let reason = refusalReason("claim.accept", superseded, versionSent: true)
        XCTAssertEqual(reason, proposalReplaced)
        var refused = try claim().acceptCommand()
        refused.state = .refused
        refused.refusedReason = reason
        XCTAssertEqual(refusedAccept(refused, review: []), RefusedAccept(title: "Ines moves to Porto", reason: proposalReplaced))
        let newer = try decode(ReviewClaim.self, """
            {"id":"c2","space_id":"s1","statement":"Ines stays","review_state":"proposed",
             "created_at":"2026-01-01T00:00:00Z","replaces":[{"claim_id":"c1","statement":"Ines moves to Porto"}]}
            """)
        XCTAssertEqual(refusedAccept(refused, review: [newer]).reason, newerProposalWaiting)
        refused.subject = nil
        XCTAssertEqual(refusedAccept(refused, review: [newer]).title, "Ines moves to Porto")
        XCTAssertEqual(refusedAccept(refused, review: nil).title, "A claim you accepted")
    }

    func testARefusalCountsAsAnAnswerAWaitingCommandDoesNot() throws {
        var command = try claim().acceptCommand()
        XCTAssertTrue(claimAnswers([command]).isEmpty)
        command.state = .refused
        XCTAssertEqual(claimAnswers([command]), [command.id])
    }

    func testANoteBeingProcessedIsAskedAboutWithGrowingWaitsAndThenLeft() async {
        var waited: [Int64] = []
        var asked = 0
        await askAgain(pause: { waited.append($0) }) { asked += 1; return .notYet }
        XCTAssertEqual(waited, processingWaitsMs)
        XCTAssertEqual(asked, 4)
        waited = []
        await askAgain(pause: { waited.append($0) }) { .done }
        XCTAssertEqual(waited, [5_000])
    }

    func testABusyServerHasNotAnsweredARefusalHas() {
        for status in [0, 408, 429, 500, 503] { XCTAssertEqual(askedWithout(failure(status)), .unreached, "\(status)") }
        for status in [400, 403, 404] { XCTAssertEqual(askedWithout(failure(status)), .notYet, "\(status)") }
        XCTAssertEqual(askedWithout(URLError(.networkConnectionLost)), .unreached)
    }

    func testQuestionsThatNeverReachedTheServerUseUpNoWaitsAndAreBounded() async {
        var waited: [Int64] = []
        var answers = [Asked](repeating: .unreached, count: 6) + [.notYet, .done]
        await askAgain(pause: { waited.append($0) }) { answers.removeFirst() }
        XCTAssertTrue(answers.isEmpty)
        XCTAssertEqual(waited, [5_000] + [Int64](repeating: 40_000, count: 6) + [10_000])
        var asked = 0
        await askAgain(pause: { _ in }) { asked += 1; return .unreached }
        XCTAssertEqual(asked, unreachedTries)
    }
}
