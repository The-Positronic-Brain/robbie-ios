import Foundation

/* What the home screen says about the brain, derived from what the phone already holds. */

/// Where one note is on its way from a recording to something the brain can read.
public enum NoteStage: Sendable { case waiting, transcribing, ready, failed }

public func noteStage(_ ingestState: String) -> NoteStage {
    switch ingestState {
    case "parsed": return .transcribing
    case "segmented", "indexed", "available": return .ready
    case "failed": return .failed
    default: return .waiting
    }
}

/// Declared in the order of urgency.
public enum AttentionKind: Sendable {
    case inDoubt, refused, proposals, openQuestions, missionsToClose, unread, failedNotes, waitingToSend
}

public struct AttentionItem: Sendable, Equatable {
    public var kind: AttentionKind
    public var count: Int
    public init(kind: AttentionKind, count: Int) {
        self.kind = kind
        self.count = count
    }
}

public struct HomeSummary: Sendable, Equatable {
    /// Nil while the review queue has never been read: "unknown" is not "zero".
    public var proposals: Int?
    public var inDoubt: Int?
    public var unread: Int
    public var waitingToSend: Int
    public var refused: Int
    public var transcribing: Int
    public var failedNotes: Int
    public var activeMissions: Int
    /// Nil when the missions came from the cache, which keeps no counts.
    public var openQuestions: Int?
    public var attention: [AttentionItem]

    /// Everything known needs nothing. False while the review queue is unknown.
    public var allClear: Bool { attention.isEmpty && proposals != nil }
    public var attentionTotal: Int { attention.reduce(0) { $0 + $1.count } }
}

public func homeSummary(
    notes: [AudioEvidence], queued: [OutboxNote], commands: [PendingCommand], review: [ReviewClaim]?,
    unread: Int, missions: [MissionListItem], openQuestionCount: Int? = nil
) -> HomeSummary {
    let inDoubt = review.map { $0.filter(\.inDoubt).count }
    let proposals = review.map { $0.filter { !$0.inDoubt }.count }
    let waitingNotes = queued.filter { $0.state != .sent && $0.state != .refused }.count
    let waitingCommands = commands.filter { $0.state == .pending }.count
    let refused = queued.filter { $0.state == .refused }.count + commands.filter { $0.state == .refused }.count
    let stages = notes.map { noteStage($0.ingestState) }
    let failed = stages.filter { $0 == .failed }.count
    let openQuestions = openQuestionCount ?? openQuestionTotal(missions)

    let attention = [
        AttentionItem(kind: .inDoubt, count: inDoubt ?? 0),
        AttentionItem(kind: .refused, count: refused),
        AttentionItem(kind: .proposals, count: proposals ?? 0),
        AttentionItem(kind: .openQuestions, count: openQuestions ?? 0),
        AttentionItem(kind: .missionsToClose, count: missions.filter { $0.state == MissionStates.review }.count),
        AttentionItem(kind: .unread, count: max(unread, 0)),
        AttentionItem(kind: .failedNotes, count: failed),
        AttentionItem(kind: .waitingToSend, count: waitingNotes + waitingCommands),
    ].filter { $0.count > 0 }

    return HomeSummary(
        proposals: proposals,
        inDoubt: inDoubt,
        unread: max(unread, 0),
        waitingToSend: waitingNotes + waitingCommands,
        refused: refused,
        transcribing: stages.filter { $0 == .waiting || $0 == .transcribing }.count,
        failedNotes: failed,
        activeMissions: missions.filter { !isTerminalMissionState($0.state) && $0.state != "archived" }.count,
        openQuestions: openQuestions,
        attention: attention
    )
}

/// The one sentence under the home screen's name.
public func homeHeadline(_ summary: HomeSummary) -> String {
    let total = summary.attentionTotal
    if total == 0 { return summary.proposals == nil ? "Your notes, and what came of them." : "All caught up." }
    return total == 1 ? "1 thing needs you." : "\(total) things need you."
}

/// Words for one attention item.
public func attentionLabel(_ item: AttentionItem, sentence: Bool = false) -> String {
    let n = item.count
    func s(_ word: String) -> String { n == 1 ? word : word + "s" }
    let text: String
    switch item.kind {
    case .inDoubt: text = "\(n) \(s("claim")) in doubt"
    case .refused: text = "\(n) \(s("change")) refused by the brain"
    case .proposals: text = "\(n) \(s("proposal")) to review"
    case .openQuestions: text = "\(n) open \(s("question"))"
    case .missionsToClose: text = "\(n) \(s("mission")) ready to close"
    case .unread: text = "\(n) unread \(s("message"))"
    case .failedNotes: text = "\(n) \(s("note")) failed to transcribe"
    case .waitingToSend: text = "\(n) waiting to send"
    }
    return sentence ? text.capitalizedFirst : text
}
