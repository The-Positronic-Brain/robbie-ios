import Foundation

/*
 Where all of a person's notes can be found: what the server lists, what this phone still holds,
 and what it remembers when there is no connection.
 */

public protocol NotesApi: Sendable {
    func notes(_ query: NotesQuery, cursor: String?, limit: Int) async throws -> NoteList
    /// What a server without `/v1/notes` can answer.
    func listVoiceNotes(spaceIds: [String]) async throws -> AudioEvidenceList
}

public let notesPageSize = 50

/// `kind` nil is both kinds.
public struct NotesQuery: Sendable, Equatable {
    public var spaceIds: [String]
    public var kind: String?
    public var text: String

    public init(spaceIds: [String], kind: String? = nil, text: String = "") {
        self.spaceIds = spaceIds
        self.kind = kind
        self.text = text
    }

    /// The same question, whatever order the spaces came in.
    public func sameAs(_ other: NotesQuery) -> Bool {
        Set(spaceIds) == Set(other.spaceIds) && kind == other.kind && text.trimmed == other.text.trimmed
    }
}

public enum NotesSource: Sendable {
    case server
    /// Offline: only what this phone saved, and the screen must say so.
    case cache
    /// Voice notes only: written ones need a newer server.
    case oldServer
}

public struct NotesPage: Sendable, Equatable {
    public var items: [NoteListItem]
    public var total: Int
    public var nextCursor: String?
    public var source: NotesSource
    /// What was asked for: `nextCursor` means nothing for any other query.
    public var query: NotesQuery?

    public init(items: [NoteListItem] = [], total: Int = 0, nextCursor: String? = nil,
                source: NotesSource = .server, query: NotesQuery? = nil) {
        self.items = items
        self.total = total
        self.nextCursor = nextCursor
        self.source = source
        self.query = query
    }
}

/// Newest first, by capture time and then id, as the server orders them.
public func newestNotesFirst(_ notes: [NoteListItem]) -> [NoteListItem] {
    notes.sorted {
        let a = epochMillis(of: $0.capturedAt), b = epochMillis(of: $1.capturedAt)
        return a != b ? a > b : $0.id > $1.id
    }
}

extension AudioEvidence {
    public func asNote() -> NoteListItem {
        NoteListItem(
            id: id, spaceId: spaceId, kind: noteKindAudio, title: title, titleIsAuto: titleIsAuto,
            capturedAt: occurredAt ?? createdAt, createdAt: createdAt, ingestState: ingestState,
            durationMs: durationMs, transcriptEditedAt: transcriptEditedAt
        )
    }
}

extension NoteListItem {
    public func asVoiceNote() -> AudioEvidence {
        AudioEvidence(
            id: id, spaceId: spaceId, title: title, titleIsAuto: titleIsAuto, ingestState: ingestState,
            durationMs: durationMs, transcriptEditedAt: transcriptEditedAt,
            createdAt: createdAt ?? capturedAt, occurredAt: capturedAt
        )
    }
}

private func matching(_ notes: [NoteListItem], _ query: NotesQuery,
                      body: (NoteListItem) -> String = { _ in "" }) -> [NoteListItem] {
    notes.filter {
        query.spaceIds.contains($0.spaceId) && (query.kind == nil || $0.kind == query.kind)
            && containsFolded([$0.title, $0.preview, body($0)].compactMap { $0 }.joined(separator: "\n"), query.text)
    }
}

extension NotesApi {
    public func firstPage(_ query: NotesQuery, limit: Int = notesPageSize) async throws -> NotesPage {
        do {
            let page = try await notes(query, cursor: nil, limit: limit)
            return NotesPage(items: page.items, total: page.total, nextCursor: page.nextCursor, query: query)
        } catch let error as BrainError where error.status == 404 {
            let voice = newestNotesFirst(matching(try await listVoiceNotes(spaceIds: query.spaceIds).items.map { $0.asNote() }, query))
            return NotesPage(items: voice, total: voice.count, source: .oldServer, query: query)
        }
    }

    /// `page` with the next one appended; unchanged when there is no next for this `query`.
    public func nextPage(_ query: NotesQuery, _ page: NotesPage, limit: Int = notesPageSize) async throws -> NotesPage {
        guard let cursor = page.nextCursor else { return page }
        if let asked = page.query, !asked.sameAs(query) { return page }
        let next = try await notes(query, cursor: cursor, limit: limit)
        var all = page
        all.items = (page.items + next.items).distinct(by: \.id)
        all.total = next.total
        all.nextCursor = next.nextCursor
        return all
    }

    /// One more page, handed to `publish` (nil when it could not be had); if shown, what it
    /// brought is confirmed as listed.
    public func moreNotes(
        _ query: NotesQuery, _ page: NotesPage, outbox: OutboxStore, commands: CommandStore,
        publish: (NotesPage?) async -> Bool
    ) async {
        let next = try? await nextPage(query, page)
        // After it is on screen: never a moment with the note in neither place.
        if await publish(next), let next {
            await confirmListed(outbox, commands, next.items)
        }
    }
}

