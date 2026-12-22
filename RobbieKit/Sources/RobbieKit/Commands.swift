import Foundation

/**
 Decisions made while there was no signal (spec §17.1 `pending_outbox`, §17.3). A row is a §10.4
 command envelope waiting for `POST /v1/client-commands/batch`, written before any network call.
 */
public struct PendingCommand: Codable, Sendable, Identifiable, Equatable {

    public enum State: String, Codable, Sendable {
        case pending
        case sent
        /// Terminal. The server's considered answer, which repeating cannot change.
        case refused
    }

    /// The idempotency key (§10.4), generated here and never regenerated.
    public var id: String
    public var spaceId: String
    public var commandType: String
    /// Exactly what will be sent; hashed once, on the way in.
    public var payload: JSONValue
    public var payloadHash: String
    /// When the person did it.
    public var issuedAtMs: Int64
    public var state: State
    public var attempts: Int
    public var lastError: String?
    /// What the server said when it refused: something a person should see.
    public var refusedReason: String?
    /// The revision of the thing this acts on that the person saw.
    public var expectedVersion: Int?
    /// For `mission.create`: the state to move to once the server has given it an id.
    public var followUpState: String?
    /// Whose it is. Nil only for rows written before accounts were recorded.
    public var accountId: String?
    /// For a typed note: the server has listed it.
    public var listed: Bool
    /// The evidence the server made of it.
    public var evidenceId: String?
    /// Where it stands in the queue; given on insert.
    public var queueOrder: Int64
    /// For a note's link or unlink: the server's `decision_version` once applied.
    public var decisionVersion: Int?
    /// The words the decision was about, to name it by if refused. Never sent.
    public var subject: String?

    /// A written note that has not left the phone, so what it says can still change.
    public var awaitsSubmission: Bool {
        commandType == "capture.create" && state == .pending && attempts == 0
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        spaceId: String,
        commandType: String,
        payload: JSONValue,
        issuedAt: Date = Date(),
        state: State = .pending,
        attempts: Int = 0,
        lastError: String? = nil,
        refusedReason: String? = nil,
        expectedVersion: Int? = nil,
        followUpState: String? = nil,
        accountId: String? = nil,
        listed: Bool = false,
        evidenceId: String? = nil,
        queueOrder: Int64 = 0,
        decisionVersion: Int? = nil,
        subject: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.commandType = commandType
        self.payload = payload
        self.payloadHash = hashPayload(payload)
        self.issuedAtMs = epochMillis(issuedAt)
        self.state = state
        self.attempts = attempts
        self.lastError = lastError
        self.refusedReason = refusedReason
        self.expectedVersion = expectedVersion
        self.followUpState = followUpState
        self.accountId = accountId
        self.listed = listed
        self.evidenceId = evidenceId
        self.queueOrder = queueOrder
        self.decisionVersion = decisionVersion
        self.subject = subject
    }

    /// A copy owned by `accountId`.
    public func owned(by accountId: String?) -> PendingCommand {
        var copy = self
        copy.accountId = accountId
        return copy
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        spaceId = try values.decode(String.self, forKey: .spaceId)
        commandType = try values.decode(String.self, forKey: .commandType)
        payload = try values.decode(JSONValue.self, forKey: .payload)
        payloadHash = try values.decode(String.self, forKey: .payloadHash)
        issuedAtMs = try values.decode(Int64.self, forKey: .issuedAtMs)
        state = try values.decode(State.self, forKey: .state)
        attempts = try values.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        lastError = try values.decodeIfPresent(String.self, forKey: .lastError)
        refusedReason = try values.decodeIfPresent(String.self, forKey: .refusedReason)
        expectedVersion = try values.decodeIfPresent(Int.self, forKey: .expectedVersion)
        followUpState = try values.decodeIfPresent(String.self, forKey: .followUpState)
        accountId = try values.decodeIfPresent(String.self, forKey: .accountId)
        listed = try values.decodeIfPresent(Bool.self, forKey: .listed) ?? (state == .sent)
        evidenceId = try values.decodeIfPresent(String.self, forKey: .evidenceId)
        queueOrder = try values.decodeIfPresent(Int64.self, forKey: .queueOrder) ?? 0
        decisionVersion = try values.decodeIfPresent(Int.self, forKey: .decisionVersion)
        subject = try values.decodeIfPresent(String.self, forKey: .subject)
    }

    /// The claim a queued accept or retract decides, or nil for any other command.
    public var decidedClaimId: String? {
        guard commandType == "claim.accept" || commandType == "claim.retract" else { return nil }
        return payload["claim_id"]?.content
    }

