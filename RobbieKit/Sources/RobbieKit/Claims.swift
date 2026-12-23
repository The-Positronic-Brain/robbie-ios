import Foundation

/**
 What a corrected note does to the claims made from it (ADR 0028). The server marks them; the
 phone says so, names the version it showed when a person accepts, and never retries by itself.
 */

extension ReviewClaim {
    /// Accepting what was shown. `replaceOld` is the person's choice, never assumed.
    public func acceptCommand(replaceOld: Bool = false) -> PendingCommand {
        claimAcceptCommand(
            spaceId: spaceId,
            claimId: id,
            onMyWord: acceptNeedsAssertion,
            seenVersion: version,
            replacesClaimId: replaceOld ? correctionOf?.claimId : nil,
            statement: statement
        )
    }
}

public let proposalReplaced = "This proposal was replaced after its note was corrected, so it was not accepted."
public let newerProposalWaiting = "The note was corrected and a newer proposal is waiting."

/// A refused accept, as the person is told about it: the claim's words, and why.
public struct RefusedAccept: Sendable, Equatable {
    public var title: String
    public var reason: String?

    public init(title: String, reason: String?) {
        self.title = title
        self.reason = reason
    }
}

/// `review` is what waits now: it says whether something took the refused proposal's place.
public func refusedAccept(_ command: PendingCommand, review: [ReviewClaim]?) -> RefusedAccept {
    let id = command.decidedClaimId
    let replaced = (review ?? []).flatMap(\.replaces).first { $0.claimId == id }
    let words = command.subject ?? replaced?.statement ?? (review ?? []).first { $0.id == id }?.statement
    return RefusedAccept(
        title: words.map(spokenVoices) ?? "A claim you accepted",
        reason: replaced != nil ? newerProposalWaiting : command.refusedReason
    )
}

/// Commands whose answer may have changed what waits for review.
public func claimAnswers(_ commands: [PendingCommand]) -> Set<String> {
    Set(commands.filter {
        $0.state != .pending && ($0.commandType.hasPrefix("claim.") || $0.commandType == "transcript.correct")
    }.map(\.id))
}

/// Indexing a short note takes seconds; after these the screen stops asking.
public let processingWaitsMs: [Int64] = [5_000, 10_000, 20_000, 40_000]

/// How often a server that does not answer is tried before the screen gives up on it.
public let unreachedTries = 15

public enum Asked: Sendable, Equatable { case done, notYet, unreached }

/// A refusal is an answer. "Busy" and "too slow" are not, any more than silence.
public func askedWithout(_ error: Error) -> Asked {
    if let error = error as? BrainError, !error.isRetryable { return .notYet }
    return .unreached
}

/**
 Ask after each wait, until there is nothing more to ask or the waits run out. A question that
 never reached the server uses up none of them: it is put again after the longest wait, at most
 `unreachedTries` times. Ends when the task is cancelled.
 */
public func askAgain(
    waits: [Int64] = processingWaitsMs,
    pause: (Int64) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0) * 1_000_000) },
    ask: () async -> Asked
) async {
    guard var wait = waits.first else { return }
    var next = 0
    var unreached = 0
    while true {
        do { try await pause(wait) } catch { return }
        switch await ask() {
        case .done:
            return
        case .notYet:
            next += 1
            guard next < waits.count else { return }
            wait = waits[next]
        case .unreached:
            unreached += 1
            guard unreached < unreachedTries else { return }
            wait = waits[waits.count - 1]
        }
    }
}

/// What a card says about a corrected source, or nil when there is nothing to say.
public func sourceCorrectedNotice(_ sourceCorrected: Bool, accepted: Bool) -> String? {
    if !sourceCorrected { return nil }
    return accepted ? "The note was corrected after this was accepted." : "The note was corrected after this was proposed."
}

public struct RereadCorrectedResult: Codable, Sendable, Equatable {
    @Default<Defaults.Zero> public var notes: Int
    @Default<Defaults.Zero> public var marked: Int
    @Default<Defaults.Zero> public var doubted: Int
    @Default<Defaults.False> public var more: Bool

    public init(notes: Int = 0, marked: Int = 0, doubted: Int = 0, more: Bool = false) {
        self.notes = notes
        self.marked = marked
        self.doubted = doubted
        self.more = more
    }
}

/// What a run of "read corrected notes again" got through, and why it stopped early if it did.
public struct RereadRun: Sendable {
    public var notes: Int
    public var doubted: Int
    public var more: Bool
    public var failure: (any Error)?

    public init(notes: Int, doubted: Int, more: Bool, failure: (any Error)? = nil) {
        self.notes = notes
        self.doubted = doubted
        self.more = more
        self.failure = failure
    }

    public func summary() -> String {
        var parts: [String] = []
        let queued: String
        switch notes {
        case 0: queued = "No notes needed to be read again."
        case 1: queued = "1 note queued to be read again."
        default: queued = "\(notes) notes queued to be read again."
        }
        if !(failure != nil && notes == 0) { parts.append(queued) }
        if doubted == 1 { parts.append("1 accepted claim needs a second look.") }
        if doubted > 1 { parts.append("\(doubted) accepted claims need a second look.") }
        if let failure {
            parts.append("It stopped before finishing: \(failure.localizedDescription). Try again.")
        } else if more {
            parts.append("There are more; run it again.")
        }
        return parts.joined(separator: " ")
    }
}

/// A hundred notes a call: enough for any one sitting, and an end if the server never says so.
public let rereadMaxCalls = 20

/// Ask while the server says there is more, at most `maxCalls` times. What was done is kept.
public func rereadWhileMore(
    maxCalls: Int = rereadMaxCalls,
    call: () async throws -> RereadCorrectedResult
) async -> RereadRun {
    var run = RereadRun(notes: 0, doubted: 0, more: true)
    var calls = 0
    while run.more && calls < maxCalls {
        calls += 1
        do {
            let answer = try await call()
            run = RereadRun(notes: run.notes + answer.notes, doubted: run.doubted + answer.doubted, more: answer.more)
        } catch {
            run.failure = error
            return run
        }
    }
    return run
}

/// Answers come back in any order; only the screen still asking may take one.
public struct RequestGuard: Sendable {
    private var latest: Int64 = 0

    public init() {}

    public mutating func next() -> Int64 {
        latest += 1
        return latest
    }

    public func isCurrent(_ request: Int64) -> Bool { request == latest }
}
