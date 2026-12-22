import Foundation
import XCTest
@testable import RobbieKit

private let space = Space(id: "space-1", name: "Meridian", kind: "project", role: "owner")

final class DeletionWordsTests: XCTestCase {

    func testTheDialogCountsWhatGoesWithTheNote() {
        let preview = DeletionPreview(canDelete: true, claimsDeleted: 1, claimsFlagged: 2, missions: 1)
        XCTAssertEqual(deletionBody(kind: noteKindAudio, space: space, preview: preview), [
            "Its recording and text are erased for good, for everybody in Meridian.",
            "1 claim that came only from it is deleted too.",
            "2 claims with other sources stay, marked for you to check.",
            "It is removed from 1 mission.",
        ])
        let mine = Space(id: "p", name: "Ines", kind: "personal", role: "owner")
        XCTAssertEqual(
            deletionBody(kind: noteKindText, space: mine, preview: DeletionPreview(canDelete: true)),
            ["Its text is erased for good."]
        )
        XCTAssertEqual(
            unsentDeletionBody(kind: noteKindAudio),
            "It has not been sent. This recording is erased from this phone."
        )
    }

    func testAPreviewThatSaysNothingDoesNotOfferDeletion() throws {
        XCTAssertEqual(try decode(DeletionPreview.self, "{}"), DeletionPreview())
    }

    private final class Server: DeletionApi, @unchecked Sendable {
        let status: Int
        init(_ status: Int) { self.status = status }
        func deletionPreview(_ evidenceId: String) async throws -> DeletionPreview { DeletionPreview() }
        func deleteEvidence(_ evidenceId: String) async throws { throw failure(status, "No", "Said the server.") }
    }

    func testAlreadyGoneCountsAsDeletedAndARefusalIsSaid() async throws {
        try await Server(404).deleteNote("ev-1")
        do {
            try await Server(403).deleteNote("ev-1")
            XCTFail("a refusal was swallowed")
        } catch {
            XCTAssertEqual(deletionProblem(error), "You may read this note but not delete it.")
        }
        XCTAssertEqual(deletionProblem(failure(409, "No", "Said the server.")), "Said the server.")
        XCTAssertEqual(
            deletionProblem(failure(503)), "The note was not deleted: the server could not be reached."
        )
    }
}

final class EraseTests: XCTestCase {

    func testEverythingAboutTheNoteLeavesAndNothingElse() async throws {
        let directory = temporaryDirectory(self)
        let outbox = OutboxStore(directory: directory)
        let commands = CommandStore(directory: directory)
        let cache = NoteCache(file: directory.appendingPathComponent("cache.json"))
        for (id, evidence) in [("n1", "ev-1"), ("n2", "ev-2")] {
            try Data([1]).write(to: directory.appendingPathComponent("\(id).m4a"))
            try Data([1]).write(to: directory.appendingPathComponent("\(id).rec"))
            try await outbox.insert(OutboxNote(
                id: id, fileName: "\(id).m4a", mediaType: "audio/mp4", byteSize: 1, contentHash: "h",
                durationMs: 1, spaceId: "space-1", recordedAtEpochMs: 1, state: .sent, evidenceId: evidence
            ))
            try await commands.insert(transcriptCorrectionCommand(
                spaceId: "space-1", evidenceId: evidence, patches: []
            ))
            await cache.putOpened(account: "ines", NoteListItem(
                id: evidence, spaceId: "space-1", kind: noteKindAudio, capturedAt: "2026-01-01T00:00:00Z"
            ))
        }
        await cache.putNotifications(try decode([BrainNotification].self, """
            [{"id":"a","kind":"k","title":"t","body":"b","created_at":"2026-01-01T00:00:00Z"}]
            """))

        await eraseFromPhone("ev-1", outbox: outbox, commands: commands, cache: cache, account: "ines")

        let rows = await outbox.all()
        XCTAssertEqual(rows.map(\.id), ["n2"])
        let exists = { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
        XCTAssertFalse(exists("n1.m4a"))
        XCTAssertFalse(exists("n1.rec"))
        XCTAssertTrue(exists("n2.m4a"))
        let queued = await commands.all()
        XCTAssertEqual(queued.count, 1)
        let kept = await cache.noteItems(account: "ines")
        XCTAssertEqual(kept.map(\.id), ["ev-2"])
        let inbox = await cache.notifications()
        XCTAssertTrue(inbox.isEmpty)
    }

    func testAnAuthoritativePageNamesTheSavedNotesItLacks() async {
        let cache = NoteCache(file: temporaryDirectory(self).appendingPathComponent("cache.json"))
        func note(_ id: String, _ day: Int) -> NoteListItem {
            NoteListItem(id: id, spaceId: "s", kind: noteKindText, capturedAt: "2026-01-0\(day)T00:00:00Z")
        }
        await cache.putNoteItems(account: "a", spaceId: "s", [note("old", 1), note("gone", 3), note("kept", 4)])
        let partial = await cache.putNoteItems(
            account: "a", spaceId: "s", [note("kept", 4), note("edge", 2)], complete: false
        )
        XCTAssertEqual(partial, ["gone"])
    }
}

final class RetryTests: XCTestCase {

    func testSendAgainStartsARefusedRecordingOver() async throws {
        let store = OutboxStore(directory: temporaryDirectory(self))
        for (id, state) in [("n1", OutboxNote.State.refused), ("n2", .sending)] {
            try await store.insert(OutboxNote(
                id: id, fileName: "\(id).m4a", mediaType: "audio/mp4", byteSize: 10, contentHash: "h",
                durationMs: 1, spaceId: "s", recordedAtEpochMs: 1, uploadId: "up", sentBytes: 5,
                state: state, attempts: 3, lastError: "no"
            ))
            await store.retry(id: id)
        }
        let rows = await store.all()
        let again = rows.first { $0.id == "n1" }
        XCTAssertEqual(again?.state, .pending)
        XCTAssertNil(again?.uploadId)
        XCTAssertEqual(again?.sentBytes, 0)
        XCTAssertEqual(again?.attempts, 0)
        XCTAssertNil(again?.lastError)
        XCTAssertEqual(rows.first { $0.id == "n2" }?.uploadId, "up")
    }
}

final class DestinationWordsTests: XCTestCase {

    func testTheSecondLineSaysOnlyWhoSeesIt() {
        let mine = Space(id: "p", name: "Ines", kind: "personal", role: "owner")
        XCTAssertEqual(destinationWords(mine, locked: false).detail, "Only you")
        XCTAssertEqual(destinationWords(space, locked: true).detail, "Shared")
        XCTAssertNil(destinationWords(nil, locked: false).detail)
    }
}
