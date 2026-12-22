import Crypto
import Foundation

/*
 Missions and their open questions (spec §9.5). The rules mirror the server's state machine so
 the phone offers only what the server will accept.
 */

// MARK: - Wire shapes

/// One mission in full: `MissionSnapshot.mission`.
public struct Mission: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var spaceId: String
    public var title: String
    @Default<Defaults.Empty> public var objective: String
    public var definitionOfDone: String?
    @Default<Defaults.Active> public var state: String
    public var stateReason: String?
    @Default<Defaults.Zero> public var priority: Int
    public var dueAt: String?
    public var closedAt: String?
    public var createdAt: String?
    public var updatedAt: String?
    public var sensitivity: String?

    enum CodingKeys: String, CodingKey {
        case id, title, objective, state, priority, sensitivity
        case spaceId = "space_id"
        case definitionOfDone = "definition_of_done"
        case stateReason = "state_reason"
        case dueAt = "due_at"
        case closedAt = "closed_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(
        id: String, spaceId: String, title: String, objective: String = "", definitionOfDone: String? = nil,
        state: String = "active", stateReason: String? = nil, priority: Int = 0, dueAt: String? = nil,
        closedAt: String? = nil, createdAt: String? = nil, updatedAt: String? = nil, sensitivity: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.title = title
        self.objective = objective
        self.definitionOfDone = definitionOfDone
        self.state = state
        self.stateReason = stateReason
        self.priority = priority
        self.dueAt = dueAt
        self.closedAt = closedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.sensitivity = sensitivity
    }
}

/// An unresolved question. `proposedAnswer` is an agent's: only a person closes it (ADR 0023).
public struct OpenLoop: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var question: String
    @Default<Defaults.Question> public var loopType: String
    public var blockedOn: String?
    public var dueAt: String?
    public var proposedAnswer: String?
    public var proposedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, question
        case loopType = "loop_type"
        case blockedOn = "blocked_on"
        case dueAt = "due_at"
        case proposedAnswer = "proposed_answer"
        case proposedAt = "proposed_at"
    }

    public init(
        id: String, question: String, loopType: String = "question", blockedOn: String? = nil,
        dueAt: String? = nil, proposedAnswer: String? = nil, proposedAt: String? = nil
    ) {
        self.id = id
        self.question = question
        self.loopType = loopType
        self.blockedOn = blockedOn
        self.dueAt = dueAt
        self.proposedAnswer = proposedAnswer
        self.proposedAt = proposedAt
    }
}

public struct MissionDecision: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var title: String
    @Default<Defaults.Empty> public var statement: String
    public var decidedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, title, statement
        case decidedAt = "decided_at"
    }

    public init(id: String, title: String, statement: String = "", decidedAt: String? = nil) {
        self.id = id
        self.title = title
        self.statement = statement
        self.decidedAt = decidedAt
    }
}

public struct MissionClaim: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var statement: String
    public var confidence: Double?
    public init(id: String, statement: String, confidence: Double? = nil) {
        self.id = id
        self.statement = statement
        self.confidence = confidence
    }
}

public struct MissionClaimInDoubt: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var statement: String
    @Default<Defaults.Empty> public var reason: String
    public init(id: String, statement: String, reason: String = "") {
        self.id = id
        self.statement = statement
        self.reason = reason
    }
}

public struct MissionContradiction: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var claimAId: String
    public var claimBId: String
    public var claimAStatement: String
    public var claimBStatement: String

    enum CodingKeys: String, CodingKey {
        case id
        case claimAId = "claim_a_id"
        case claimBId = "claim_b_id"
        case claimAStatement = "claim_a_statement"
        case claimBStatement = "claim_b_statement"
    }

    public init(id: String, claimAId: String, claimBId: String, claimAStatement: String, claimBStatement: String) {
        self.id = id
        self.claimAId = claimAId
        self.claimBId = claimBId
        self.claimAStatement = claimAStatement
        self.claimBStatement = claimBStatement
    }
}

public struct MissionArtifact: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    @Default<Defaults.Empty> public var artifactType: String
    public var uri: String?

    enum CodingKeys: String, CodingKey {
        case id, name, uri
        case artifactType = "artifact_type"
    }
}

