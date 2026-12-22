import Foundation

/**
 Draining queued decisions (spec §17.3). A refusal is the server's considered answer and is kept
 with its reason; anything else stays queued; a lost response costs nothing because the id never
 changes (§10.4).
 */
public struct CommandSender: Sendable {

    public struct Result: Equatable, Sendable {
        public var sent: Int
        public var refused: Int
        public var deferred: Int
        /// Follow-up commands written during this round, not yet sent.
        public var followUps: Int

        public init(sent: Int = 0, refused: Int = 0, deferred: Int = 0, followUps: Int = 0) {
            self.sent = sent
            self.refused = refused
            self.deferred = deferred
            self.followUps = followUps
        }
    }

    /// The server accepts 100; fifty keeps a weak connection from dropping one huge request.
    public static let batchLimit = 50

    private let store: CommandStore
    private let accountFor: @Sendable () -> String?
    private let clientFor: @Sendable () -> (any CommandApi)?

    public init(
        store: CommandStore,
        accountFor: @escaping @Sendable () -> String? = { nil },
        clientFor: @escaping @Sendable () -> (any CommandApi)?
    ) {
        self.store = store
        self.accountFor = accountFor
        self.clientFor = clientFor
    }

    /// A created mission's "start it" move can only be written once the server has named the
    /// mission, so after a round that wrote one the queue is read once more.
    @discardableResult
    public func drain() async -> Result {
        var total = await store.sending.withLock { await drainOnce() }
        if total.followUps > 0 {
            let next = await store.sending.withLock { await drainOnce() }
            total = Result(
                sent: total.sent + next.sent,
                refused: total.refused + next.refused,
                deferred: total.deferred + next.deferred
            )
        }
        return total
    }

    /**
     Deletes a written note not known to be on the server. One that was submitted and not
     answered is sent again first: the id makes that harmless, and only the answer tells
     whether there is something on the server to delete.
     */
    public func delete(id: String) async -> Removal {
        let first = await removeIfSafe(id)
        if first != .unsure { return first }
        await drain()
        return await removeIfSafe(id)
    }

    /// Renames a written note that has not been submitted.
    public func rename(id: String, title: String?) async -> LocalRename {
        await store.sending.withLock {
            guard let command = await store.all().first(where: { $0.id == id }) else { return LocalRename.gone }
            if command.state == .sent, let evidenceId = command.evidenceId { return .sent(evidenceId) }
            return await store.rename(id: id, title: title) ? .renamed : .started
        }
    }

    private func removeIfSafe(_ id: String) async -> Removal {
        await store.sending.withLock {
            guard let command = await store.all().first(where: { $0.id == id }) else { return Removal.erased }
            if command.state == .sent, let evidenceId = command.evidenceId { return .sent(evidenceId) }
            if command.state == .pending && command.attempts > 0 { return .unsure }
            await store.delete(id: id)
            return .erased
        }
    }

    private func drainOnce() async -> Result {
        if await store.pending().isEmpty { return Result() }
        // The client before the account: a client is bound to the pairing it was built in.
        guard let client = clientFor() else { return Result() }
        let account = accountFor()
        let queued = Array(await store.pending()
            .filter { $0.accountId == account && !$0.spaceId.isEmpty }
            .prefix(CommandSender.batchLimit))
        if queued.isEmpty { return Result() }

        // Also the connectivity check: unreachable marks nothing.
        let deviceId: String?
        do {
            deviceId = try await client.me().deviceId
        } catch {
            return Result(deferred: queued.count)
        }
        guard let deviceId else {
            for command in queued {
                await store.markRefused(id: command.id, reason: "This session has no device identity (spec §7.5).")
            }
            return Result(refused: queued.count)
        }

        let envelopes = queued.map { command in
            CommandEnvelope(
                clientCommandId: command.id,
                deviceId: deviceId,
                issuedAt: isoInstant(millis: command.issuedAtMs),
                spaceId: command.spaceId,
                commandType: command.commandType,
                payloadHash: command.payloadHash,
                payload: command.payload,
                expectedVersion: command.expectedVersion
            )
        }

        for command in queued { await store.markSubmitted(id: command.id) }
        let response: ClientCommandBatchResult
        do {
            response = try await client.submitClientCommands(envelopes)
        } catch let error as BrainError {
            // The batch itself was refused: nothing in it was applied, so nothing is refused.
            if !error.isRetryable {
                for command in queued {
                    await store.markDeferred(id: command.id, error: error.localizedDescription)
                }
            }
            return Result(deferred: queued.count)
        } catch {
            return Result(deferred: queued.count)
        }

        var result = Result()
        let byId = Dictionary(response.results.map { ($0.clientCommandId, $0) }, uniquingKeysWith: { _, last in last })
        for command in queued {
            guard let answer = byId[command.id] else {
                // Absent is not refused.
                result.deferred += 1
                await store.markDeferred(id: command.id, error: "The server did not answer for this.")
                continue
            }
            if answer.status != "rejected" {
                // Before the row reads as sent, so it is never sent and nameless.
                if let evidence = (answer.result?["evidenceId"] ?? answer.result?["evidence_id"])?.content {
                    await store.setEvidence(id: command.id, evidenceId: evidence)
                }
                let decided = answer.result?["decisionVersion"] ?? answer.result?["decision_version"]
                if let version = decided?.content.flatMap({ Int($0) }) {
                    await store.setDecisionVersion(id: command.id, version: version)
                }
                if let next = missionStartFollowUp(command, answer)?.owned(by: command.accountId) {
                    // Written before the create is marked sent, under an id derived from it.
                    do {
                        try await store.insertIfAbsent(next)
                        result.followUps += 1
                        await store.markSent(id: command.id)
                        result.sent += 1
                    } catch {
                        result.deferred += 1
                        await store.markDeferred(id: command.id, error: error.localizedDescription)
                    }
                } else if command.followUpState != nil && command.commandType == "mission.create" {
                    result.refused += 1
                    await store.markRefused(
                        id: command.id,
                        reason: "The mission was created as a draft, but the server did not say which one or which "
                            + "revision it was, so it was not started. Start it from the mission list."
                    )
                } else {
                    await store.markSent(id: command.id)
                    result.sent += 1
                }
            } else if answer.retryable {
                result.deferred += 1
                await store.markDeferred(id: command.id, error: answer.problem?.detail ?? answer.problem?.title ?? "Not applied yet.")
            } else {
                result.refused += 1
                await store.markRefused(
                    id: command.id,
                    reason: refusalReason(command.commandType, answer.problem, versionSent: command.expectedVersion != nil)
                )
            }
        }
        return result
    }
}
