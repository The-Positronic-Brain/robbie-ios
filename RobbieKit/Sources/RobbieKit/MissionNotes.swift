import Foundation

/* Which notes belong to a mission (ADR 0027). A person says so; the server only suggests. */

public struct SuggestionEntity: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct SuggestionClaim: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var statement: String
    public init(id: String, statement: String) { self.id = id; self.statement = statement }
}

public struct SuggestionReason: Codable, Sendable, Equatable {
    public var kind: String
    @Default<Defaults.List<String>> public var terms: [String]
    public var entity: SuggestionEntity?
    public var claim: SuggestionClaim?

    public init(kind: String, terms: [String] = [], entity: SuggestionEntity? = nil, claim: SuggestionClaim? = nil) {
        self.kind = kind
        self.terms = terms
        self.entity = entity
        self.claim = claim
    }
}

public struct LinkedNoteClaim: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var statement: String
    @Default<Defaults.Proposed> public var reviewState: String
    public var needsReviewReason: String?
    @Default<Defaults.False> public var sourceCorrected: Bool

    enum CodingKeys: String, CodingKey {
        case id, statement
        case reviewState = "review_state"
        case needsReviewReason = "needs_review_reason"
        case sourceCorrected = "source_corrected"
    }

    public init(id: String, statement: String, reviewState: String = "proposed",
                needsReviewReason: String? = nil, sourceCorrected: Bool = false) {
        self.id = id
        self.statement = statement
        self.reviewState = reviewState
        self.needsReviewReason = needsReviewReason
        self.sourceCorrected = sourceCorrected
    }
}

public struct LinkedNote: Codable, Sendable, Equatable {
    public var evidenceId: String
    public var title: String?
    @Default<Defaults.Text> public var kind: String
    public var createdAt: String
    @Default<Defaults.List<LinkedNoteClaim>> public var claims: [LinkedNoteClaim]
    /// Which decision this is, to name in the next one.
    public var decisionVersion: Int?

    enum CodingKeys: String, CodingKey {
        case title, kind, claims
        case evidenceId = "evidence_id"
        case createdAt = "created_at"
        case decisionVersion = "decision_version"
    }

    public init(evidenceId: String, title: String? = nil, kind: String = noteKindText, createdAt: String,
                claims: [LinkedNoteClaim] = [], decisionVersion: Int? = nil) {
        self.evidenceId = evidenceId
        self.title = title
        self.kind = kind
        self.createdAt = createdAt
        self.claims = claims
        self.decisionVersion = decisionVersion
    }
}

public struct SuggestedNote: Codable, Sendable, Equatable {
    public var evidenceId: String
    public var title: String?
    @Default<Defaults.Text> public var kind: String
    public var createdAt: String
    public var reason: SuggestionReason
    public var decisionVersion: Int?

    enum CodingKeys: String, CodingKey {
        case title, kind, reason
        case evidenceId = "evidence_id"
        case createdAt = "created_at"
        case decisionVersion = "decision_version"
    }

    public init(evidenceId: String, title: String? = nil, kind: String = noteKindText, createdAt: String,
                reason: SuggestionReason, decisionVersion: Int? = nil) {
        self.evidenceId = evidenceId
        self.title = title
        self.kind = kind
        self.createdAt = createdAt
        self.reason = reason
        self.decisionVersion = decisionVersion
    }
}

public struct MissionEntity: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    @Default<Defaults.Empty> public var kind: String
    public init(id: String, name: String, kind: String = "") {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

public struct EntitySummary: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var name: String
    @Default<Defaults.Empty> public var kind: String

    enum CodingKeys: String, CodingKey {
        case id, name, kind
        case spaceId = "space_id"
    }

    public init(id: String, spaceId: String, name: String, kind: String = "") {
        self.id = id
        self.spaceId = spaceId
        self.name = name
        self.kind = kind
    }
}

public struct EntityList: Codable, Sendable, Equatable {
    @Default<Defaults.List<EntitySummary>> public var items: [EntitySummary]
    @Default<Defaults.False> public var truncated: Bool
    public init(items: [EntitySummary] = [], truncated: Bool = false) {
        self.items = items
        self.truncated = truncated
    }
}

