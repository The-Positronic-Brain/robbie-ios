import XCTest
@testable import RobbieKit

private func note(_ id: String, _ day: Int, space: String = "porto", kind: String = "audio", title: String? = nil) -> NoteListItem {
    NoteListItem(id: id, spaceId: space, kind: kind, title: title, capturedAt: String(format: "2026-09-%02dT10:00:00Z", day))
}

private final class Server: NotesApi, @unchecked Sendable {
    let pages: [NoteList]
    let status: Int
    private(set) var cursors: [String?] = []

    init(_ pages: [NoteList] = [], status: Int = 200) {
        self.pages = pages
        self.status = status
    }

    func notes(_ query: NotesQuery, cursor: String?, limit: Int) async throws -> NoteList {
        cursors.append(cursor)
        if status != 200 { throw failure(status) }
        return pages[cursor.flatMap(Int.init) ?? 0]
    }

    func listVoiceNotes(spaceIds: [String]) async throws -> AudioEvidenceList {
        AudioEvidenceList(items: [
            AudioEvidence(id: "v1", spaceId: "porto", title: "Reunión", ingestState: "available", createdAt: "2026-09-03T10:00:00Z"),
            AudioEvidence(id: "v2", spaceId: "other", ingestState: "available", createdAt: "2026-09-04T10:00:00Z"),
        ])
    }
}

final class NotesTests: XCTestCase {

    private let query = NotesQuery(spaceIds: ["porto"])

    func testPagesFollowTheCursorKeepTheTotalAndNeverRepeatARow() async throws {
        let server = Server([
            NoteList(items: [note("c", 3), note("b", 2)], nextCursor: "1", total: 3),
            NoteList(items: [note("b", 2), note("a", 1)], total: 3),
        ])
        let first = try await server.firstPage(query)
        let all = try await server.nextPage(query, first)
        XCTAssertEqual(all.items.map(\.id), ["c", "b", "a"])
        XCTAssertEqual(all.total, 3)
        XCTAssertNil(all.nextCursor)
        let same = try await server.nextPage(query, all)
        XCTAssertEqual(same, all)
        XCTAssertEqual(server.cursors, [nil, "1"])
    }

    func testAnOlderServerGivesTheVoiceListFilteredHereAndSaysSo() async throws {
        let server = Server(status: 404)
        let page = try await server.firstPage(query)
        XCTAssertEqual(page.source, .oldServer)
        let found = try await server.firstPage(NotesQuery(spaceIds: ["porto"], text: "reunion"))
        XCTAssertEqual(found.items.map(\.id), ["v1"])
        let text = try await server.firstPage(NotesQuery(spaceIds: ["porto"], kind: noteKindText))
        XCTAssertTrue(text.items.isEmpty)
        do {
            _ = try await Server(status: 500).firstPage(query)
            XCTFail("a failing server is not an old one")
        } catch {}
    }

    func testOfflineSearchCoversWhatWasSavedByKindSpaceAndWords() {
        let saved = [note("a", 1, title: "Lease"), note("b", 2, kind: "text"), note("c", 3, space: "gone", title: "Lease")]
        XCTAssertEqual(offlinePage(saved, query).items.map(\.id), ["b", "a"])
        XCTAssertEqual(offlinePage(saved, NotesQuery(spaceIds: ["porto"], kind: "text")).items.map(\.id), ["b"])
        let found = offlinePage(saved, NotesQuery(spaceIds: ["porto"], text: "notary")) { $0.id == "b" ? "Call the Notary" : "" }
        XCTAssertEqual(found.items.map(\.id), ["b"])
        XCTAssertEqual(found.source, .cache)
    }

    private func recording(_ state: OutboxNote.State, _ evidence: String? = nil, listed: Bool = false) -> OutboxNote {
        OutboxNote(
            id: "row-1", fileName: "row-1.m4a", mediaType: "audio/mp4", byteSize: 1, contentHash: "h", durationMs: 5,
            spaceId: "porto", title: "Call", recordedAtEpochMs: 1_790_000_000_000, state: state,
            evidenceId: evidence, accountId: "ines", listed: listed
        )
    }

    private func written(_ text: String, space: String = "porto", state: PendingCommand.State = .pending, evidence: String? = nil) -> PendingCommand {
        var command = textCaptureCommand(spaceId: space, text: text, title: nil)
        command.state = state
        command.evidenceId = evidence
        return command
    }

