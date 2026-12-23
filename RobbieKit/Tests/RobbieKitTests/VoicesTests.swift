import XCTest
@testable import RobbieKit

final class VoicesTests: XCTestCase {

    private func line(_ id: String, _ speaker: String?, _ content: String = "words") -> TranscriptSegment {
        TranscriptSegment(id: id, ordinal: 0, content: content, speaker: speaker)
    }

    func testOnlyADiarizersLabelIsReadAsAVoice() {
        XCTAssertEqual(voiceName("speaker_1"), "Voice 1")
        XCTAssertEqual(voiceName("speaker_10"), "Voice 10")
        for typed in ["Ines", "speaker_", "speaker_1b", "Speaker_1", "my speaker_1"] {
            XCTAssertEqual(voiceName(typed), typed)
            XCTAssertFalse(isUnnamedVoice(typed))
        }
    }

    func testAStatementReadsItsWholeWordLabelsAsVoices() {
        XCTAssertEqual(
            spokenVoices("speaker_1 tells speaker_10, not xspeaker_2 or speaker_2b."),
            "Voice 1 tells Voice 10, not xspeaker_2 or speaker_2b."
        )
        XCTAssertEqual(spokenVoices("(speaker_3's flat)"), "(Voice 3's flat)")
    }

    func testAStatementSaysWhichVoicesHaveNoName() {
        XCTAssertNil(namelessLine("Ines has the lease."))
        XCTAssertNil(namelessLine("Invoice 2 is due."))
        XCTAssertEqual(namelessLine("speaker_1 and Voice 1 agree."), "Voice 1 has no name yet.")
        XCTAssertEqual(namelessLine("Voice 2 writes to speaker_1."), "Voice 2 and Voice 1 have no name yet.")
    }

    func testVoicesComeInOrderOfAppearanceWithTheirLongestLine() {
        let voices = noteVoices([
            line("a", "speaker_2", "short"), line("b", nil), line("c", "Ines", "hello"),
            line("d", "speaker_2", "a much longer line"), line("e", "speaker_2", "also a longer line"),
        ])
        XCTAssertEqual(voices.map(\.label), ["speaker_2", "Ines"])
        XCTAssertEqual(voices.map(\.shown), ["Voice 2", "Ines"])
        XCTAssertEqual(voices.map(\.longest.id), ["d", "c"])
        XCTAssertTrue(hasUnnamedVoice([line("a", "speaker_1")]))
        XCTAssertFalse(hasUnnamedVoice([line("a", "Ines"), line("b", nil)]))
    }

    func testNamingSendsEveryLineOfAChangedVoiceAndNoWords() {
        let lines = [line("a", "speaker_1"), line("b", "speaker_2"), line("c", "speaker_1"), line("d", nil)]
        XCTAssertEqual(
            voicePatches(lines, ["speaker_1": "  Lucia \n", "speaker_2": "  "]),
            [TranscriptPatch(id: "a", speaker: "Lucia"), TranscriptPatch(id: "c", speaker: "Lucia")]
        )
        XCTAssertTrue(voicePatches(lines, ["speaker_1": "Voice 1", "speaker_2": ""]).isEmpty)
        // Two voices that are one person.
        XCTAssertEqual(voicePatches(lines, ["speaker_1": "Ines", "speaker_2": "Ines"]).count, 3)
        XCTAssertEqual(voicePatches(lines, ["speaker_2": "Voice 1"]), [TranscriptPatch(id: "b", speaker: "speaker_1")])
        let long = voicePatches(lines, ["speaker_2": String(repeating: "a", count: 140)])
        XCTAssertEqual(long.first?.speaker?.count, 100)
    }

    func testNamesAreCompared() {
        let lines = [line("a", "Ines"), line("b", "Lucia")]
        XCTAssertTrue(voicePatches(lines, ["Ines": "Ines ", "Lucia": "Lucia"]).isEmpty)
        XCTAssertEqual(
            voicePatches(lines, ["Ines": "Lucia", "Lucia": "Ines"]),
            [TranscriptPatch(id: "a", speaker: "Lucia"), TranscriptPatch(id: "b", speaker: "Ines")]
        )
    }

    func testAVoiceTypedInTheLineEditorMeansThatVoice() {
        let lines = [line("a", "speaker_2"), line("b", "Ines")]
        XCTAssertEqual(storedSpeaker("Voice 2", among: lines), "speaker_2")
        XCTAssertEqual(storedSpeaker("Voice 7", among: lines), "Voice 7")
        XCTAssertEqual(storedSpeaker("Voice 2 ", among: lines), "Voice 2 ")
    }

    func testAProposalMayNameItsNote() throws {
        func claim(_ extra: String) throws -> ReviewClaim {
            let json = #"{"id":"c","space_id":"s","statement":"speaker_1 agrees.","review_state":"proposed","created_at":""#
            return try JSONDecoder().decode(ReviewClaim.self, from: Data((json + #"""# + extra + "}").utf8))
        }
        XCTAssertEqual(try claim(#","evidence_id":"n""#).evidenceId, "n")
        XCTAssertNil(try claim(#","evidence_id":null"#).evidenceId)
        XCTAssertNil(try claim("").evidenceId)
    }

    func testBatchesOfFiveHundred() {
        let patches = (0..<1001).map { TranscriptPatch(id: "\($0)", speaker: "Ines") }
        XCTAssertEqual(correctionBatches(patches).map(\.count), [500, 500, 1])
        XCTAssertEqual(correctionBatches(patches).flatMap { $0 }, patches)
        XCTAssertTrue(correctionBatches([]).isEmpty)
    }

    func testWaitingCorrectionsAreShownInTheirOrder() {
        let lines = [line("a", "speaker_1"), line("b", "speaker_2")]
        func command(_ evidenceId: String, _ patch: TranscriptPatch) -> PendingCommand {
            transcriptCorrectionCommand(spaceId: "s", evidenceId: evidenceId, patches: [patch])
        }
        let shown = withQueuedCorrections(lines, [
            command("n", TranscriptPatch(id: "a", speaker: "Ines")),
            command("n", TranscriptPatch(id: "b", speaker: "Lucia")),
            command("n", TranscriptPatch(id: "a", speaker: "Mariana")),
            command("other", TranscriptPatch(id: "b", speaker: "Nobody")),
        ], evidenceId: "n")
        XCTAssertEqual(shown.map(\.speaker), ["Mariana", "Lucia"])
        XCTAssertEqual(shown.map(\.content), ["words", "words"])
    }
}