/// `GET /v1/missions/{id}`.
public struct MissionSnapshot: Codable, Sendable, Equatable {
    public var mission: Mission
    /// What the next command names as `expected_version`; nil from an older server.
    public var version: Int?
    /// A journal position. Never an `expected_version`.
    @Default<Defaults.Zero> public var revision: Int
    @Default<Defaults.List<OpenLoop>> public var openLoops: [OpenLoop]
    @Default<Defaults.List<MissionDecision>> public var recentDecisions: [MissionDecision]
    @Default<Defaults.List<MissionClaim>> public var verifiedClaims: [MissionClaim]
    @Default<Defaults.List<MissionClaimInDoubt>> public var claimsNeedingReview: [MissionClaimInDoubt]
    @Default<Defaults.List<MissionContradiction>> public var openContradictions: [MissionContradiction]
    @Default<Defaults.List<MissionArtifact>> public var artifacts: [MissionArtifact]
    /// Nil from a server that predates notes in missions (ADR 0027).
    public var linkedNotes: [LinkedNote]?
    @Default<Defaults.List<SuggestedNote>> public var suggestedNotes: [SuggestedNote]
    @Default<Defaults.List<MissionEntity>> public var entities: [MissionEntity]

    enum CodingKeys: String, CodingKey {
        case mission, version, revision, artifacts, entities
        case openLoops = "open_loops"
        case recentDecisions = "recent_decisions"
        case verifiedClaims = "verified_claims"
        case claimsNeedingReview = "claims_needing_review"
        case openContradictions = "open_contradictions"
        case linkedNotes = "linked_notes"
        case suggestedNotes = "suggested_notes"
    }

    public init(
        mission: Mission, version: Int? = nil, revision: Int = 0, openLoops: [OpenLoop] = [],
        recentDecisions: [MissionDecision] = [], verifiedClaims: [MissionClaim] = [],
        claimsNeedingReview: [MissionClaimInDoubt] = [], openContradictions: [MissionContradiction] = [],
        artifacts: [MissionArtifact] = [], linkedNotes: [LinkedNote]? = nil,
        suggestedNotes: [SuggestedNote] = [], entities: [MissionEntity] = []
    ) {
        self.mission = mission
        self.version = version
        self.revision = revision
        self.openLoops = openLoops
        self.recentDecisions = recentDecisions
        self.verifiedClaims = verifiedClaims
        self.claimsNeedingReview = claimsNeedingReview
        self.openContradictions = openContradictions
        self.artifacts = artifacts
        self.linkedNotes = linkedNotes
        self.suggestedNotes = suggestedNotes
        self.entities = entities
    }
}

/// One journal event on a mission's timeline.
public struct TimelineEntry: Codable, Sendable, Equatable {
    var sequenceRaw: FlexibleInt?
    public var eventType: String
    public var aggregateType: String?
    public var aggregateId: String?
    public var actorId: String?
    public var occurredAt: String
    public var payload: JSONValue?

    public var sequence: Int64 { sequenceRaw?.value ?? 0 }

    enum CodingKeys: String, CodingKey {
        case payload
        case sequenceRaw = "sequence"
        case eventType = "event_type"
        case aggregateType = "aggregate_type"
        case aggregateId = "aggregate_id"
        case actorId = "actor_id"
        case occurredAt = "occurred_at"
    }

    public init(sequence: Int64? = nil, eventType: String, occurredAt: String, payload: JSONValue? = nil) {
        self.sequenceRaw = sequence.map { FlexibleInt($0) }
        self.eventType = eventType
        self.occurredAt = occurredAt
        self.payload = payload
    }
}