public struct NoteMission: Codable, Sendable, Equatable {
    public var missionId: String
    public var title: String
    @Default<Defaults.Active> public var state: String
    public var decisionVersion: Int?

    enum CodingKeys: String, CodingKey {
        case title, state
        case missionId = "mission_id"
        case decisionVersion = "decision_version"
    }

    public init(missionId: String, title: String, state: String = "active", decisionVersion: Int? = nil) {
        self.missionId = missionId
        self.title = title
        self.state = state
        self.decisionVersion = decisionVersion
    }
}

public struct SuggestedMission: Codable, Sendable, Equatable {
    public var missionId: String
    public var title: String
    @Default<Defaults.Active> public var state: String
    public var reason: SuggestionReason
    public var decisionVersion: Int?

    enum CodingKeys: String, CodingKey {
        case title, state, reason
        case missionId = "mission_id"
        case decisionVersion = "decision_version"
    }

    public init(missionId: String, title: String, state: String = "active", reason: SuggestionReason,
                decisionVersion: Int? = nil) {
        self.missionId = missionId
        self.title = title
        self.state = state
        self.reason = reason
        self.decisionVersion = decisionVersion
    }
}

/// A mission this note was taken out of, or refused for.
public struct DismissedMission: Codable, Sendable, Equatable {
    public var missionId: String
    public var decisionVersion: Int?

    enum CodingKeys: String, CodingKey {
        case missionId = "mission_id"
        case decisionVersion = "decision_version"
    }

    public init(missionId: String, decisionVersion: Int? = nil) {
        self.missionId = missionId
        self.decisionVersion = decisionVersion
    }
}

/// `GET /v1/evidence/{id}/missions`.
public struct NoteMissions: Codable, Sendable, Equatable {
    public var evidenceId: String
    @Default<Defaults.List<NoteMission>> public var confirmed: [NoteMission]
    @Default<Defaults.List<SuggestedMission>> public var suggested: [SuggestedMission]
    @Default<Defaults.List<DismissedMission>> public var dismissed: [DismissedMission]

    enum CodingKeys: String, CodingKey {
        case confirmed, suggested, dismissed
        case evidenceId = "evidence_id"
    }

    public init(evidenceId: String, confirmed: [NoteMission] = [], suggested: [SuggestedMission] = [],
                dismissed: [DismissedMission] = []) {
        self.evidenceId = evidenceId
        self.confirmed = confirmed
        self.suggested = suggested
        self.dismissed = dismissed
    }
}

/// A note waiting for a yes or a no.
public struct WaitingNote: Codable, Sendable, Identifiable, Equatable {
    public var evidenceId: String
    public var spaceId: String
    public var title: String?
    @Default<Defaults.Text> public var kind: String
    public var createdAt: String
    @Default<Defaults.Empty> public var excerpt: String
    @Default<Defaults.List<SuggestedMission>> public var missions: [SuggestedMission]
    public var id: String { evidenceId }

    enum CodingKeys: String, CodingKey {
        case title, kind, excerpt, missions
        case evidenceId = "evidence_id"
        case spaceId = "space_id"
        case createdAt = "created_at"
    }

    public init(evidenceId: String, spaceId: String, title: String? = nil, kind: String = noteKindText,
                createdAt: String, excerpt: String = "", missions: [SuggestedMission] = []) {
        self.evidenceId = evidenceId
        self.spaceId = spaceId
        self.title = title
        self.kind = kind
        self.createdAt = createdAt
        self.excerpt = excerpt
        self.missions = missions
    }
}