/// Lets overlapping refreshes finish in any order: one that started before what is already
/// published is dropped. Writes run one at a time.
@MainActor
public final class LatestOnly {
    private var issued: Int64 = 0
    private var published: Int64 = 0
    private let lock = AsyncLock()

    public init() {}

    /// Taken before asking the server.
    public func begin() -> Int64 {
        issued += 1
        return issued
    }

    @discardableResult
    public func publish(_ ticket: Int64, _ write: @MainActor () async -> Void) async -> Bool {
        await lock.lock()
        let wanted = ticket >= published
        if wanted {
            published = ticket
            await write()
        }
        await lock.unlock()
        return wanted
    }

    /// What to show when `ticket` failed: nothing if a later one got through. It supersedes
    /// nothing, so an earlier one still in flight may yet publish.
    @discardableResult
    public func unlessSuperseded(_ ticket: Int64, _ write: @MainActor () async -> Void) async -> Bool {
        await lock.lock()
        let wanted = ticket >= published
        if wanted { await write() }
        await lock.unlock()
        return wanted
    }
}

/// The search this phone can do alone, over what it saved. `body` adds the saved full text.
public func offlinePage(_ saved: [NoteListItem], _ query: NotesQuery,
                        body: (NoteListItem) -> String = { _ in "" }) -> NotesPage {
    let found = newestNotesFirst(matching(saved.distinct(by: \.id), query, body: body))
    return NotesPage(items: found, total: found.count, source: .cache)
}

// MARK: - What is still on this phone

/// A note this phone made and the server has not been seen to list yet.
public struct LocalNote: Sendable, Identifiable, Equatable {
    public var rowId: String
    public var item: NoteListItem
    public var sent: Bool
    public var text: String
    public var id: String { rowId }

    public init(rowId: String, item: NoteListItem, sent: Bool, text: String = "") {
        self.rowId = rowId
        self.item = item
        self.sent = sent
        self.text = text
    }
}

private let previewLength = 160

/// Recordings and written notes not yet known to be listed, sent or not.
public func localNotes(_ recordings: [OutboxNote], _ commands: [PendingCommand]) -> [LocalNote] {
    let voice = recordings.filter { !$0.listed }.map { row in
        let sent = row.state == .sent && row.evidenceId != nil
        return LocalNote(
            rowId: row.id,
            item: NoteListItem(
                id: sent ? row.evidenceId! : row.id, spaceId: row.spaceId, kind: noteKindAudio,
                title: row.title, capturedAt: isoInstant(millis: row.recordedAtEpochMs),
                ingestState: "received", durationMs: row.durationMs > 0 ? row.durationMs : nil, missionId: row.missionId
            ),
            sent: sent
        )
    }
    let written = commands.filter { $0.commandType == "capture.create" && !$0.listed }.map { row in
        let text = row.payload["text"]?.content ?? ""
        let sent = row.state == .sent && row.evidenceId != nil
        return LocalNote(
            rowId: row.id,
            item: NoteListItem(
                id: sent ? row.evidenceId! : row.id, spaceId: row.spaceId, kind: noteKindText,
                title: row.payload["title"]?.content, preview: String(text.prefix(previewLength)),
                capturedAt: isoInstant(millis: row.issuedAtMs), ingestState: "stored",
                missionId: row.payload["mission_id"]?.content
            ),
            sent: sent,
            text: text
        )
    }
    return voice + written
}

/// Sent from here and not yet in the server's answer: shown so that nothing drops out of sight.
private func bridging(_ listed: [NoteListItem], _ local: [LocalNote], _ query: NotesQuery) -> [NoteListItem] {
    let ids = Set(listed.map(\.id))
    let sent = local.filter { $0.sent && !ids.contains($0.item.id) }.distinct(by: \.item.id)
    let bodies = Dictionary(sent.map { ($0.item.id, $0.text) }, uniquingKeysWith: { a, _ in a })
    return matching(sent.map(\.item), query) { bodies[$0.id] ?? "" }
}

/// `page` with what has just been sent put where it belongs, once each.
public func withSent(_ page: NotesPage, _ local: [LocalNote], _ query: NotesQuery) -> NotesPage {
    let extra = bridging(page.items, local, query)
    var next = page
    next.items = newestNotesFirst(page.items + extra)
    next.total = page.total + extra.count
    return next
}

/// The rows here that were standing in for a note now listed.
public func nowListed(_ local: [LocalNote], _ listed: [NoteListItem]) -> [LocalNote] {
    let ids = Set(listed.map(\.id))
    return local.filter { $0.sent && ids.contains($0.item.id) }
}