public struct MissionTimeline: Codable, Sendable, Equatable {
    @Default<Defaults.List<TimelineEntry>> public var items: [TimelineEntry]
    public var nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }

    public init(items: [TimelineEntry] = [], nextCursor: String? = nil) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct CreateMissionBody: Codable, Sendable, Equatable {
    public var clientCommandId: String
    public var spaceId: String
    public var title: String
    public var objective: String
    public var definitionOfDone: String?
    public var priority: Int?
    public var dueAt: String?

    enum CodingKeys: String, CodingKey {
        case title, objective, priority
        case clientCommandId = "client_command_id"
        case spaceId = "space_id"
        case definitionOfDone = "definition_of_done"
        case dueAt = "due_at"
    }

    public init(clientCommandId: String, spaceId: String, title: String, objective: String,
                definitionOfDone: String? = nil, priority: Int? = nil, dueAt: String? = nil) {
        self.clientCommandId = clientCommandId
        self.spaceId = spaceId
        self.title = title
        self.objective = objective
        self.definitionOfDone = definitionOfDone
        self.priority = priority
        self.dueAt = dueAt
    }
}

public struct CreateMissionResult: Codable, Sendable, Equatable {
    public var missionId: String
    @Default<Defaults.Accepted> public var status: String
    @Default<Defaults.Draft> public var state: String

    enum CodingKeys: String, CodingKey {
        case status, state
        case missionId = "mission_id"
    }
}

public struct TransitionMissionBody: Codable, Sendable, Equatable {
    public var clientCommandId: String
    public var toState: String
    public var reason: String?
    public var expectedVersion: Int?

    enum CodingKeys: String, CodingKey {
        case reason
        case clientCommandId = "client_command_id"
        case toState = "to_state"
        case expectedVersion = "expected_version"
    }

    public init(clientCommandId: String, toState: String, reason: String? = nil, expectedVersion: Int? = nil) {
        self.clientCommandId = clientCommandId
        self.toState = toState
        self.reason = reason
        self.expectedVersion = expectedVersion
    }
}

public struct TransitionMissionResult: Codable, Sendable, Equatable {
    public var missionId: String
    public var from: String?
    public var to: String
    @Default<Defaults.Accepted> public var status: String

    enum CodingKeys: String, CodingKey {
        case from, to, status
        case missionId = "mission_id"
    }
}

// MARK: - The lifecycle

public enum MissionStates {
    public static let draft = "draft"
    public static let active = "active"
    public static let blocked = "blocked"
    public static let review = "review"
    public static let done = "done"
    public static let abandoned = "abandoned"

    public static let all = [draft, active, blocked, review, done, abandoned]
    /// Still open: where something newly said can be filed.
    public static let open = [draft, active, blocked, review]
}

private let transitions: [String: [String]] = [
    MissionStates.draft: [MissionStates.active, MissionStates.abandoned],
    MissionStates.active: [MissionStates.blocked, MissionStates.review, MissionStates.done, MissionStates.abandoned],
    MissionStates.blocked: [MissionStates.active, MissionStates.abandoned, MissionStates.review],
    MissionStates.review: [MissionStates.active, MissionStates.done, MissionStates.blocked, MissionStates.abandoned],
    MissionStates.done: [MissionStates.active],
    MissionStates.abandoned: [MissionStates.active],
]

private let requiresReason: Set<String> = [MissionStates.blocked, MissionStates.abandoned, MissionStates.done]

public func isTerminalMissionState(_ state: String) -> Bool {
    state == MissionStates.done || state == MissionStates.abandoned
}

public func canTransitionMission(from: String, to: String) -> Bool {
    from != to && transitions[from]?.contains(to) == true
}

/// The server refuses these without a reason.
public func transitionNeedsReason(_ to: String) -> Bool { requiresReason.contains(to) }

/// One move a person can make on a mission, worded as the button that makes it.
public struct MissionAction: Sendable, Equatable {
    public var toState: String
    public var label: String
    public var needsReason: Bool
    /// The filled button.
    public var primary: Bool
    /// Closing or abandoning: ask before sending.
    public var closes: Bool
}

