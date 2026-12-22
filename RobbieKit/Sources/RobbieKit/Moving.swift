import Foundation

/*
 Moving a mission to another organization: online only and never queued. Its questions and
 decisions go with it; notes and claims stay where they are and leave it.
 */

/// `GET /v1/missions/{id}/move`: without a target only `canMove` means anything.
public struct MissionMovePreview: Codable, Sendable, Equatable {
    @Default<Defaults.False> public var canMove: Bool
    @Default<Defaults.Zero> public var notesUnlinked: Int
    @Default<Defaults.Zero> public var claimsUnlinked: Int

    private enum CodingKeys: String, CodingKey {
        case canMove = "can_move"
        case notesUnlinked = "notes_unlinked"
        case claimsUnlinked = "claims_unlinked"
    }

    public init(canMove: Bool = false, notesUnlinked: Int = 0, claimsUnlinked: Int = 0) {
        self.canMove = canMove
        self.notesUnlinked = notesUnlinked
        self.claimsUnlinked = claimsUnlinked
    }
}

/// `POST /v1/missions/{id}/move`.
public struct MissionMoved: Codable, Sendable, Equatable {
    public var spaceId: String
    public var version: Int?

    private enum CodingKeys: String, CodingKey {
        case spaceId = "space_id"
        case version
    }

    public init(spaceId: String, version: Int? = nil) {
        self.spaceId = spaceId
        self.version = version
    }
}

/// The move being confirmed. `preview` is what the server says it would do to `targetId`.
public struct MissionMoving: Equatable, Sendable {
    public var missionId: String
    public var sourceId: String
    public var targetId: String?
    public var preview: MissionMovePreview?
    public var busy = false
    public var problem: String?

    public init(missionId: String, sourceId: String) {
        self.missionId = missionId
        self.sourceId = sourceId
    }
}

extension MissionSnapshot {
    /// As it stands once moved, before it is read again: nothing that stayed behind.
    public func after(_ moved: MissionMoved) -> MissionSnapshot {
        var next = self
        next.mission.spaceId = moved.spaceId
        next.version = moved.version
        next.verifiedClaims = []
        next.claimsNeedingReview = []
        next.openContradictions = []
        next.linkedNotes = linkedNotes.map { _ in [] }
        next.suggestedNotes = []
        next.entities = []
        return next
    }
}

public func moveTargets(_ spaces: [Space], from sourceId: String) -> [Space] {
    spaces.writable().filter { $0.id != sourceId }.inDisplayOrder()
}

/// What the person reads before moving. `source` is nil when it is not known.
public func moveWords(from source: Space?, to target: Space, _ preview: MissionMovePreview) -> [String] {
    let who = target.isPersonal ? "Only you" : "Everybody in \(target.label)"
    let from = source?.label ?? "the old organization"
    let notes = preview.notesUnlinked, claims = preview.claimsUnlinked
    var lines = ["\(who) will see it, with its questions and decisions."]
    if source?.isPersonal == false { lines.append("People in \(from) will no longer see it.") }
    if notes == 1 { lines.append("1 note stays in \(from) and leaves the mission.") }
    if notes > 1 { lines.append("\(notes) notes stay in \(from) and leave the mission.") }
    if claims == 1 { lines.append("1 claim stays in \(from) and leaves the mission.") }
    if claims > 1 { lines.append("\(claims) claims stay in \(from) and leave the mission.") }
    if notes > 0 { lines.append("Links to those notes are not restored if you move it back.") }
    return lines
}

/**
 How many things for this mission are still to be sent from this phone. Sent after a move they
 would arrive at the organization it left, so the move waits for them.
 */
public func heldForMission(
    _ missionId: String, openLoopIds: Set<String>, commands: [PendingCommand], recordings: [OutboxNote],
    accountId: String?
) -> Int {
    let decisions = commands.filter { command in
        guard command.accountId == accountId && command.state == .pending else { return false }
        if command.payload["mission_id"]?.content == missionId { return true }
        return command.payload["open_loop_id"]?.content.map(openLoopIds.contains) ?? false
    }
    let audio = recordings.filter {
        $0.accountId == accountId && $0.missionId == missionId && ($0.state == .pending || $0.state == .sending)
    }
    return decisions.count + audio.count
}

public func heldWords(_ held: Int) -> String {
    let what = held == 1 ? "1 change for this mission is" : "\(held) changes for this mission are"
    return "\(what) still on this phone. It can move once \(held == 1 ? "it has" : "they have") been sent."
}

public func moveProblem(_ error: Error) -> String {
    if let error = error as? BrainError {
        if error.status == 403 { return "You may not move this mission there." }
        if error.status == 404 { return "The mission or that organization is no longer here." }
        if error.status == 409 { return "The mission changed in the meantime. Try again." }
        if !error.isRetryable { return error.errorDescription ?? "The mission could not be moved." }
    }
    return "The mission was not moved: the server could not be reached."
}