    /// The accepted claim a queued `claim.accept` replaces, or nil.
    public var replacedClaimId: String? {
        commandType == "claim.accept" ? payload["replaces_claim_id"]?.content : nil
    }

    /// The open loop a queued answer or dismissal acts on, or nil for any other command.
    public var decidedOpenLoopId: String? {
        guard commandType == "open_loop.answer" || commandType == "open_loop.dismiss_answer" else { return nil }
        return payload["open_loop_id"]?.content
    }
}

/// The order commands were queued in; the time only separates rows that never were.
public func inQueueOrder(_ a: PendingCommand, _ b: PendingCommand) -> Bool {
    (a.queueOrder, a.issuedAtMs) < (b.queueOrder, b.issuedAtMs)
}

// MARK: - Store

/// The decisions queue on disk, sent rows included. Android's `CommandDao`.
public actor CommandStore {

    /// Held while commands are on the way, so that a deletion waits for their answer.
    public nonisolated let sending = AsyncLock()

    private let manifest: URL
    /// Empty, and never saved, while the manifest cannot be read.
    private var commands: [PendingCommand]
    private var readable: Bool
    private var watchers = Watchers<[PendingCommand]>()

    public init(directory: URL) {
        StoreFile.prepare(directory)
        self.manifest = directory.appendingPathComponent("commands.json")
        let found = Self.load(manifest)
        self.commands = found ?? []
        self.readable = found != nil
    }

    private static func load(_ manifest: URL) -> [PendingCommand]? {
        guard let found = StoreFile.readRows(PendingCommand.self, from: manifest) else { return nil }
        if found.damaged, let data = try? JSONEncoder().encode(found.rows) {
            try? StoreFile.write(data, to: manifest)
        }
        return found.rows
    }

    /// Reads the manifest if it could not be read before.
    @discardableResult
    private func open() -> Bool {
        if readable { return true }
        guard let found = Self.load(manifest) else { return false }
        commands = found
        readable = true
        watchers.send(all())
        return true
    }

    /// Every row, in queue order.
    public func all() -> [PendingCommand] {
        open()
        return commands.sorted(by: inQueueOrder)
    }

    /// Not yet sent, in the order the person did them.
    public func pending(limit: Int = .max) -> [PendingCommand] {
        Array(all().filter { $0.state == .pending }.prefix(limit))
    }

    public func changes() -> AsyncStream<[PendingCommand]> {
        watchers.stream(all()) { [weak self] token in Task { await self?.unwatch(token) } }
    }

    private func unwatch(_ token: UUID) { watchers.remove(token) }

    public func refusedReason(id: String) -> String? {
        open()
        return commands.first { $0.id == id }?.refusedReason
    }

    /// Puts `command` at the end of the queue; returns only once it is on disk.
    public func insert(_ command: PendingCommand) throws {
        guard open() else { throw StoreUnavailable() }
        var row = command
        row.queueOrder = (commands.map(\.queueOrder).max() ?? 0) + 1
        commands.append(row)
        do {
            try save()
        } catch {
            commands.removeAll { $0.id == row.id }
            throw error
        }
    }

    /// For ids derived from another command's, so writing one twice is harmless.
    public func insertIfAbsent(_ command: PendingCommand) throws {
        open()
        if commands.contains(where: { $0.id == command.id }) { return }
        try insert(command)
    }

    public func markSent(id: String) { update(id) { $0.state = .sent; $0.lastError = nil } }

    public func markRefused(id: String, reason: String) {
        update(id) {
            $0.state = .refused
            $0.attempts += 1
            $0.refusedReason = reason
        }
    }

    public func markDeferred(id: String, error: String) {
        update(id) { $0.attempts += 1; $0.lastError = error }
    }

    /// Recorded before a command leaves, so that one whose answer was lost is known to have.
    public func markSubmitted(id: String) { update(id) { $0.attempts = max($0.attempts, 1) } }

    public func setEvidence(id: String, evidenceId: String) { update(id) { $0.evidenceId = evidenceId } }
    public func setDecisionVersion(id: String, version: Int) { update(id) { $0.decisionVersion = version } }
    public func setListed(id: String) { update(id) { $0.listed = true } }
    public func claim(id: String, accountId: String) { update(id) { $0.accountId = accountId } }
    public func setSpace(id: String, spaceId: String) { update(id) { $0.spaceId = spaceId } }

    /// The title of a written note that has never been submitted. Callers hold `sending`.
    @discardableResult
    public func rename(id: String, title: String?) -> Bool {
        guard let command = all().first(where: { $0.id == id }), command.awaitsSubmission,
              case .object(var payload) = command.payload else { return false }
        payload["title"] = title.map(JSONValue.string)
        update(id) {
            $0.payload = .object(payload)
            $0.payloadHash = hashPayload($0.payload)
        }
        return true
    }

    public func setName(evidenceId: String, title: String?) {
        for command in all() where command.evidenceId == evidenceId {
            guard command.commandType == "capture.create", case .object(var payload) = command.payload else { continue }
            payload["title"] = title.map(JSONValue.string)
            // Only what is shown: it has been sent, and is never sent again.
            if command.state == .sent { update(command.id) { $0.payload = .object(payload) } }
        }
    }

    public func delete(id: String) {
        open()
        commands.removeAll { $0.id == id }
        try? save()
    }

    private func update(_ id: String, _ change: (inout PendingCommand) -> Void) {
        open()
        guard let index = commands.firstIndex(where: { $0.id == id }) else { return }
        change(&commands[index])
        try? save()
    }

    private func save() throws {
        guard readable else { throw StoreUnavailable() }
        defer { watchers.send(all()) }
        try StoreFile.write(JSONEncoder().encode(commands), to: manifest)
    }
}