/// What a person may do with a mission in `state`, most likely first.
public func missionActions(_ state: String) -> [MissionAction] {
    let allowed = transitions[state] ?? []
    let order: [String]
    switch state {
    case MissionStates.draft: order = [MissionStates.active, MissionStates.abandoned]
    case MissionStates.active:
        order = [MissionStates.review, MissionStates.done, MissionStates.blocked, MissionStates.abandoned]
    case MissionStates.blocked: order = [MissionStates.active, MissionStates.review, MissionStates.abandoned]
    case MissionStates.review:
        order = [MissionStates.done, MissionStates.active, MissionStates.blocked, MissionStates.abandoned]
    default: order = [MissionStates.active]
    }
    return order.filter(allowed.contains).enumerated().map { index, to in
        MissionAction(
            toState: to, label: actionLabel(state, to), needsReason: transitionNeedsReason(to),
            primary: index == 0, closes: isTerminalMissionState(to)
        )
    }
}

private func actionLabel(_ from: String, _ to: String) -> String {
    switch to {
    case MissionStates.active:
        switch from {
        case MissionStates.draft: return "Start"
        case MissionStates.blocked: return "Unblock"
        case MissionStates.review: return "Back to work"
        default: return "Reopen"
        }
    case MissionStates.review: return "Ready for review"
    case MissionStates.done: return "Mark done"
    case MissionStates.blocked: return "Blocked"
    case MissionStates.abandoned: return "Abandon"
    default: return to.capitalizedFirst
    }
}

public func missionStateName(_ state: String) -> String {
    switch state {
    case MissionStates.draft: return "Draft"
    case MissionStates.active: return "Active"
    case MissionStates.blocked: return "Blocked"
    case MissionStates.review: return "In review"
    case MissionStates.done: return "Done"
    case MissionStates.abandoned: return "Abandoned"
    default: return state.capitalizedFirst
    }
}

// MARK: - The list, grouped

/// A heading on the missions screen, in the order the groups are shown.
public enum MissionGroupKind: CaseIterable, Sendable {
    case needsYou, blocked, active, draft, closed

    public var title: String {
        switch self {
        case .needsYou: return "Waiting for you"
        case .blocked: return "Blocked"
        case .active: return "Active"
        case .draft: return "Drafts"
        case .closed: return "Closed"
        }
    }
}

public struct MissionGroup: Sendable, Equatable {
    public var kind: MissionGroupKind
    public var missions: [MissionListItem]
}

public func missionGroupOf(_ state: String) -> MissionGroupKind {
    switch state {
    case MissionStates.review: return .needsYou
    case MissionStates.blocked: return .blocked
    case MissionStates.draft: return .draft
    case MissionStates.done, MissionStates.abandoned: return .closed
    default: return .active
    }
}

/// Empty groups left out. Inside one: priority, then most recently touched, then title.
public func groupMissions(_ missions: [MissionListItem]) -> [MissionGroup] {
    let byGroup = Dictionary(grouping: missions) { missionGroupOf($0.state) }
    return MissionGroupKind.allCases.compactMap { kind in
        guard let group = byGroup[kind] else { return nil }
        return MissionGroup(kind: kind, missions: group.sorted { a, b in
            if (a.priority ?? 0) != (b.priority ?? 0) { return (a.priority ?? 0) > (b.priority ?? 0) }
            if (a.updatedAt ?? "") != (b.updatedAt ?? "") { return (a.updatedAt ?? "") > (b.updatedAt ?? "") }
            return a.title.lowercased() < b.title.lowercased()
        })
    }
}

/// Open questions across open missions, or nil when any count is unknown.
public func openQuestionTotal(_ missions: [MissionListItem]) -> Int? {
    var total = 0
    for mission in missions where !isTerminalMissionState(mission.state) {
        guard let count = mission.openLoopCount else { return nil }
        total += count
    }
    return total
}

// MARK: - Open questions

/// Declared in the order they are listed.
public enum OpenQuestionState: Int, Sendable {
    /// An agent proposed an answer; one tap confirms it.
    case proposed
    case overdue
    case open
}

/// A question in a list across missions. A loose one has no mission.
public struct OpenQuestion: Sendable, Identifiable, Equatable {
    public var loop: OpenLoop
    public var missionId: String?
    public var missionTitle: String?
    public var spaceId: String
    public var id: String { loop.id }