public struct MissionSuggestionList: Codable, Sendable, Equatable {
    @Default<Defaults.List<WaitingNote>> public var items: [WaitingNote]
    public var nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }

    public init(items: [WaitingNote] = [], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

public protocol MissionSuggestionsApi: Sendable {
    func missionSuggestions(spaceIds: [String], cursor: String?) async throws -> MissionSuggestionList
}

/// The most spaces one request for suggestions may name.
public let maxSuggestionSpaces = 10

extension MissionSuggestionsApi {
    /// Every note waiting for a decision, newest first. Nil when the server is too old.
    public func waitingNotes(spaceIds: [String]) async throws -> [WaitingNote]? {
        let ids = spaceIds.distinct { $0 }
        var all: [WaitingNote] = []
        do {
            for start in stride(from: 0, to: ids.count, by: maxSuggestionSpaces) {
                let batch = Array(ids[start..<min(start + maxSuggestionSpaces, ids.count)])
                all += try await collectAllPages { cursor in
                    let page = try await self.missionSuggestions(spaceIds: batch, cursor: cursor)
                    return (page.items, page.nextCursor)
                }
            }
        } catch let error as BrainError where error.status == 404 {
            return nil
        }
        return all.distinct(by: \.evidenceId).sorted {
            epochMillis(of: $0.createdAt) > epochMillis(of: $1.createdAt)
        }
    }
}

/// Why a note may belong to a mission, in words a person can check.
public func reasonText(_ reason: SuggestionReason) -> String {
    let words = reason.terms.map { "“\($0)”" }.joined(separator: ", ")
    switch reason.kind {
    case "entity": return "Mentions \(reason.entity?.name ?? words), which the mission is about."
    case "name": return words.isEmpty ? "Says the mission's name." : "Says \(words), the mission's name or close to it."
    case "topic":
        let claim = reason.claim.map { ", as in the accepted claim “\(spokenVoices($0.statement))”" } ?? ""
        return words.isEmpty ? "Talks about the same thing\(claim)." : "Talks about \(words)\(claim)."
    case "wording": return words.isEmpty ? "Uses similar words." : "Shares the words \(words)."
    default: return "Looks related."
    }
}

// MARK: - Commands, queued
// A note's decision names the decision it was taken on, so an old answer cannot undo a newer one.

public enum NoteDecision: String, CaseIterable, Sendable {
    case linkNote = "mission.link_note"
    case unlinkNote = "mission.unlink_note"
    case dismissNote = "mission.dismiss_note"

    public var commandType: String { rawValue }
}

private let setEntities = "mission.set_entities"

public struct NoteLink: Sendable, Hashable {
    public var missionId: String
    public var evidenceId: String
    public init(missionId: String, evidenceId: String) {
        self.missionId = missionId
        self.evidenceId = evidenceId
    }
}

public func missionNoteCommand(
    _ decision: NoteDecision, spaceId: String, missionId: String, evidenceId: String,
    expectedDecisionVersion: Int? = nil
) -> PendingCommand {
    var payload: [String: JSONValue] = ["mission_id": .string(missionId), "evidence_id": .string(evidenceId)]
    if let version = expectedDecisionVersion { payload["expected_decision_version"] = .number(Double(version)) }
    return PendingCommand(spaceId: spaceId, commandType: decision.commandType, payload: .object(payload))
}

/// The version a new decision about `link` should name, given what the person `seen` and what
/// this phone has already queued.
public func expectedDecisionVersion(_ commands: [PendingCommand], _ link: NoteLink, seen: Int?) -> Int? {
    let last = commands.sorted(by: inQueueOrder).last { command in
        command.state != .refused && NoteDecision(rawValue: command.commandType) != nil
            && command.payload["mission_id"]?.content == link.missionId
            && command.payload["evidence_id"]?.content == link.evidenceId
    }
    guard let last else { return seen }
    if last.state == .pending {
        return last.payload["expected_decision_version"]?.content.flatMap { Int($0) }.map { $0 + 1 }
    }
    guard let answered = last.decisionVersion else { return seen }
    return max(answered, seen ?? answered)
}

/// Queues a decision behind whatever this account already queued about the same pair. The
/// caller serializes calls, so that each is numbered after the one before it.
@discardableResult
public func queueNoteDecision(
    _ store: CommandStore, _ decision: NoteDecision, spaceId: String, link: NoteLink, seen: Int?, accountId: String?
) async throws -> PendingCommand {
    let mine = await store.all().filter { $0.accountId == accountId }
    let command = missionNoteCommand(
        decision, spaceId: spaceId, missionId: link.missionId, evidenceId: link.evidenceId,
        expectedDecisionVersion: expectedDecisionVersion(mine, link, seen: seen)
    ).owned(by: accountId)
    try await store.insert(command)
    return command
}

public func missionEntitiesCommand(spaceId: String, missionId: String, entityIds: [String]) -> PendingCommand {
    PendingCommand(
        spaceId: spaceId, commandType: setEntities,
        payload: .object(["mission_id": .string(missionId), "entity_ids": .array(entityIds.map { .string($0) })])
    )
}

/// What this phone has decided and not yet sent; the latest decision on a pair wins.
public func pendingNoteDecisions(_ commands: [PendingCommand]) -> [NoteLink: NoteDecision] {
    var decided: [NoteLink: NoteDecision] = [:]
    for command in commands.sorted(by: inQueueOrder) where command.state == .pending {
        guard let decision = NoteDecision(rawValue: command.commandType),
              let mission = command.payload["mission_id"]?.content,
              let note = command.payload["evidence_id"]?.content else { continue }
        decided[NoteLink(missionId: mission, evidenceId: note)] = decision
    }
    return decided
}

/// Mission id to the entity set queued for it.
public func pendingEntities(_ commands: [PendingCommand]) -> [String: [String]] {
    var queued: [String: [String]] = [:]
    for command in commands.sorted(by: inQueueOrder)
    where command.commandType == setEntities && command.state == .pending {
        guard let mission = command.payload["mission_id"]?.content,
              let ids = command.payload["entity_ids"]?.arrayValue else { continue }
        queued[mission] = ids.compactMap(\.content)
    }
    return queued
}

/// Everything the screens read out of the queued payloads.
public struct QueuedView: Sendable, Equatable {
    public var answeredLoops: Set<String> = []
    public var newMissions: [PendingMission] = []
    public var refusedMissions: [RefusedMission] = []
    public var missionMoves: [String: String] = [:]
    public var noteDecisions: [NoteLink: NoteDecision] = [:]
    public var entities: [String: [String]] = [:]

    public init() {}
}

public func queuedView(_ commands: [PendingCommand]) -> QueuedView {
    var view = QueuedView()
    view.answeredLoops = Set(commands.filter { $0.state == .pending }.compactMap(\.decidedOpenLoopId))
    view.newMissions = pendingMissions(commands)
    view.refusedMissions = refusedMissions(commands)
    view.missionMoves = pendingMissionMoves(commands)
    view.noteDecisions = pendingNoteDecisions(commands)
    view.entities = pendingEntities(commands)
    return view
}

/// The entities of one space, so that another's are never offered.
public struct EntityChoices: Sendable, Equatable {
    public var spaceId: String
    public var items: [EntitySummary]
    public init(spaceId: String, items: [EntitySummary]) {
        self.spaceId = spaceId
        self.items = items
    }
    public func of(_ space: String) -> [EntitySummary]? { space == spaceId ? items : nil }
}

/// For answers that may arrive out of order: only the last question's is taken.
public struct LatestRequest<Key: Equatable & Sendable>: Sendable {
    private var issued: Int64 = 0
    private var asked: Key?

    public init() {}

    public mutating func begin(_ key: Key) -> Int64 {
        asked = key
        issued += 1
        return issued
    }

    public func isCurrent(_ ticket: Int64, _ key: Key) -> Bool { ticket == issued && key == asked }
}

/// A linked note as a mission screen lists it; `waiting` means the server has not heard yet.
public struct MissionNoteRow: Sendable, Identifiable, Equatable {
    public var evidenceId: String
    public var title: String?
    public var kind: String
    public var createdAt: String?
    public var claims: [LinkedNoteClaim] = []
    public var waiting = false
    public var decisionVersion: Int?
    public var id: String { evidenceId }
}

public struct MissionNotes: Sendable, Equatable {
    public var linked: [MissionNoteRow]
    public var suggested: [SuggestedNote]
}

/// A mission's notes with what is still queued here applied. Nil on an older server.
public func missionNotes(_ snapshot: MissionSnapshot, decisions: [NoteLink: NoteDecision]) -> MissionNotes? {
    guard let linked = snapshot.linkedNotes else { return nil }
    var mine: [String: NoteDecision] = [:]
    for (link, decision) in decisions where link.missionId == snapshot.mission.id { mine[link.evidenceId] = decision }
    let known = Set(linked.map(\.evidenceId))
    let added = mine.filter { $0.value == .linkNote && !known.contains($0.key) }.keys.sorted().map { id in
        let from = snapshot.suggestedNotes.first { $0.evidenceId == id }
        return MissionNoteRow(
            evidenceId: id, title: from?.title, kind: from?.kind ?? noteKindText,
            createdAt: from?.createdAt, waiting: true
        )
    }
    let rows = linked.filter { mine[$0.evidenceId] != .unlinkNote }.map {
        MissionNoteRow(
            evidenceId: $0.evidenceId, title: $0.title, kind: $0.kind, createdAt: $0.createdAt,
            claims: $0.claims, decisionVersion: $0.decisionVersion
        )
    }
    return MissionNotes(
        linked: added + rows,
        suggested: snapshot.suggestedNotes.filter { mine[$0.evidenceId] == nil && !known.contains($0.evidenceId) }
    )
}

public struct NoteMissionRow: Sendable, Identifiable, Equatable {
    public var missionId: String
    public var title: String
    public var waiting = false
    public var decisionVersion: Int?
    public var id: String { missionId }
}

public struct NoteMissionChoices: Sendable, Equatable {
    public var linked: [NoteMissionRow]
    public var suggested: [SuggestedMission]
    /// What "Add to a mission" offers.
    public var addable: [MissionListItem]
    /// The `decision_version` the server gave for an addable mission, by mission id.
    public var addableVersions: [String: Int]
}

public func noteMissionChoices(
    evidenceId: String, spaceId: String, answer: NoteMissions?, missions: [MissionListItem],
    decisions: [NoteLink: NoteDecision]
) -> NoteMissionChoices {
    var mine: [String: NoteDecision] = [:]
    for (link, decision) in decisions where link.evidenceId == evidenceId { mine[link.missionId] = decision }
    let confirmed = answer?.confirmed ?? []
    let suggested = answer?.suggested ?? []
    let known = Set(confirmed.map(\.missionId))
    let added = mine.filter { $0.value == .linkNote && !known.contains($0.key) }.keys.sorted().map { id in
        let title = missions.first { $0.id == id }?.title ?? suggested.first { $0.missionId == id }?.title
        return NoteMissionRow(missionId: id, title: title ?? "A mission", waiting: true)
    }
    let linked = added + confirmed.filter { mine[$0.missionId] != .unlinkNote }
        .map { NoteMissionRow(missionId: $0.missionId, title: $0.title, decisionVersion: $0.decisionVersion) }
    let taken = Set(linked.map(\.missionId))
    var versions: [String: Int] = [:]
    for (id, version) in suggested.map({ ($0.missionId, $0.decisionVersion) })
        + (answer?.dismissed ?? []).map({ ($0.missionId, $0.decisionVersion) }) {
        if let version { versions[id] = version }
    }
    return NoteMissionChoices(
        linked: linked,
        suggested: suggested.filter { mine[$0.missionId] == nil && !taken.contains($0.missionId) },
        addable: missions.filter { $0.spaceId == spaceId && !taken.contains($0.id) && !isTerminalMissionState($0.state) },
        addableVersions: versions
    )
}

/// `waiting` without what has already been decided here.
public func stillWaiting(_ waiting: [WaitingNote], decided: [NoteLink: NoteDecision]) -> [WaitingNote] {
    waiting.compactMap { note in
        // A note linked to one of its suggestions is no longer waiting at all.
        if note.missions.contains(where: {
            decided[NoteLink(missionId: $0.missionId, evidenceId: note.evidenceId)] == .linkNote
        }) { return nil }
        let left = note.missions.filter { decided[NoteLink(missionId: $0.missionId, evidenceId: note.evidenceId)] == nil }
        if left.isEmpty { return nil }
        var rest = note
        rest.missions = left
        return rest
    }
}
