import Foundation

/// What only the app can do. Every method is safe to call from anywhere.
public protocol PlatformHooks: Sendable {
    /// False when it was not shown, for example without permission.
    func post(_ notification: NotificationPresentation) async -> Bool
    func cancelAllNotifications()
    /// Audio downloaded for replay.
    func deletePlaybackFiles()
    func deletePlaybackFile(evidenceId: String)
    /// Something is waiting to be sent: drain when there is a network.
    func scheduleUpload()
    func scheduleInboxPoll()
    func cancelInboxPoll()
}

public struct NoPlatformHooks: PlatformHooks {
    public init() {}
    public func post(_ notification: NotificationPresentation) async -> Bool { false }
    public func cancelAllNotifications() {}
    public func deletePlaybackFiles() {}
    public func deletePlaybackFile(evidenceId: String) {}
    public func scheduleUpload() {}
    public func scheduleInboxPoll() {}
    public func cancelInboxPoll() {}
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int64 = 0

    var value: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        defer { lock.unlock() }
        count += 1
    }

    func set(_ value: Int64) {
        lock.lock()
        defer { lock.unlock() }
        count = value
    }
}

private final class Relay<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var held: (@Sendable (Value) async -> Void)?

    var handler: (@Sendable (Value) async -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }
}

/**
 Everything the app is made of, wired once: Android's `RobbieApp`, `UploadWorker` and
 `InboxWorker`. Background tasks use it without any screen.
 */
public final class AppCore: Sendable {

    public struct Membership: Sendable, Equatable {
        public var spaceIds: [String]
        public var version: Int64
    }

    public static let revokedNotice = "This phone was removed from the server. Pair it again."

    public let recordingsDirectory: URL
    public let outbox: OutboxStore
    public let commands: CommandStore
    public let accounts: AccountStore
    public let cache: NoteCache
    public let accountSync: AccountSync
    public let recordings: FinishedRecordings
    public let sessions: any SessionStore
    public let deviceAuth: DeviceAuth
    public let hooks: any PlatformHooks
    public let fence: CacheFence
    private let generation = Counter()
    private let transport: HTTPTransport?
    private let refusals = Relay<PairedSession>()
    private let revocations = Relay<Void>()
    private let draining = AsyncLock()
    private let noticeFile: URL
    private let noticeRevoked: URL

    /// `directory` holds everything; the first iOS app already kept `recordings` under Application
    /// Support, so pass that directory.
    public init(
        directory: URL,
        sessions: any SessionStore,
        key: any SigningKey,
        hooks: any PlatformHooks = NoPlatformHooks(),
        transport: HTTPTransport? = nil,
        durationOf: @escaping @Sendable (URL) async -> Int64? = { _ in nil }
    ) {
        let recordingsDirectory = directory.appendingPathComponent("recordings", isDirectory: true)
        let state = directory.appendingPathComponent("robbie", isDirectory: true)
        let book = state.appendingPathComponent("accounts.json")
        // The Keychain outlives a deleted app; its pairing must not.
        if !FileManager.default.fileExists(atPath: book.path) {
            sessions.clear()
            key.discard()
        }
        let outbox = OutboxStore(directory: recordingsDirectory)
        let commands = CommandStore(directory: recordingsDirectory)
        let accounts = AccountStore(file: book)
        let cache = NoteCache(
            file: state.appendingPathComponent("cache.json"),
            readable: { accounts.book.mayReadCache(sessions.load()?.deviceId) },
            visible: {
                let now = accounts.book
                return now.current == nil ? nil : Set(now.spaces.map(\.id))
            }
        )
        let generation = self.generation
        let refusals = self.refusals
        self.recordingsDirectory = recordingsDirectory
        self.outbox = outbox
        self.commands = commands
        self.accounts = accounts
        self.cache = cache
        self.sessions = sessions
        self.hooks = hooks
        self.transport = transport
        self.noticeFile = state.appendingPathComponent("interrupted.txt")
        self.accountSync = AccountSync(accounts: accounts, outbox: outbox, commands: commands, cache: cache)
        self.recordings = FinishedRecordings(
            store: outbox, spacesOf: { accounts.book.accounts[$0]?.spaces }, durationOf: durationOf
        )
        self.deviceAuth = DeviceAuth(
            sessions: sessions,
            key: key,
            apiFor: { try HttpDeviceAuthApi(baseURL: $0, transport: transport) },
            onRefused: { await refusals.handler?($0) }
        )
        self.fence = CacheFence(pairing: { generation.value }, membership: { accounts.version })
        self.noticeRevoked = state.appendingPathComponent("revoked.txt")
        // With or without a screen: a revoked phone leaves, and keeps what it has not sent.
        refusals.handler = { [weak self] paired in
            guard let self, self.sessions.load() == paired else { return }
            await self.unpair()
            try? StoreFile.write(Data(Self.revokedNotice.utf8), to: self.noticeRevoked)
            await self.revocations.handler?(())
        }
    }