public func confirmListed(_ outbox: OutboxStore, _ commands: CommandStore, _ listed: [NoteListItem]) async {
    for note in nowListed(localNotes(await outbox.all(), await commands.all()), listed) {
        if note.item.kind == noteKindAudio {
            await outbox.setListed(id: note.rowId)
        } else {
            await commands.setListed(id: note.rowId)
        }
    }
}

extension LocalNote {
    /// A written note as this phone has it, for reading before the server can be asked.
    public func asDetail() -> NoteDetail {
        NoteDetail(
            id: item.id, spaceId: item.spaceId, kind: item.kind, title: item.title,
            capturedAt: item.capturedAt, ingestState: item.ingestState,
            segments: [NoteSegment(id: rowId, content: text)]
        )
    }
}

extension BeliefGraph {
    /// What the brain holds that rests on this note.
    public func claimsOn(_ evidenceId: String) -> [GraphNode] {
        neighbours(evidenceId).map(\.other).filter { $0.kind == "claim" }.distinct(by: \.id)
    }
}

// MARK: - Small decisions the screens share

/// Server highlights: escaped text with `<b>` around matches and nothing else.
public struct SnippetPart: Sendable, Equatable {
    public var text: String
    public var matched: Bool
    public init(text: String, matched: Bool) {
        self.text = text
        self.matched = matched
    }
}

public func snippetParts(_ snippet: String) -> [SnippetPart] {
    var parts: [SnippetPart] = []
    var matched = false
    var rest = Substring(snippet)
    func append(_ piece: Substring) {
        if !piece.isEmpty { parts.append(SnippetPart(text: unescape(piece), matched: matched)) }
    }
    while let tag = rest.range(of: "</?b>", options: .regularExpression) {
        append(rest[rest.startIndex..<tag.lowerBound])
        matched = rest[tag] == "<b>"
        rest = rest[tag.upperBound...]
    }
    append(rest)
    return parts
}

/// One pass, so "&amp;lt;" comes out as the text "&lt;" that was written.
private func unescape(_ piece: Substring) -> String {
    let entities = [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")]
    var out = ""
    var rest = piece
    while let amp = rest.firstIndex(of: "&") {
        out += rest[rest.startIndex..<amp]
        rest = rest[amp...]
        if let (name, value) = entities.first(where: { rest.hasPrefix($0.0) }) {
            out += value
            rest = rest.dropFirst(name.count)
        } else {
            out += "&"
            rest = rest.dropFirst()
        }
    }
    return out + rest
}

/// What is still on the phone, apart from what the server has already refused.
public struct Unsent: Sendable, Equatable {
    public var waiting: Int
    public var refused: Int
    public init(waiting: Int, refused: Int) {
        self.waiting = waiting
        self.refused = refused
    }
}

public func unsent(_ recordings: [OutboxNote], _ commands: [PendingCommand]) -> Unsent {
    let refused = recordings.filter { $0.state == .refused }.count + commands.filter { $0.state == .refused }.count
    let open = recordings.filter { $0.state != .sent }.count + commands.filter { $0.state != .sent }.count
    return Unsent(waiting: open - refused, refused: refused)
}

/// Row ids the server has accepted; a new one means it was reached just now.
public func sentIds(_ recordings: [OutboxNote], _ commands: [PendingCommand]) -> Set<String> {
    Set(recordings.filter { $0.state == .sent }.map(\.id)).union(commands.filter { $0.state == .sent }.map(\.id))
}

/// At most once per interval, for refreshes nobody asked for.
public struct Throttle: Sendable {
    private let intervalMs: Int64
    private var last: Int64?

    public init(_ intervalMs: Int64) { self.intervalMs = intervalMs }

    public mutating func due(_ nowMs: Int64) -> Bool {
        if let last, nowMs - last < intervalMs { return false }
        last = nowMs
        return true
    }
}

/// What has not been sent yet and belongs in this view, newest first.
public func notSentYet(_ local: [LocalNote], _ query: NotesQuery, everySpace: Bool) -> [LocalNote] {
    local.filter {
        !$0.sent && (query.spaceIds.contains($0.item.spaceId) || (everySpace && $0.item.spaceId.isEmpty))
            && (query.kind == nil || $0.item.kind == query.kind)
            && containsFolded([$0.item.title, $0.text].compactMap { $0 }.joined(separator: "\n"), query.text)
    }.sorted { epochMillis(of: $0.item.capturedAt) > epochMillis(of: $1.item.capturedAt) }
}

/// Days for the last week, months before that. Headings are English, like the rest of the app.
public func noteGroup(_ iso: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
    guard let instant = parseInstant(iso) else { return "Earlier" }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let day = calendar.startOfDay(for: instant)
    let today = calendar.startOfDay(for: now)
    let age = calendar.dateComponents([.day], from: day, to: today).day ?? 0
    if age == 0 { return "Today" }
    if age == 1 { return "Yesterday" }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = calendar
    formatter.timeZone = timeZone
    formatter.dateFormat = age < 7 ? "EEEE d MMMM" : "MMMM yyyy"
    return formatter.string(from: instant)
}
