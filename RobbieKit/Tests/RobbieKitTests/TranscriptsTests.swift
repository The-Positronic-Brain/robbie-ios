import XCTest
@testable import RobbieKit

/// The cases the server's `voice-notes.test.ts` asserts, mirrored for the cached copy.
final class CachedCorrectionTests: XCTestCase {

    private func line(_ id: String, _ content: String, speaker: String? = nil) -> TranscriptSegment {
        TranscriptSegment(id: id, ordinal: 0, content: content, speaker: speaker)
    }

    func testChangesTheWordsAndKeepsWhatTheModelProduced() {
        let after = applyCorrection(
            [line("seg-1", "rob easy will need the column")],
            [TranscriptPatch(id: "seg-1", content: "Robbie will need the column")]
        )
        XCTAssertEqual(after[0].content, "Robbie will need the column")
        XCTAssertEqual(after[0].originalContent, "rob easy will need the column")
        XCTAssertTrue(after[0].corrected)
    }

    func testLeavesTheLinesItWasNotGivenAlone() {
        let before = [line("seg-1", "one"), line("seg-2", "two")]
        let after = applyCorrection(before, [TranscriptPatch(id: "seg-2", content: "TWO")])
        XCTAssertEqual(after[0], before[0])
        XCTAssertEqual(after[1].content, "TWO")
    }

    func testASecondRevisionStillComparesAgainstTheModel() {
        var lines = applyCorrection([line("seg-1", "as heard")], [TranscriptPatch(id: "seg-1", content: "first")])
        lines = applyCorrection(lines, [TranscriptPatch(id: "seg-1", content: "second")])
        XCTAssertEqual(lines[0].content, "second")
        XCTAssertEqual(lines[0].originalContent, "as heard")
    }

    func testPuttingTheModelWordsBackClearsTheMark() {
        var lines = applyCorrection([line("seg-1", "as heard")], [TranscriptPatch(id: "seg-1", content: "a wrong guess")])
        lines = applyCorrection(lines, [TranscriptPatch(id: "seg-1", content: "as heard")])
        XCTAssertEqual(lines[0].content, "as heard")
        XCTAssertNil(lines[0].editedAt)
        XCTAssertNil(lines[0].originalContent)
    }

    func testReassigningAVoiceKeepsTheWordsAndAnEmptyLabelClearsIt() {
        let before = [line("seg-1", "i disagree", speaker: "speaker_1")]
        let after = applyCorrection(before, [TranscriptPatch(id: "seg-1", speaker: "speaker_2")])
        XCTAssertEqual(after[0].speaker, "speaker_2")
        XCTAssertEqual(after[0].originalSpeaker, "speaker_1")
        XCTAssertEqual(after[0].content, "i disagree")
        XCTAssertNil(applyCorrection(before, [TranscriptPatch(id: "seg-1", content: "i disagree", speaker: "")])[0].speaker)
    }

    func testAPatchThatChangesNothingChangesNothing() {
        let before = [line("seg-1", "as heard", speaker: "speaker_1")]
        XCTAssertEqual(
            applyCorrection(before, [TranscriptPatch(id: "seg-1", content: "as heard", speaker: "speaker_1")]), before
        )
    }

    func testOnlyChangedLinesAreSentAndAnEmptiedLineIsNamed() {
        let lines = [line("a", "one", speaker: "speaker_1"), line("b", "two")]
        XCTAssertTrue(transcriptPatches(lines, ["a": TranscriptEdit(content: "one", speaker: "speaker_1")]).isEmpty)
        XCTAssertEqual(
            transcriptPatches(lines, ["a": TranscriptEdit(content: "one", speaker: "speaker_2")]),
            [TranscriptPatch(id: "a", content: "one", speaker: "speaker_2")]
        )
        XCTAssertEqual(emptied(lines, ["b": TranscriptEdit(content: "  ", speaker: "")]), ["b"])
    }
}