    #if canImport(Security) && canImport(CryptoKit)
    public static func onDevice(
        directory: URL,
        hooks: any PlatformHooks,
        durationOf: @escaping @Sendable (URL) async -> Int64?
    ) -> AppCore {
        KeychainSessionStore.dropLegacySession()
        return AppCore(
            directory: directory, sessions: KeychainSessionStore(), key: DeviceKey(), hooks: hooks,
            durationOf: durationOf
        )
    }
    #endif

    // MARK: Pairing

    /// Moves every time the pairing ends: an answer asked before it must not be used after.
    public var pairing: Int64 { generation.value }
    public var session: PairedSession? { sessions.load() }

    /// Called after the server refused this device and the phone has unpaired itself.
    public func onRevoked(_ handler: @escaping @Sendable () async -> Void) {
        revocations.handler = { _ in await handler() }
    }

    /// Why the pairing screen is showing, until the next pairing.
    public var revokedNotice: String? { try? String(contentsOf: noticeRevoked, encoding: .utf8) }
    public func clearRevokedNotice() { try? FileManager.default.removeItem(at: noticeRevoked) }

    public func invalidatePairing() {
        generation.increment()
        accounts.signOut()
    }

    public func clearPairingCache() async {
        await fence.locked { [cache, accounts] in
            await cache.clear()
            accounts.forgetCache()
        }
    }

    /// What an earlier pairing left, removed before a new one is stored.
    public func forgetPreviousPairing() async {
        invalidatePairing()
        await clearPairingCache()
        hooks.cancelAllNotifications()
        hooks.deletePlaybackFiles()
    }

    /// Leaves the server. Unsent recordings and decisions stay on the phone.
    public func unpair() async {
        invalidatePairing()
        deviceAuth.unpair()
        hooks.cancelInboxPoll()
        hooks.cancelAllNotifications()
        hooks.deletePlaybackFiles()
        let sent = await commands.all().filter { $0.state == .sent }
        await clearPairingCache()
        for command in sent { await commands.delete(id: command.id) }
    }

    /// A client bound to this pairing and its server, or nil when not paired. A request still
    /// running after the phone changes hands fails as a network error, so it is retried and never
    /// refused.
    public func client() -> BrainClient? {
        let started = pairing
        guard let session = sessions.load() else { return nil }
        let auth = deviceAuth, generation = generation, sessions = sessions
        let check: @Sendable () throws -> Void = {
            // The session too: a new one is stored before anyone can say the old one ended,
            // and its token must never reach the old server.
            if started != generation.value || sessions.load() != session {
                throw BrainError(ProblemDetails(title: "Not paired", status: 0, detail: "This phone was paired again."))
            }
        }
        return try? BrainClient(
            baseURL: session.baseUrl,
            organizationId: session.organizationId,
            accessToken: { force in
                try check()
                let token = try await auth.token(force: force)
                try check()
                return token
            },
            transport: transport
        )
    }

    private func sendingClient() -> BrainClient? { accounts.current == nil ? nil : client() }

    public var uploader: Uploader {
        Uploader(store: outbox, accountFor: { [accounts] in accounts.current }, clientFor: { [self] in sendingClient() })
    }

    public var commandSender: CommandSender {
        CommandSender(store: commands, accountFor: { [accounts] in accounts.current }, clientFor: { [self] in sendingClient() })
    }

    // MARK: Membership

