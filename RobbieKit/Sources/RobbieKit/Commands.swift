import Foundation

/**
 Decisions made while there was no signal (spec §17.1 `pending_outbox`, §17.3).

 The sibling of `OutboxNote`, and the same port of Android's `PendingCommand`. A row is a §10.4
 command envelope waiting for `POST /v1/client-commands/batch`, written before any network call
 is attempted: a review done on a train, or a note typed in a basement, is kept on the phone
 first and sent later, in the order the person did it.
 */
public struct PendingCommand: Codable, Sendable, Identifiable, Equatable {

    public enum State: String, Codable, Sendable {
        case pending
        case sent
        /// Terminal. The server's considered answer, which repeating cannot change.
        case refused
    }

    /// The idempotency key (§10.4), generated here and never regenerated.
    public let id: String
    public let spaceId: String
    public let commandType: String
    /// Exactly what will be sent; hashed once, on the way in.
    public let payload: JSONValue
    public let payloadHash: String
    /// When the person did it, not when the phone managed to say so. Whole milliseconds, as
    /// Android keeps it: a `Date` written as ISO-8601 loses its fraction, and a row read back
    /// would no longer equal the one written.
    public let issuedAtMs: Int64
    public var issuedAt: Date { Date(timeIntervalSince1970: Double(issuedAtMs) / 1000) }
    public var state: State
    public var attempts: Int
    public var lastError: String?
    /// What the server said when it refused: something a person should see.
    public var refusedReason: String?

    public init(
        id: String = UUID().uuidString.lowercased(),
        spaceId: String,
        commandType: String,
        payload: JSONValue,
        issuedAt: Date = Date(),
        state: State = .pending,
        attempts: Int = 0,
        lastError: String? = nil,
        refusedReason: String? = nil
    ) {
        self.id = id
        self.spaceId = spaceId
        self.commandType = commandType
        self.payload = payload
        self.payloadHash = hashPayload(payload)
        self.issuedAtMs = Int64((issuedAt.timeIntervalSince1970 * 1000).rounded())
        self.state = state
        self.attempts = attempts
        self.lastError = lastError
        self.refusedReason = refusedReason
    }

    /// The claim a queued `claim.accept` or `claim.retract` decides, or nil for anything else.
    /// Lets the review screen show "waiting to send" instead of the buttons.
    public var decidedClaimId: String? {
        guard commandType == "claim.accept" || commandType == "claim.retract" else { return nil }
        return payload["claim_id"]?.stringValue
    }
}

// MARK: - The payloads this app can queue

/**
 `claim.accept` (§3.4, §11.3) — a person deciding that a claim holds.

 `onMyWord` is the explicit user assertion; it is sent only when true, because absent and false
 mean the same to the server and absent cannot be mistaken for an assertion. Accepting a claim
 that is in doubt is how a person says it still holds (ADR 0012).
 */
public func claimAcceptCommand(spaceId: String, claimId: String, onMyWord: Bool) -> PendingCommand {
    var payload: [String: JSONValue] = ["claim_id": .string(claimId)]
    if onMyWord { payload["user_assertion"] = .bool(true) }
    return PendingCommand(spaceId: spaceId, commandType: "claim.accept", payload: .object(payload))
}

/// `claim.retract` (§19.5, ADR 0012). The server requires the reason; a later reader sees it.
public func claimRetractCommand(spaceId: String, claimId: String, reason: String) -> PendingCommand {
    PendingCommand(
        spaceId: spaceId,
        commandType: "claim.retract",
        payload: .object([
            "claim_id": .string(claimId),
            "reason": .string(reason.trimmingCharacters(in: .whitespacesAndNewlines)),
        ])
    )
}

/**
 `capture.create` (§11.2, §17.3) — a note typed on the phone.

 Declared as Markdown (core issue #2): headings and code blocks are understood, and prose reads
 the same either way. No `source_type`: what the person types is theirs (ADR 0024).
 */
public func textCaptureCommand(spaceId: String, text: String, title: String?) -> PendingCommand {
    var payload: [String: JSONValue] = [
        "kind": .string("text"),
        "text": .string(text.trimmingCharacters(in: .whitespacesAndNewlines)),
        "media_type": .string("text/markdown"),
    ]
    if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
        payload["title"] = .string(title)
    }
    return PendingCommand(spaceId: spaceId, commandType: "capture.create", payload: .object(payload))
}

// MARK: - Storage

/// What the sender is allowed to do to the queue.
public protocol CommandStoring: Sendable {
    /// What to send next, oldest first, at most `limit`.
    func pending(limit: Int) async -> [PendingCommand]
    func markSent(id: String) async
    func markRefused(id: String, reason: String) async
    func markDeferred(id: String, error: String) async
}

/**
 The queue on disk: one JSON manifest, rewritten atomically, the same design as `OutboxStore`
 and for the same reasons. It holds what a person decided since the phone last had signal.
 */