    public init(loop: OpenLoop, missionId: String?, missionTitle: String?, spaceId: String) {
        self.loop = loop
        self.missionId = missionId
        self.missionTitle = missionTitle
        self.spaceId = spaceId
    }
}

extension OpenLoopListItem {
    public func toOpenQuestion() -> OpenQuestion {
        OpenQuestion(
            loop: OpenLoop(
                id: id, question: question, loopType: loopType, blockedOn: blockedOn, dueAt: dueAt,
                // Only the agent's suggestion, never `answer`.
                proposedAnswer: proposal?.answer, proposedAt: proposal?.proposedAt
            ),
            missionId: missionId,
            missionTitle: missionTitle.flatMap { $0.isBlank ? nil : $0 },
            spaceId: spaceId
        )
    }
}

/// Every page of a cursor-paged list. Stops on no cursor, a repeated one, or `maxPages`.
public func collectAllPages<T>(
    maxPages: Int = 25,
    fetch: (String?) async throws -> ([T], String?)
) async rethrows -> [T] {
    var all: [T] = []
    var seen = Set<String>()
    var cursor: String?
    for _ in 0..<maxPages {
        let (items, next) = try await fetch(cursor)
        all += items
        guard let next, seen.insert(next).inserted else { return all }
        cursor = next
    }
    return all
}

public func openQuestionState(_ loop: OpenLoop, now: Date = Date()) -> OpenQuestionState {
    if let answer = loop.proposedAnswer, !answer.isBlank { return .proposed }
    if let due = parseInstant(loop.dueAt), due < now { return .overdue }
    return .open
}

/// Proposed first, then overdue, then by due date (none last), then by question.
public func orderOpenQuestions(_ questions: [OpenQuestion], now: Date = Date()) -> [OpenQuestion] {
    questions.sorted { a, b in
        let sa = openQuestionState(a.loop, now: now).rawValue
        let sb = openQuestionState(b.loop, now: now).rawValue
        if sa != sb { return sa < sb }
        let da = a.loop.dueAt ?? "~", db = b.loop.dueAt ?? "~"
        if da != db { return da < db }
        return a.loop.question.lowercased() < b.loop.question.lowercased()
    }
}

public func loopTypeName(_ type: String) -> String {
    switch type {
    case "question": return "Question"
    case "waiting_on": return "Waiting on"
    case "risk": return "Risk"
    case "follow_up": return "Follow-up"
    default: return type.replacingOccurrences(of: "_", with: " ").capitalizedFirst
    }
}

/// `open_loop.answer` (§17.3).
public func openLoopAnswerCommand(spaceId: String, openLoopId: String, answer: String) -> PendingCommand {
    PendingCommand(
        spaceId: spaceId, commandType: "open_loop.answer",
        payload: .object(["open_loop_id": .string(openLoopId), "answer": .string(answer.trimmed)])
    )
}

/// Discard an agent's proposed answer; the question stays open.
public func openLoopDismissCommand(spaceId: String, openLoopId: String) -> PendingCommand {
    PendingCommand(
        spaceId: spaceId, commandType: "open_loop.dismiss_answer",
        payload: .object(["open_loop_id": .string(openLoopId)])
    )
}

// MARK: - Mission commands, queued

/// `mission.create`. With `startAfterCreate` it is moved to active once the server names it.
public func missionCreateCommand(
    spaceId: String, title: String, objective: String, definitionOfDone: String?, startAfterCreate: Bool
) -> PendingCommand {
    var payload: [String: JSONValue] = ["title": .string(title.trimmed), "objective": .string(objective.trimmed)]
    if let done = definitionOfDone?.trimmed, !done.isEmpty { payload["definition_of_done"] = .string(done) }
    return PendingCommand(
        spaceId: spaceId, commandType: "mission.create", payload: .object(payload),
        followUpState: startAfterCreate ? MissionStates.active : nil
    )
}