    /// Asks who this is and applies it. Nil when the answer arrived too late to use.
    public func syncAccount(_ started: Int64, _ client: BrainClient) async throws -> Membership? {
        let sync = accounts.beginSync()
        let me = try await client.me()
        var devices: Set<String> = []
        if await accountSync.needsDeviceProof(me) {
            devices = Set((try? await client.devices().items.map(\.id)) ?? [])
        }
        await fence.locked { [self, devices] in
            guard fence.holds(started) else { return }
            let lost = await accountSync.apply(me, ownedDevices: devices, sync: sync, stillCurrent: { started == pairing })
            if lost?.isEmpty == false {
                // Titles already on the lock screen, and audio kept for replay, go too.
                hooks.cancelAllNotifications()
                hooks.deletePlaybackFiles()
            }
        }
        guard started == pairing, accounts.isReadable else { return nil }
        return Membership(spaceIds: accounts.book.spaces.map(\.id), version: accounts.version)
    }

    public func holds(_ started: Int64, _ version: Int64? = nil) -> Bool { fence.holds(started, version) }

    public func cacheIfCurrent(_ started: Int64, _ version: Int64? = nil, _ write: @Sendable () async -> Void) async {
        await fence.write(started, version, write)
    }

    // MARK: Background work

    /// Sends what is waiting. True when something should be tried again later.
    @discardableResult
    public func drainOutbox() async -> (uploads: Uploader.Result, commands: CommandSender.Result) {
        await draining.lock()
        let uploads = await uploader.drain()
        let decisions = await commandSender.drain()
        await draining.unlock()
        return (uploads, decisions)
    }

    /// The upload task: membership first, then the queues. True when something is still waiting
    /// for a better network.
    public func uploadPass() async -> Bool {
        let started = pairing
        guard let client = client() else { return false }
        _ = try? await syncAccount(started, client)
        let result = await drainOutbox()
        return result.uploads.deferred + result.commands.deferred > 0
    }

    /// One look at the inbox, posting what has not been shown yet. Failures wait for the next one.
    public func pollInbox() async {
        let started = pairing
        guard let client = client() else { return }
        do {
            // First, so access taken away is applied even while the app is closed.
            guard let version = try await syncAccount(started, client)?.version else { return }
            let visible = Set(accounts.book.spaces.map(\.id))
            let mine: @Sendable ([BrainNotification]) -> [BrainNotification] = {
                $0.filter { $0.spaceId.map(visible.contains) ?? true }
            }
            let all = try await client.notifications(all: true)
            await cacheIfCurrent(started, version) { [cache] in await cache.putNotifications(mine(all.items)) }
            if !holds(started, version) { return }
            let undelivered = try await client.notifications(undelivered: true)
            await cacheIfCurrent(started, version) { [self] in
                var posted: [String] = []
                for notification in await cache.notPostedYet(mine(undelivered.items)) {
                    guard started == pairing, let shown = presentation(notification) else { continue }
                    if await hooks.post(shown) { posted.append(notification.id) }
                }
                // Only what was actually shown.
                if !posted.isEmpty && started == pairing { await cache.markPosted(posted) }
            }
        } catch {
            return
        }
    }

    // MARK: Interrupted recordings

    /// The words waiting to be told, until acknowledged.
    public var interruptedNotice: String? { try? String(contentsOf: noticeFile, encoding: .utf8) }

    public func noteInterrupted(kept: Bool) {
        let words = kept
            ? "A recording was interrupted. What was captured up to then is kept."
            : "A recording was interrupted and could not be kept."
        try? StoreFile.write(Data(words.utf8), to: noticeFile)
    }

    public func acknowledgeInterrupted() {
        try? FileManager.default.removeItem(at: noticeFile)
    }

    /// Run once at launch: files what a process that died left behind.
    public func recoverRecordings() async {
        let filed = await recordings.recover(recordingsDirectory) { [self] kept in noteInterrupted(kept: kept) }
        if filed > 0 { hooks.scheduleUpload() }
    }

    public func newRecordingFile() -> URL {
        StoreFile.prepare(recordingsDirectory)
        return recordingsDirectory.appendingPathComponent("\(UUID().uuidString.lowercased()).m4a")
    }
}