    func testANoteStaysVisibleFromQueuedToSentToListedExactlyOnce() {
        let queued = localNotes([recording(.pending)], [written("Buy the <b> paint")])
        XCTAssertEqual(queued.map(\.sent), [false, false])
        let empty = NotesPage()
        XCTAssertTrue(withSent(empty, queued, query).items.isEmpty, "still under On this phone")
        let sent = localNotes([recording(.sent, "ev-1")], [written("Buy", state: .sent, evidence: "ev-2")])
        XCTAssertEqual(Set(withSent(empty, sent, query).items.map(\.id)), ["ev-1", "ev-2"])
        XCTAssertEqual(withSent(empty, sent, query).total, 2)
        XCTAssertEqual(withSent(empty, sent + sent, query).items.count, 2)
        let listed = NotesPage(items: [note("ev-1", 1)], total: 1)
        XCTAssertEqual(withSent(listed, sent, query).items.map(\.id).sorted(), ["ev-1", "ev-2"])
        XCTAssertEqual(nowListed(sent, listed.items).map(\.rowId), ["row-1"])
        XCTAssertTrue(localNotes([recording(.sent, "ev-1", listed: true)], []).isEmpty)
    }

    func testUnsentItemsFollowTheFiltersAndGroupingGoesFromDaysToMonths() throws {
        let local = localNotes([], [written("Held thought", space: ""), written("Porto thought")])
        XCTAssertEqual(notSentYet(local, query, everySpace: true).count, 2)
        XCTAssertEqual(notSentYet(local, query, everySpace: false).count, 1)
        XCTAssertTrue(notSentYet(local, NotesQuery(spaceIds: ["porto"], kind: noteKindAudio), everySpace: true).isEmpty)
        XCTAssertEqual(notSentYet(local, NotesQuery(spaceIds: ["porto"], text: "porto"), everySpace: true).count, 1)
        let today = try XCTUnwrap(parseInstant("2026-09-20T12:00:00Z"))
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        func group(_ day: String) -> String { noteGroup("2026-\(day)T10:00:00Z", now: today, timeZone: zone) }
        XCTAssertEqual(group("09-20"), "Today")
        XCTAssertEqual(group("09-19"), "Yesterday")
        XCTAssertEqual(group("09-14"), "Monday 14 September")
        XCTAssertEqual(group("09-13"), "September 2026")
    }

    func testHighlightsBecomeEmphasisAndEverythingElseStaysAsWritten() {
        XCTAssertEqual(
            snippetParts("see <b>kestrel</b> &lt;b&gt;not bold&lt;/b&gt; &amp;lt; &lt;img src=x&gt; <i>"),
            [
                SnippetPart(text: "see ", matched: false), SnippetPart(text: "kestrel", matched: true),
                SnippetPart(text: " <b>not bold</b> &lt; <img src=x> <i>", matched: false),
            ]
        )
        XCTAssertEqual(snippetParts("<b>open"), [SnippetPart(text: "open", matched: true)])
    }

    func testRefusedItemsAreCountedApartFromWhatStillWaits() {
        let refused = written("a", state: .refused), waiting = written("b"), done = written("c", state: .sent)
        let rows = [recording(.pending)]
        XCTAssertEqual(unsent(rows, [refused, waiting, done]), Unsent(waiting: 2, refused: 1))
        XCTAssertEqual(sentIds(rows, [refused, waiting, done]), [done.id])
    }

    func testAutomaticRefreshesAreSpacedOut() {
        var throttle = Throttle(60_000)
        XCTAssertTrue(throttle.due(0))
        XCTAssertFalse(throttle.due(59_999))
        XCTAssertTrue(throttle.due(60_000))
    }

    func testANotesClaimsAreTheClaimPointsOneLineFromIt() {
        let graph = BeliefGraph(
            nodes: [("e", "evidence"), ("c", "claim"), ("m", "mission")].map { GraphNode(id: $0.0, kind: $0.1, label: $0.0) },
            edges: [GraphEdge(source: "c", target: "e", kind: "supports"), GraphEdge(source: "e", target: "m", kind: "part_of")]
        )
        XCTAssertEqual(graph.claimsOn("e").map(\.id), ["c"])
    }

    @MainActor
    func testAnAnswerThatStartedBeforeWhatIsShownIsDropped() async {
        let latest = LatestOnly()
        let older = latest.begin(), newer = latest.begin()
        var shown: [Int] = []
        var published = await latest.publish(newer) { shown.append(2) }
        XCTAssertTrue(published)
        published = await latest.publish(older) { shown.append(1) }
        XCTAssertFalse(published)
        let failed = await latest.unlessSuperseded(older) { shown.append(0) }
        XCTAssertFalse(failed)
        XCTAssertEqual(shown, [2])
    }
}