public actor CommandStore: CommandStoring {

    private let manifest: URL
    private var commands: [PendingCommand]
    private var observers: [UUID: @Sendable ([PendingCommand]) -> Void] = [:]

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.manifest = directory.appendingPathComponent("commands.json")
        self.commands = CommandStore.load(from: manifest)
    }

    /// Every row not yet sent (pending and refused), oldest first: what the interface lists.
    public func unsent() -> [PendingCommand] {
        commands.filter { $0.state != .sent }.sorted { $0.issuedAtMs < $1.issuedAtMs }
    }

    public func pending(limit: Int) -> [PendingCommand] {
        Array(commands.filter { $0.state == .pending }.sorted { $0.issuedAtMs < $1.issuedAtMs }.prefix(limit))
    }

    public func refusedReason(id: String) -> String? {
        commands.first { $0.id == id }?.refusedReason
    }

    public func observe(_ handler: @escaping @Sendable ([PendingCommand]) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        handler(unsent())
        return token
    }

    public func stopObserving(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    /// Returns only once the row is on disk: a screen may close itself after this, not before.
    public func insert(_ command: PendingCommand) throws {
        commands.append(command)
        do {
            try save()
        } catch {
            commands.removeAll { $0.id == command.id }
            throw error
        }
    }

    /// Forget a refused decision once the person has read why. Pending ones are not offered.
    public func dismiss(id: String) {
        guard commands.contains(where: { $0.id == id && $0.state == .refused }) else { return }
        commands.removeAll { $0.id == id }
        try? save()
    }

    public func markSent(id: String) {
        update(id) {
            $0.state = .sent
            $0.lastError = nil
        }
        // Sent rows are history the server now holds; keeping them would grow the file forever.
        commands.removeAll { $0.state == .sent }
        try? save()
    }

    public func markRefused(id: String, reason: String) {
        update(id) {
            $0.state = .refused
            $0.attempts += 1
            $0.refusedReason = reason
        }
    }

    public func markDeferred(id: String, error: String) {
        update(id) {
            $0.attempts += 1
            $0.lastError = error
        }
    }

    private func update(_ id: String, _ change: (inout PendingCommand) -> Void) {
        guard let index = commands.firstIndex(where: { $0.id == id }) else { return }
        change(&commands[index])
        try? save()
    }

    private func save() throws {
        let data = try CommandStore.encoder.encode(commands)
        try data.write(to: manifest, options: .atomic)
        let snapshot = unsent()
        for observer in observers.values { observer(snapshot) }
    }

    private nonisolated static func load(from manifest: URL) -> [PendingCommand] {
        guard let data = try? Data(contentsOf: manifest) else { return [] }
        return (try? decoder.decode([PendingCommand].self, from: data)) ?? []
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

// MARK: - Sending

/// The two calls draining the queue needs. `BrainClient` implements it; tests supply a fake.
public protocol CommandApi: Sendable {
    func me() async throws -> MeResponse
    func submitClientCommands(_ commands: [CommandEnvelope]) async throws -> ClientCommandBatchResult
}

/**
 Draining queued decisions (spec §17.3), the port of Android's `CommandSender`.

 - a refusal (`retryable: false`) is the server's considered answer: the command is marked
   refused and the reason kept for a person to see;
 - anything else leaves it queued;
 - a lost response costs nothing, because the id never changes and the server recognises the
   retry as the same command (§10.4).
 */
public struct CommandSender: Sendable {

    public struct Result: Equatable, Sendable {
        public var sent = 0
        public var refused = 0
        public var deferred = 0

        public init(sent: Int = 0, refused: Int = 0, deferred: Int = 0) {
            self.sent = sent
            self.refused = refused
            self.deferred = deferred
        }
    }

    /// The server accepts 100; fifty keeps a weak connection from dropping one huge request.
    public static let batchLimit = 50

    private let store: CommandStoring
    private let clientFor: @Sendable () async -> CommandApi?

    public init(store: CommandStoring, clientFor: @escaping @Sendable () async -> CommandApi?) {
        self.store = store
        self.clientFor = clientFor
    }

    public func drain() async -> Result {
        let queued = await store.pending(limit: CommandSender.batchLimit)
        if queued.isEmpty { return Result() }
        guard let client = await clientFor() else { return Result() }

        // Asked rather than stored, which also makes this the connectivity check: if the server
        // cannot be reached, nothing is marked and the queue is untouched.
        let deviceId: String
        do {
            guard let id = try await client.me().deviceId else {
                for command in queued {
                    await store.markRefused(id: command.id, reason: "This session has no device identity (spec §7.5).")
                }
                return Result(refused: queued.count)
            }
            deviceId = id
        } catch {
            return Result(deferred: queued.count)
        }

        let envelopes = queued.map { command in
            CommandEnvelope(
                clientCommandId: command.id,
                deviceId: deviceId,
                issuedAt: CommandSender.timestamp.string(from: command.issuedAt),
                spaceId: command.spaceId,
                commandType: command.commandType,
                payloadHash: command.payloadHash,
                payload: command.payload
            )
        }

        let response: ClientCommandBatchResult
        do {
            response = try await client.submitClientCommands(envelopes)
        } catch let error as BrainError {
            // The batch itself was refused: nothing in it was applied, so nothing is refused.
            if !error.isRetryable {
                for command in queued {
                    await store.markDeferred(id: command.id, error: error.errorDescription ?? "Refused.")
                }
            }
            return Result(deferred: queued.count)
        } catch {
            return Result(deferred: queued.count)
        }

        var result = Result()
        let byId = Dictionary(response.results.map { ($0.clientCommandId, $0) }, uniquingKeysWith: { a, _ in a })
        for command in queued {
            guard let answer = byId[command.id] else {
                // Absent is not refused. The idempotency key makes sending it again free.
                result.deferred += 1
                await store.markDeferred(id: command.id, error: "The server did not answer for this.")
                continue
            }
            let reason = answer.problem?.detail ?? answer.problem?.title
            if answer.status != "rejected" {
                result.sent += 1
                await store.markSent(id: command.id)
            } else if answer.retryable {
                result.deferred += 1
                await store.markDeferred(id: command.id, error: reason ?? "Not applied yet.")
            } else {
                result.refused += 1
                await store.markRefused(id: command.id, reason: reason ?? "The server refused this.")
            }
        }
        return result
    }

    private static let timestamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
