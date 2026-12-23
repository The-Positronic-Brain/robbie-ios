import Foundation

/* Decisions about words and colours that every screen shares. */

// MARK: - Organization colours

/// A colour as 0xRRGGBB for each appearance.
public struct ColourPair: Sendable, Equatable {
    public var light: UInt32
    public var dark: UInt32
    public init(_ light: UInt32, _ dark: UInt32) {
        self.light = light
        self.dark = dark
    }
}

/// Violet, raspberry, olive, teal, purple, green: the same order as every other client.
public let organizationPalette = [
    ColourPair(0x6A4CE2, 0x9887EF), ColourPair(0xA23B72, 0xD55181), ColourPair(0x7A6A12, 0xA3A32A),
    ColourPair(0x0F9D9A, 0x00A3B5), ColourPair(0x7B1FA2, 0xAB47BC), ColourPair(0x558B2F, 0x008300),
]

public let personalColour = ColourPair(0x53627A, 0xA9B4C7)

public func spaceColour(_ spaces: [Space], _ spaceId: String) -> ColourPair {
    spaces.colourIndex(spaceId, palette: organizationPalette.count).map { organizationPalette[$0] } ?? personalColour
}

// MARK: - Spaces in words

public let allOrganizations = "All organizations"
public let organizationsAreManagedInTheWeb = "Organizations are created and managed in the web app."

/// Who reads what is saved there.
public func audience(_ space: Space) -> String { space.isPersonal ? "Only you" : "Shared" }

/// What the destination control says, and what VoiceOver reads for it.
public struct DestinationWords: Sendable, Equatable {
    public var label: String
    /// "Name · Shared", on its own line; nil while nothing is chosen.
    public var detail: String?
    public var description: String
}

/// `locked` while recording: the destination was fixed when it started.
public func destinationWords(_ destination: Space?, locked: Bool) -> DestinationWords {
    let words = destination.map { "\($0.label) · \(audience($0))" }
    let description: String
    switch (words, locked) {
    case (nil, true): description = "Recording. It stays on this phone until you choose where to save it"
    case (nil, false): description = "Nowhere chosen yet. Tap to choose"
    case (let words?, true): description = "Recording into \(words)"
    case (let words?, false): description = "Saving to \(words). Tap to change"
    }
    return DestinationWords(
        label: destination.map { "Save to \($0.label)" }
            ?? (locked ? "Choose where afterwards" : "Choose where to save"),
        detail: destination.map(audience),
        description: description
    )
}

public func viewFilterDescription(_ space: Space?) -> String {
    "Showing \(space?.label ?? allOrganizations). Tap to change"
}

// MARK: - Notes

public let untitledNote = "Untitled note"

// MARK: - Graph icons

/// Which icon a point on the map carries. The app picks the glyph.
public enum GraphIcon: Sendable, CaseIterable {
    case claim, evidence, mission, person, organization, project, place, tag, unknown
}

public func graphIcon(_ node: GraphNode) -> GraphIcon {
    switch node.kind {
    case "claim": return .claim
    case "evidence": return .evidence
    case "mission": return .mission
    case "entity":
        switch node.detail {
        case "person": return .person
        case "organization": return .organization
        case "project": return .project
        case "place": return .place
        case "topic", "tag", "concept": return .tag
        default: return .unknown
        }
    default: return .unknown
    }
}

// MARK: - Notifications

/// Two kinds of interruption: something ready to read, and something that needs doing.
public enum NotificationChannel: String, Sendable {
    case transcripts, problems

    public var name: String { self == .problems ? "Problems" : "Transcripts" }
}

/// What a phone notification says. The server already decided whether to interrupt.
public struct NotificationPresentation: Sendable, Equatable {
    public var id: String
    public var channel: NotificationChannel
    public var title: String
    public var body: String
    /// The note to open when tapped, if it is about one.
    public var evidenceId: String?
}

/// Nil when this one must not make a noise.
public func presentation(_ notification: BrainNotification) -> NotificationPresentation? {
    guard notification.interrupt else { return nil }
    let problem = notification.kind == "evidence.ingest_failed"
        || notification.priority == "high" || notification.priority == "urgent"
    return NotificationPresentation(
        id: notification.id,
        channel: problem ? .problems : .transcripts,
        title: notification.title,
        body: notification.subjectType == "claim"
            ? spokenVoices(notification.body ?? "") : notification.body ?? "",
        evidenceId: notification.subjectType == "evidence" ? notification.subjectId : nil
    )
}