/// The list the Notes screen reads without a connection.
final class SavedNotesTests: XCTestCase {

    private func detail(_ id: String, _ day: Int, _ text: String = "words") -> NoteDetail {
        NoteDetail(
            id: id, spaceId: "porto", capturedAt: String(format: "2026-09-%02dT10:00:00Z", day),
            segments: [NoteSegment(id: "s", content: text)]
        )
    }

    private func ids(_ cache: NoteCache) async -> Set<String> {
        Set(await cache.noteItems(account: "ines").map(\.id))
    }

    func testTheSavedListIsPerAccountFollowsMembershipAndKeepsOpenedText() async {
        let spaces = Box<Set<String>>(["porto", "ines-private"]), readable = Box(true)
        let cache = NoteCache(file: nil, readable: { readable.value }, visible: { spaces.value })
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("a", 1), note("b", 2)])
        await cache.putNoteDetail(account: "ines", detail("a", 1))
        let other = await cache.noteItems(account: "lucia")
        XCTAssertTrue(other.isEmpty)
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("a", 1)])
        var found = await ids(cache)
        XCTAssertEqual(found, ["a"])
        let details = await cache.noteDetails(account: "ines")
        XCTAssertEqual(details["a"]?.segments.first?.content, "words")
        readable.value = false
        found = await ids(cache)
        XCTAssertTrue(found.isEmpty)
        readable.value = true
        spaces.value = ["ines-private"]
        await cache.keepOnly(spaces.value)
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("late", 1)])
        spaces.value = ["porto", "ines-private"]
        found = await ids(cache)
        XCTAssertTrue(found.isEmpty, "a late answer cannot bring a lost space back")
    }

    func testAReadNoteSurvivesTheFirstPageMovingPastItUntilItIsDeleted() async {
        let clock = Box<Int64>(0)
        let cache = NoteCache(file: nil, now: { clock.change { $0 += 1 }; return clock.value })
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("old", 3), note("mid", 4)])
        await cache.putNoteDetail(account: "ines", detail("old", 3))
        await cache.putOpened(account: "ines", note("mid", 4))
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("new", 9), note("newer", 8)], complete: false)
        var found = await ids(cache)
        XCTAssertEqual(found, ["new", "newer", "old", "mid"])
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("new", 9), note("first", 2)], complete: false)
        found = await ids(cache)
        XCTAssertEqual(found, ["new", "first"])
        await cache.putNoteDetail(account: "ines", detail("gone", 1))
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("new", 9)])
        found = await ids(cache)
        XCTAssertEqual(found, ["new"], "a complete page is all there is")
    }

    func testReadNotesBeyondThePageAreBoundedAndForgottenOnceTheServerSaysSo() async {
        let clock = Box<Int64>(0)
        let cache = NoteCache(file: nil, now: { clock.change { $0 += 1 }; return clock.value })
        for i in 0..<(NoteCache.openedLimit + 5) {
            await cache.putNoteDetail(account: "ines", detail("n\(i)", 1))
        }
        await cache.putNoteItems(account: "ines", spaceId: "porto", [note("new", 9)], complete: false)
        var found = await ids(cache)
        XCTAssertEqual(found.count, NoteCache.openedLimit + 1)
        XCTAssertFalse(found.contains("n0"), "the least recently read goes first")
        await cache.forgetDeleted(account: "ines", listed: ["new"]) { if $0 == "n10" { throw failure(404) } }
        found = await ids(cache)
        XCTAssertFalse(found.contains("n10"))
        XCTAssertEqual(found.count, NoteCache.openedLimit)
        await cache.forgetDeleted(account: "ines", listed: ["new"]) { _ in throw URLError(.notConnectedToInternet) }
        found = await ids(cache)
        XCTAssertEqual(found.count, NoteCache.openedLimit)
    }

    func testNeitherAPreviewNorUnprocessedTextIsStored() async throws {
        let file = temporaryDirectory(self).appendingPathComponent("cache.json")
        let answer = try decode(NoteDetail.self, """
            {"id":"a","space_id":"porto","kind":"text","captured_at":"2026-09-01T10:00:00Z",
             "segments":[],"unprocessed_text":"a key: hunter2"}
            """)
        XCTAssertEqual(answer.unprocessedText, "a key: hunter2")
        let cache = NoteCache(file: file)
        await cache.putNoteDetail(account: "ines", answer)
        let items = await cache.noteItems(account: "ines")
        XCTAssertNil(items.first?.preview)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("hunter2"))
    }
}