/// `mission.transition`: the mission id in the payload, the revision seen in the envelope.
public func missionTransitionCommand(
    spaceId: String, missionId: String, toState: String, reason: String?, expectedVersion: Int?
) -> PendingCommand {
    var payload: [String: JSONValue] = ["mission_id": .string(missionId), "to_state": .string(toState)]
    if let reason = reason?.trimmed, !reason.isEmpty { payload["reason"] = .string(reason) }
    return PendingCommand(
        spaceId: spaceId, commandType: "mission.transition", payload: .object(payload),
        expectedVersion: expectedVersion
    )
}

/// A mission created on this phone that the server has not yet confirmed.
public struct PendingMission: Sendable, Identifiable, Equatable {
    public var clientCommandId: String
    public var spaceId: String
    public var title: String
    public var objective: String
    /// A draft, or active when "start now" was chosen.
    public var willBe: String
    public var issuedAtEpochMs: Int64
    public var id: String { clientCommandId }
}

/// The queued creations still waiting to be sent, oldest first.
public func pendingMissions(_ commands: [PendingCommand]) -> [PendingMission] {
    commands.filter { $0.commandType == "mission.create" && $0.state == .pending }
        .sorted(by: inQueueOrder)
        .map { command in
            PendingMission(
                clientCommandId: command.id,
                spaceId: command.spaceId,
                title: command.payload["title"]?.content ?? "",
                objective: command.payload["objective"]?.content ?? "",
                willBe: command.followUpState ?? MissionStates.draft,
                issuedAtEpochMs: command.issuedAtMs
            )
        }
}

/// A mission creation the brain did not complete as asked, with the reason.
public struct RefusedMission: Sendable, Identifiable, Equatable {
    public var command: PendingCommand
    public var title: String
    public var reason: String
    public var id: String { command.id }
}

/// Refused `mission.create` rows, newest first.
public func refusedMissions(_ commands: [PendingCommand]) -> [RefusedMission] {
    commands.filter { $0.commandType == "mission.create" && $0.state == .refused }
        .sorted { $0.issuedAtMs > $1.issuedAtMs }
        .map { command in
            RefusedMission(
                command: command,
                title: command.payload["title"]?.content ?? "",
                reason: command.refusedReason ?? "The brain refused this mission."
            )
        }
}

/// Mission id to the state a queued, unsent move will put it in (the latest wins).
public func pendingMissionMoves(_ commands: [PendingCommand]) -> [String: String] {
    var moves: [String: String] = [:]
    for command in commands.filter({ $0.commandType == "mission.transition" && $0.state == .pending })
        .sorted(by: inQueueOrder) {
        guard let id = command.payload["mission_id"]?.content,
              let to = command.payload["to_state"]?.content else { continue }
        moves[id] = to
    }
    return moves
}

/// The move that follows an accepted "create and start"; nil when there is nothing to do or the
/// server did not name the mission and its revision.
public func missionStartFollowUp(_ command: PendingCommand, _ result: BatchedCommandResult) -> PendingCommand? {
    guard let to = command.followUpState, command.commandType == "mission.create",
          let body = result.result,
          let id = (body["missionId"] ?? body["mission_id"])?.content,
          let version = body["version"]?.content.flatMap({ Int($0) })
    else { return nil }
    var next = missionTransitionCommand(
        spaceId: command.spaceId, missionId: id, toState: to, reason: nil, expectedVersion: version
    )
    next.id = followUpCommandId(command.id)
    return next
}

/// A function of the create's id, the same UUID Java's `nameUUIDFromBytes` makes.
public func followUpCommandId(_ createId: String) -> String {
    var bytes = Array(Insecure.MD5.hash(data: Data("mission.start:\(createId)".utf8)))
    bytes[6] = (bytes[6] & 0x0f) | 0x30
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    let hex = bytes.map { String(format: "%02x", $0) }.joined()
    let parts = [(0, 8), (8, 4), (12, 4), (16, 4), (20, 12)].map { start, length in
        String(hex.dropFirst(start).prefix(length))
    }
    return parts.joined(separator: "-")
}