// MARK: - The payloads this app can queue

/// `transcript.correct` (§3.9): the lines a person changed, and nothing else.
public func transcriptCorrectionCommand(spaceId: String, evidenceId: String, patches: [TranscriptPatch]) -> PendingCommand {
    let segments = patches.map { patch -> JSONValue in
        var members: [String: JSONValue] = ["id": .string(patch.id)]
        // Absent, not null: an omitted field is left alone.
        if let content = patch.content { members["content"] = .string(content) }
        if let speaker = patch.speaker { members["speaker"] = .string(speaker) }
        return .object(members)
    }
    return PendingCommand(
        spaceId: spaceId,
        commandType: "transcript.correct",
        payload: .object(["evidence_id": .string(evidenceId), "segments": .array(segments)])
    )
}

/// `claim.propose` (§3.4, §11.3): a line of a transcript, offered as a claim.
public func claimProposalCommand(
    spaceId: String, statement: String, claimType: String, missionId: String?,
    evidenceId: String, segmentId: String, excerpt: String
) -> PendingCommand {
    var payload: [String: JSONValue] = [
        "statement": .string(statement.trimmed),
        "claim_type": .string(claimType),
        "support": .array([.object([
            "evidence_id": .string(evidenceId),
            "segment_id": .string(segmentId),
            "excerpt": .string(excerpt),
        ])]),
    ]
    if let missionId { payload["mission_id"] = .string(missionId) }
    return PendingCommand(spaceId: spaceId, commandType: "claim.propose", payload: .object(payload))
}

/**
 `claim.accept` (§3.4, §11.3). `onMyWord` is the explicit user assertion, sent only when true.
 `seenVersion` is the version the person was shown. See `ReviewClaim.acceptCommand`.
 */
public func claimAcceptCommand(
    spaceId: String, claimId: String, onMyWord: Bool, seenVersion: Int? = nil,
    replacesClaimId: String? = nil, statement: String? = nil
) -> PendingCommand {
    var payload: [String: JSONValue] = ["claim_id": .string(claimId)]
    if onMyWord { payload["user_assertion"] = .bool(true) }
    if let replacesClaimId { payload["replaces_claim_id"] = .string(replacesClaimId) }
    return PendingCommand(
        spaceId: spaceId, commandType: "claim.accept", payload: .object(payload),
        expectedVersion: seenVersion, subject: statement
    )
}

/// `claim.retract` (§19.5, ADR 0012). The server requires the reason.
public func claimRetractCommand(spaceId: String, claimId: String, reason: String) -> PendingCommand {
    PendingCommand(
        spaceId: spaceId,
        commandType: "claim.retract",
        payload: .object(["claim_id": .string(claimId), "reason": .string(reason.trimmed)])
    )
}

/// `capture.create` (§11.2, §17.3): a note typed on the phone, declared as Markdown.
public func textCaptureCommand(spaceId: String, text: String, title: String?, missionId: String? = nil) -> PendingCommand {
    var payload: [String: JSONValue] = [
        "kind": .string("text"),
        "text": .string(text.trimmed),
        "media_type": .string("text/markdown"),
    ]
    if let title = title?.trimmed, !title.isEmpty { payload["title"] = .string(title) }
    if let missionId { payload["mission_id"] = .string(missionId) }
    return PendingCommand(spaceId: spaceId, commandType: "capture.create", payload: .object(payload))
}
