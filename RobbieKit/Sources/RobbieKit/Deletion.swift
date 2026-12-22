import Foundation

/// What deleting a note would do now. Anything the server does not say reads as "no".
public struct DeletionPreview: Codable, Sendable, Equatable {
    public var canDelete: Bool
    public var claimsDeleted: Int
    public var claimsFlagged: Int
    public var missions: Int

    private enum CodingKeys: String, CodingKey {
        case canDelete = "can_delete"
        case claimsDeleted = "claims_deleted"
        case claimsFlagged = "claims_flagged"
        case missions
    }

    public init(canDelete: Bool = false, claimsDeleted: Int = 0, claimsFlagged: Int = 0, missions: Int = 0) {
        self.canDelete = canDelete
        self.claimsDeleted = claimsDeleted
        self.claimsFlagged = claimsFlagged
        self.missions = missions
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        canDelete = try values.decodeIfPresent(Bool.self, forKey: .canDelete) ?? false
        claimsDeleted = try values.decodeIfPresent(Int.self, forKey: .claimsDeleted) ?? 0
        claimsFlagged = try values.decodeIfPresent(Int.self, forKey: .claimsFlagged) ?? 0
        missions = try values.decodeIfPresent(Int.self, forKey: .missions) ?? 0
    }
}

/// Deleting a note is never queued: it is asked and answered online.
public protocol DeletionApi: Sendable {
    func deletionPreview(_ evidenceId: String) async throws -> DeletionPreview
    func deleteEvidence(_ evidenceId: String) async throws
}

extension DeletionApi {
    /// A note that is already gone counts as deleted.
    public func deleteNote(_ evidenceId: String) async throws {
        do {
            try await deleteEvidence(evidenceId)
        } catch let error as BrainError where error.status == 404 {
            return
        }
    }
}

/// Why a note was not deleted, in words for the dialog.
public func deletionProblem(_ error: Error) -> String {
    if let error = error as? BrainError, !error.isRetryable {
        if error.status == 403 { return "You may read this note but not delete it." }
        return error.errorDescription ?? "The note could not be deleted."
    }
    return "The note was not deleted: the server could not be reached."
}

/// What became of something the server was not known to hold, when asked to delete it.
public enum Removal: Equatable, Sendable {
    /// Gone from this phone, and it will never be sent.
    case erased
    /// The server has it, under this id: deleting it is the server's to do.
    case sent(String)
    /// It left and no answer came back. Kept until the server can be asked.
    case unsure
}

/// The dialog's body for a note on the server. `space` is nil when it is no longer known.
public func deletionBody(kind: String, space: Space?, preview: DeletionPreview) -> [String] {
    let what = kind == noteKindText ? "Its text is" : "Its recording and text are"
    var whom = ""
    if let space, !space.isPersonal { whom = ", for everybody in \(space.name)" }
    var lines = ["\(what) erased for good\(whom)."]
    let claims = preview.claimsDeleted, flagged = preview.claimsFlagged, missions = preview.missions
    if claims == 1 { lines.append("1 claim that came only from it is deleted too.") }
    if claims > 1 { lines.append("\(claims) claims that came only from it are deleted too.") }
    if flagged == 1 { lines.append("1 claim with other sources stays, marked for you to check.") }
    if flagged > 1 { lines.append("\(flagged) claims with other sources stay, marked for you to check.") }
    if missions == 1 { lines.append("It is removed from 1 mission.") }
    if missions > 1 { lines.append("It is removed from \(missions) missions.") }
    return lines
}

public func unsentDeletionBody(kind: String) -> String {
    "It has not been sent. This \(kind == noteKindText ? "note" : "recording") is erased from this phone."
}

/**
 Takes a note the server no longer has off this phone: its cached copies, the rows that made
 it, and anything still queued that speaks of it. The inbox goes whole, because a line in it
 may quote the note; it is fetched again.
 */
public func eraseFromPhone(
    _ evidenceId: String, outbox: OutboxStore, commands: CommandStore, cache: NoteCache, account: String?
) async {
    for note in await outbox.all() where note.evidenceId == evidenceId { await outbox.erase(id: note.id) }
    for command in await commands.all() where command.evidenceId == evidenceId || command.payload.mentions(evidenceId) {
        await commands.delete(id: command.id)
    }
    if let account { await cache.forgetNote(account: account, id: evidenceId) }
    await cache.forgetNotifications()
}

extension JSONValue {
    fileprivate func mentions(_ id: String) -> Bool {
        switch self {
        case .string(let text): return text == id
        case .array(let items): return items.contains { $0.mentions(id) }
        case .object(let members): return members.values.contains { $0.mentions(id) }
        default: return false
        }
    }
}