/// Why a command was refused, in words a person can act on.
public func refusalReason(_ commandType: String, _ problem: ProblemDetails?, versionSent: Bool = false) -> String {
    let detail = problem?.detail.flatMap { $0.isBlank ? nil : $0 } ?? problem?.title
    if commandType == "claim.accept" && problem?.detail?.contains("'superseded' claim cannot be accepted") == true {
        return proposalReplaced
    }
    if commandType == "claim.accept" && problem?.status == 409 && problem?.type.hasSuffix("version-conflict") == true {
        return versionSent
            ? "This claim changed after you saw it, for example because its note was corrected, "
                + "so it was not accepted. Review it again."
            : "The note was corrected after this claim was proposed, so it was not accepted. Review it again."
    }
    if commandType == "mission.dismiss_note" && problem?.status == 409 {
        return "That note was already linked to the mission, so it stays."
    }
    if commandType.hasSuffix("_note") && problem?.status == 409 {
        return "Someone decided about that note and mission more recently. Their decision stands."
    }
    if commandType.hasSuffix("_note") && problem?.status == 404 {
        return "That note or mission is gone, or they are no longer in the same organization."
    }
    if commandType.hasPrefix("mission.") {
        switch problem?.status {
        case 409: return "The mission changed somewhere else in the meantime. Showing the latest; try again."
        case 403: return "The brain did not accept this phone as a person for that." + (detail.map { " \($0)" } ?? "")
        case 404: return "That mission is gone, or in an organization this phone cannot see."
        default: break
        }
    }
    return detail ?? "The server refused this."
}

// MARK: - The timeline, in words

/// One line of a mission's history.
public struct TimelineLine: Sendable, Equatable {
    public var text: String
    public var detail: String?
    public var kind: String

    public init(text: String, detail: String?, kind: String) {
        self.text = text
        self.detail = detail
        self.kind = kind
    }
}

/// A journal event as a sentence. Unknown events are named by their type rather than dropped.
public func describeTimeline(_ entry: TimelineEntry) -> TimelineLine {
    func field(_ name: String) -> String? {
        guard let value = entry.payload?[name]?.content, value != "null", !value.isBlank else { return nil }
        return value
    }
    func line(_ text: String, _ detail: String?, _ kind: String) -> TimelineLine {
        TimelineLine(text: text, detail: detail, kind: kind)
    }
    switch entry.eventType {
    case "mission.created": return line("Mission created", field("title"), "mission")
    case "mission.transitioned":
        let to = field("to").map(missionStateName) ?? "a new state"
        let text = field("from").map { "Moved from \(missionStateName($0)) to \(to)" } ?? "Moved to \(to)"
        return line(text, field("reason"), "mission")
    case "open_loop.created": return line("\(loopTypeName(field("loop_type") ?? "question")) raised", nil, "question")
    case "open_loop.answered": return line("Question answered", nil, "question")
    case "open_loop.answer_proposed": return line("An agent proposed an answer", nil, "question")
    case "open_loop.answer_dismissed": return line("Proposed answer dismissed", nil, "question")
    case "decision.recorded": return line("Decision recorded", field("title"), "decision")
    case "outcome.recorded": return line("Outcome recorded", field("result")?.capitalizedFirst, "decision")
    case "claim.proposed": return line("Claim proposed", nil, "claim")
    case "claim.accepted": return line("Claim accepted", nil, "claim")
    case "claim.reaffirmed": return line("Claim confirmed again", nil, "claim")
    case "claim.corrected": return line("Claim corrected", nil, "claim")
    case "claim.retracted": return line("Claim withdrawn", field("reason"), "claim")
    case "contradiction.flagged": return line("Contradiction flagged", nil, "claim")
    case "contradiction.resolved": return line("Contradiction resolved", nil, "claim")
    default:
        let words = entry.eventType.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " ")
        return line(words, nil, "other")
    }
}

public func timelineNewestFirst(_ entries: [TimelineEntry]) -> [TimelineEntry] {
    entries.sorted { $0.sequence > $1.sequence }
}

/// What is missing from a mission being written, or nil.
public func missionDraftProblem(title: String, objective: String) -> String? {
    if title.isBlank { return "Give the mission a name." }
    if title.trimmed.count > 300 { return "Keep the name under 300 characters." }
    if objective.isBlank { return "Say what the mission is for." }
    return nil
}
