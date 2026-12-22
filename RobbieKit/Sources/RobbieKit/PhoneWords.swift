import Foundation

/* What the home screen and Settings say about things still on this phone. */

/// What kind of thing a stray is, without saying whose.
public func strayKind(_ commandType: String?) -> String {
    switch commandType {
    case nil: return "A recording"
    case "capture.create": return "A written note"
    case "mission.link_note", "mission.unlink_note", "mission.dismiss_note": return "A note's mission"
    case "transcript.correct": return "A transcript correction"
    case "claim.propose", "claim.accept", "claim.retract": return "A decision about a claim"
    case "mission.create", "mission.transition": return "A mission change"
    case "open_loop.answer", "open_loop.dismiss_answer": return "A decision about a question"
    default: return "An item"
    }
}

/// What a queued command is, in the words the rest of the app uses.
public func describeCommand(_ commandType: String) -> String {
    switch commandType {
    case "transcript.correct": return "A transcript you corrected"
    case "claim.propose": return "A line you cited"
    case "claim.accept": return "A claim you accepted"
    case "claim.retract": return "A claim you withdrew"
    case "capture.create": return "A note you wrote"
    case "mission.link_note": return "A note you added to a mission"
    case "mission.unlink_note": return "A note you removed from a mission"
    case "mission.dismiss_note": return "A suggestion you turned down"
    case "mission.set_entities": return "What a mission is about"
    case "mission.create": return "A mission you created"
    case "mission.transition": return "A mission you moved"
    case "open_loop.answer": return "An answer you gave"
    case "open_loop.dismiss_answer": return "A suggestion you dismissed"
    default: return commandType
    }
}

/// What a queued recording is doing.
public func describeRecording(_ note: OutboxNote) -> String {
    switch note.state {
    case .refused: return "Not sent"
    case .sent: return "Sent"
    case .sending: return "Sending"
    case .pending:
        return note.attempts > 0 ? "Not sent yet, tried \(note.attempts) times" : "Waiting for a connection"
    }
}

/// Kept back until its owner says where it goes.
public func needsChoice(owner: String?, spaceId: String, pending: Bool) -> Bool {
    pending && spaceId.isEmpty && !isUnresolvedOwner(owner)
}

/// What Settings adds to "Unpair this phone?".
public func unpairWarnings(_ unsent: Unsent, recording: Bool) -> String {
    var words = ""
    if recording {
        words += "\n\nA recording is in progress. Unpairing stops it. The audio stays on this phone and "
            + "is sent after you pair it as yourself again."
    }
    if unsent.waiting > 0 {
        let one = unsent.waiting == 1
        words += "\n\n\(unsent.waiting) \(one ? "item has" : "items have") not been sent yet. "
        words += one ? "It stays" : "They stay"
        words += " on this phone, hidden from anyone else, and \(one ? "is" : "are") sent only if "
        words += "you pair this phone as yourself again."
    }
    if unsent.refused > 0 {
        let one = unsent.refused == 1
        words += "\n\n\(unsent.refused) \(one ? "item was" : "items were") refused by the brain. "
        words += "\(one ? "It is" : "They are") kept on this phone and will not be sent again."
    }
    return words
}

/// An address on the person's own network: the only place a debug build may use plain http.
public func isLocalNetworkHost(_ host: String) -> Bool {
    let name = host.lowercased()
    if name == "localhost" || name.hasSuffix(".local") { return true }
    let parts = name.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    guard parts.count == 4, parts.allSatisfy({ $0.map { (0...255).contains($0) } ?? false }) else { return false }
    let first = parts[0]!, second = parts[1]!
    return first == 10 || first == 127 || (first == 192 && second == 168)
        || (first == 172 && (16...31).contains(second))
}
