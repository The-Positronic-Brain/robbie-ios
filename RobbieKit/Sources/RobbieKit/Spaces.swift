import Foundation

/*
 Where things this phone captures go, and whose they are.

 A person has one private space (`personal`) and may belong to shared ones. Two rules hold
 everywhere: a capture names its destination when it is made and keeps it, and nothing that
 belongs to one account is shown or sent under another.
 */

/// Only these roles may write. An unknown role is treated as read-only.
private let writingRoles: Set<String> = ["owner", "editor", "contributor"]

extension Space {
    public var isWritable: Bool { writingRoles.contains(role) }
    public var isPersonal: Bool { kind == "personal" }
    /// What people read: a shared space is an organization under its own name, one's own is Personal.
    public var label: String { isPersonal ? "Personal" : name }
}

/// Stored as the graph's choice when the person looks at every organization at once.
public let graphAll = "all"

extension Array where Element == Space {
    /// Personal first, then the organizations from the oldest: the order of selectors and colours.
    public func inDisplayOrder() -> [Space] {
        sorted { a, b in
            if a.isPersonal != b.isPersonal { return a.isPersonal }
            let ta = parseInstant(a.createdAt) ?? .distantFuture
            let tb = parseInstant(b.createdAt) ?? .distantFuture
            return ta != tb ? ta < tb : a.id < b.id
        }
    }

    /// Which of `palette` colours an organization has. Nil for Personal, which is neutral.
    public func colourIndex(_ spaceId: String, palette: Int) -> Int? {
        let organizations = inDisplayOrder().filter { !$0.isPersonal }
        guard palette > 0, let at = organizations.firstIndex(where: { $0.id == spaceId }) else { return nil }
        return at % palette
    }

    public func writable() -> [Space] { filter(\.isWritable) }
}

/// Where a new mission starts: the one organization the list is filtered to, if it can be
/// written to; otherwise where recordings go.
public func newMissionSpace(_ spaces: [Space], filter: String?, destination: String?) -> String? {
    spaces.writable().contains { $0.id == filter } ? filter : destination
}

public func missionCreated(in space: Space?) -> String {
    space.map { "Mission created in \($0.label)." } ?? "Mission created."
}

/// The space the graph shows, or nil for all of them.
public func graphChoice(_ spaces: [Space], stored: String?) -> String? {
    if stored == graphAll && spaces.count > 1 { return nil }
    let ordered = spaces.inDisplayOrder()
    return (ordered.first { $0.id == stored } ?? ordered.first)?.id
}

/// The private space if it can be written, else the only space that can.
public func defaultDestination(_ spaces: [Space]) -> Space? {
    let open = spaces.writable()
    return open.first(where: \.isPersonal) ?? (open.count == 1 ? open[0] : nil)
}

/// The person's choice while it is still writable, else `defaultDestination`.
public func destinationFor(_ spaces: [Space], chosen: String?) -> Space? {
    spaces.writable().first { $0.id == chosen } ?? defaultDestination(spaces)
}

/// Named whenever there is something to pick, or the only place is one other people read.
public func offersDestinationChoice(_ spaces: [Space]) -> Bool {
    let open = spaces.writable()
    return open.count >= 2 || (open.count == 1 && !open[0].isPersonal)
}

/// Space labels and the view filter appear once a second space exists.
public func showsSpaces(_ spaces: [Space]) -> Bool { spaces.count >= 2 }

/// Whether a row in `spaceId` is shown under `filter`; nil is "All".
public func inView(_ spaceId: String?, filter: String?) -> Bool { filter == nil || spaceId == filter }

extension BeliefGraph {
    /// The graph narrowed to some spaces: their points, and the lines between two of them.
    public func inSpaces(_ keep: (String) -> Bool) -> BeliefGraph {
        let kept = nodes.filter { keep($0.spaceId) }
        let ids = Set(kept.map(\.id))
        return BeliefGraph(
            nodes: kept, edges: edges.filter { ids.contains($0.source) && ids.contains($0.target) },
            truncated: truncated
        )
    }
}

/**
 Who a capture belongs to and where it goes, fixed at the moment it starts. An empty `spaceId`
 is "not decided": kept on the phone and not sent. `accountId` is `device:<id>` until the server
 has said whose pairing this is.
 */
public struct CaptureTarget: Sendable, Equatable {
    public var accountId: String?
    public var spaceId: String
    public var missionId: String?

    public init(accountId: String?, spaceId: String, missionId: String? = nil) {
        self.accountId = accountId
        self.spaceId = spaceId
        self.missionId = missionId
    }
}

private let deviceOwnerPrefix = "device:"

public func deviceOwner(_ deviceId: String) -> String { deviceOwnerPrefix + deviceId }

/// True for a row whose owner is a pairing and not (yet) an account.
public func isUnresolvedOwner(_ owner: String?) -> Bool {
    owner?.hasPrefix(deviceOwnerPrefix) ?? true
}

public struct AccountData: Codable, Sendable, Equatable {
    public var spaces: [Space]
    /// The destination the person picked; nil means the default.
    public var destination: String?
    /// The space the lists are narrowed to; nil means all of them.
    public var viewFilter: String?
    /// What the graph showed last: a space id, `graphAll`, or nil before the first choice.
    public var graphSpace: String?

    public init(spaces: [Space] = [], destination: String? = nil, viewFilter: String? = nil, graphSpace: String? = nil) {
        self.spaces = spaces
        self.destination = destination
        self.viewFilter = viewFilter
        self.graphSpace = graphSpace
    }
}

public struct AccountBook: Codable, Sendable, Equatable {
    /// The signed-in account, nil while unpaired or not yet asked.
    public var current: String?
    public var accounts: [String: AccountData] = [:]
    /// The device of a pairing older than this book; rows with no owner belong to it.
    public var legacyDevice: String?
    public var legacyCache = false
    /// Whose content the cache holds.
    public var cacheOwner: String?
    /// Moves whenever who is signed in, or what they can see, changes.
    public var version: Int64 = 0

    public init() {}

    public var data: AccountData { current.flatMap { accounts[$0] } ?? AccountData() }
    public var spaces: [Space] { data.spaces }
    public var destination: Space? { destinationFor(data.spaces, chosen: data.destination) }
    public var viewFilter: String? {
        data.viewFilter.flatMap { filter in data.spaces.contains { $0.id == filter } ? filter : nil }
    }

    /// Whether cached content may be shown to the pairing `deviceId`: only to its owner.
    public func mayReadCache(_ deviceId: String?) -> Bool {
        guard let deviceId else { return false }
        if current != nil { return cacheOwner == current }
        return legacyCache && deviceId == legacyDevice
    }

    private func deviceBehind(_ owner: String?) -> String? {
        guard let owner else { return legacyDevice }
        return owner.hasPrefix(deviceOwnerPrefix) ? String(owner.dropFirst(deviceOwnerPrefix.count)) : owner
    }

    /// Whether a queued row is this person's to see.
    public func showsRow(_ owner: String?, deviceId: String?) -> Bool {
        guard let deviceId else { return false }
        if current != nil { return owner == current }
        return isUnresolvedOwner(owner) && deviceBehind(owner) == deviceId
    }

    /// A row from a pairing that cannot be matched to whoever is here: counted, never shown.
    public func isUnclaimed(_ owner: String?, deviceId: String?) -> Bool {
        isUnresolvedOwner(owner) && !showsRow(owner, deviceId: deviceId)
    }

    /// The pairings, other than `deviceId`, whose owner would have to be proven.
    public func unprovenDevices(_ owners: [String?], deviceId: String?) -> Set<String> {
        var devices = Set(owners.filter(isUnresolvedOwner).compactMap(deviceBehind))
        if let deviceId { devices.remove(deviceId) }
        return devices
    }

    public func provenOwner(_ owner: String?, devices: Set<String>) -> Bool {
        guard isUnresolvedOwner(owner), let device = deviceBehind(owner) else { return false }
        return devices.contains(device)
    }
}

/**
 The account book, persisted as one document. No credential is in it: ids, space names, and a few
 choices per account. Thread safe; every write is on disk when the call returns.
 */
public final class AccountStore: @unchecked Sendable {

    private enum Stored {
        case absent
        /// There, but not to be read now, or damaged and not yet set aside: hands off.
        case unreadable
        /// Set aside; what it said is lost.
        case damaged
        case book(AccountBook)
    }

    private let lock = NSRecursiveLock()
    private let load: () -> Stored
    private let write: (Data) -> Void
    private var value = AccountBook()
    private var readable = false
    /// Asked while the book could not be read, and owed to it once it can.
    private var signOutOwed = false
    private var forgetOwed = false
    private var watchers = Watchers<AccountBook>()
    /// In memory only: no request outlives the process that started it.
    private var syncsBegun: Int64 = 0
    private var syncApplied: Int64 = 0

    public init(
        read: () -> Data?,
        write: @escaping (Data) -> Void,
        pairedBeforeFirstRun: () -> String? = { nil }
    ) {
        let found = read().map { data in
            (try? JSONDecoder().decode(AccountBook.self, from: data)).map(Stored.book) ?? .damaged
        } ?? .absent
        self.load = { found }
        self.write = write
        start(found, pairedBeforeFirstRun)
    }

    /// A file that cannot be read is left alone and tried again; a damaged one is set aside.
    public init(file: URL, pairedBeforeFirstRun: () -> String? = { nil }) {
        StoreFile.prepare(file.deletingLastPathComponent())
        let load: () -> Stored = {
            guard FileManager.default.fileExists(atPath: file.path) else { return .absent }
            guard let data = try? Data(contentsOf: file) else { return .unreadable }
            if let book = try? JSONDecoder().decode(AccountBook.self, from: data) { return .book(book) }
            return StoreFile.setAside(data, of: file) ? .damaged : .unreadable
        }
        self.load = load
        self.write = { try? StoreFile.write($0, to: file) }
        start(load(), pairedBeforeFirstRun)
    }

    private func start(_ found: Stored, _ pairedBeforeFirstRun: () -> String?) {
        switch found {
        case .absent:
            var book = AccountBook()
            book.legacyDevice = pairedBeforeFirstRun()
            book.legacyCache = book.legacyDevice != nil
            readable = true
            put(book)
        case .unreadable:
            break
        case .damaged:
            readable = true
            put(Self.afterDamage)
        case .book(let book):
            readable = true
            value = book
        }
    }

    /// Nothing is assumed about who came before: rows with no proven owner wait for the person,
    /// and a cache of nobody known is emptied at the next sign in.
    private static var afterDamage: AccountBook {
        var book = AccountBook()
        book.cacheOwner = ""
        return book
    }

    /// Reads the book if it could not be read before. Call with the lock held.
    private func open() {
        if readable { return }
        var book: AccountBook
        switch load() {
        case .unreadable: return
        case .absent: book = AccountBook()
        case .damaged: book = Self.afterDamage
        case .book(let stored): book = stored
        }
        readable = true
        if signOutOwed {
            book.current = nil
            book.legacyCache = false
        }
        if forgetOwed {
            book.cacheOwner = nil
            book.legacyCache = false
        }
        // Whatever was seen while it was closed is out of date.
        book.version += 1
        put(book)
    }

    /// False while the file cannot be read: nothing is known about who is signed in.
    var isReadable: Bool {
        locked {
            open()
            return readable
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public var book: AccountBook {
        locked {
            open()
            return value
        }
    }
    public var current: String? { book.current }
    public var version: Int64 { book.version }

    public func changes() -> AsyncStream<AccountBook> {
        locked {
            open()
            return watchers.stream(value) { [weak self] token in
                guard let self else { return }
                self.locked { self.watchers.remove(token) }
            }
        }
    }

    /// Taken before asking `/v1/me`, so that a slow answer cannot undo a newer one.
    public func beginSync() -> Int64 {
        locked {
            syncsBegun += 1
            return syncsBegun
        }
    }

    /// True when an answer to a request begun at `sync` is older than one already applied.
    public func isSuperseded(_ sync: Int64) -> Bool { locked { sync < syncApplied } }

    private func put(_ next: AccountBook) {
        if !readable { return }
        if let data = try? JSONEncoder().encode(next) { write(data) }
        value = next
        watchers.send(next)
    }

    /**
     Record what `/v1/me` said. Returns nil, changing nothing, when `stillCurrent` says the
     pairing that asked has ended or a newer request has already been applied; otherwise the
     ids this account could read before and cannot now.
     */
    @discardableResult
    public func signIn(
        _ accountId: String, _ spaces: [Space], sync: Int64? = nil, stillCurrent: () -> Bool = { true }
    ) -> Set<String>? {
        locked {
            open()
            let sync = sync ?? beginSync()
            if !readable || !stillCurrent() || isSuperseded(sync) { return nil }
            syncApplied = sync
            var book = value
            let before = book.accounts[accountId] ?? AccountData()
            let writable = Set(spaces.writable().map(\.id))
            if accountId != book.current || spaces != before.spaces { book.version += 1 }
            book.current = accountId
            book.cacheOwner = accountId
            book.accounts[accountId] = AccountData(
                spaces: spaces,
                // Forgotten, not merely skipped: access that comes back later must not silently
                // move captures to a shared space again.
                destination: before.destination.flatMap { writable.contains($0) ? $0 : nil },
                viewFilter: before.viewFilter.flatMap { f in spaces.contains { $0.id == f } ? f : nil },
                graphSpace: before.graphSpace.flatMap { g in g == graphAll || spaces.contains { $0.id == g } ? g : nil }
            )
            put(book)
            return Set(before.spaces.map(\.id)).subtracting(spaces.map(\.id))
        }
    }

    public func signOut() {
        locked {
            open()
            if !readable { signOutOwed = true }
            var book = value
            book.current = nil
            book.legacyCache = false
            book.version += 1
            put(book)
        }
    }

    /// The cache has been emptied: it is nobody's.
    public func forgetCache() {
        locked {
            open()
            if !readable { forgetOwed = true }
            var book = value
            book.cacheOwner = nil
            book.legacyCache = false
            put(book)
        }
    }

    public func chooseDestination(_ spaceId: String) {
        update { data in
            if data.spaces.writable().contains(where: { $0.id == spaceId }) { data.destination = spaceId }
        }
    }

    public func chooseViewFilter(_ spaceId: String?) { update { $0.viewFilter = spaceId } }

    /// Nil is all of them.
    public func chooseGraphSpace(_ spaceId: String?) { update { $0.graphSpace = spaceId ?? graphAll } }

    private func update(_ change: (inout AccountData) -> Void) {
        locked {
            open()
            var book = value
            guard let id = book.current else { return }
            var data = book.data
            change(&data)
            book.accounts[id] = data
            put(book)
        }
    }

    /// The target of a capture starting now. Nil when nothing may be written; an empty space
    /// when the person has to choose.
    public func captureTarget(_ deviceId: String?) -> CaptureTarget? {
        let book = self.book
        guard let account = book.current else {
            return deviceId.map { CaptureTarget(accountId: deviceOwner($0), spaceId: "") }
        }
        if book.spaces.writable().isEmpty { return nil }
        return CaptureTarget(accountId: account, spaceId: book.destination?.id ?? "")
    }

    /// For a capture made from a mission: its own space, or nowhere. Never the picker's.
    public func missionTarget(_ missionId: String, spaceId: String) -> CaptureTarget? {
        let book = self.book
        guard let account = book.current, book.spaces.writable().contains(where: { $0.id == spaceId }) else { return nil }
        return CaptureTarget(accountId: account, spaceId: spaceId, missionId: missionId)
    }

    /// Where a new mission goes: the space its form shows, or nowhere if that one cannot be
    /// written to. A form that shows none is treated as a capture.
    public func newMissionTarget(_ spaceId: String?, deviceId: String?) -> CaptureTarget? {
        guard let spaceId else { return captureTarget(deviceId) }
        let book = self.book
        guard let account = book.current, book.spaces.writable().contains(where: { $0.id == spaceId }) else { return nil }
        return CaptureTarget(accountId: account, spaceId: spaceId)
    }

    /// The target for something the signed-in person says is theirs: the private space, or
    /// nowhere yet. A shared space is never picked for the person.
    public func claimTarget() -> CaptureTarget? {
        let book = self.book
        guard let account = book.current else { return nil }
        let personal = book.spaces.writable().first(where: \.isPersonal)?.id ?? ""
        return CaptureTarget(accountId: account, spaceId: personal)
    }
}

/**
 An unsent item from an earlier pairing that cannot be proven to be anyone's. When and what
 kind, never its content. `command` is nil for a recording; `claimable` is false when it was
 meant for a space the signed-in person cannot write.
 */
public struct Stray: Sendable, Identifiable, Equatable {
    public var id: String
    public var command: String?
    public var atEpochMs: Int64
    public var claimable: Bool
}

/**
 Brings what this phone holds into line with what the account may see now. Content of a space
 that is gone leaves the phone; work queued for a space that cannot be written is marked refused,
 with the reason. Nothing is ever moved to another space.
 */
public final class AccountSync: Sendable {
    private let accounts: AccountStore
    private let outbox: OutboxStore
    private let commands: CommandStore
    private let cache: NoteCache
    /// An older answer must not finish writing after a newer one.
    private let applying = AsyncLock()

    public init(accounts: AccountStore, outbox: OutboxStore, commands: CommandStore, cache: NoteCache) {
        self.accounts = accounts
        self.outbox = outbox
        self.commands = commands
        self.cache = cache
    }

    /**
     Spaces lost since the last time, or nil when the answer arrived too late to use.
     `ownedDevices` are this account's earlier devices as the server lists them, which proves
     that rows from an earlier pairing are theirs; see `needsDeviceProof`.
     */
    @discardableResult
    public func apply(
        _ me: MeResponse, ownedDevices: Set<String> = [], sync: Int64? = nil,
        stillCurrent: @Sendable () -> Bool = { true }
    ) async -> Set<String>? {
        let sync = sync ?? accounts.beginSync()
        await applying.lock()
        let lost = await applyLocked(me, ownedDevices, sync, stillCurrent)
        await applying.unlock()
        return lost
    }

    private func applyLocked(
        _ me: MeResponse, _ ownedDevices: Set<String>, _ sync: Int64, _ stillCurrent: @Sendable () -> Bool
    ) async -> Set<String>? {
        if !stillCurrent() || accounts.isSuperseded(sync) { return nil }
        let account = me.user.id
        if let owner = accounts.book.cacheOwner, owner != account { await cache.clear() }
        let known = accounts.book.accounts[account]?.spaces ?? []
        guard let lost = accounts.signIn(account, me.spaces, sync: sync, stillCurrent: stillCurrent) else { return nil }

        let book = accounts.book
        let readable = Set(me.spaces.map(\.id))
        let writable = Set(me.spaces.writable().map(\.id))
        let personal = me.spaces.first(where: \.isPersonal)?.id
        // What was never given a destination goes to the private space or waits for a choice.
        let fallback = personal.flatMap { writable.contains($0) ? $0 : nil }
        let names = Dictionary((known + me.spaces).map { ($0.id, $0.label) }, uniquingKeysWith: { _, last in last })
        var proven = ownedDevices
        if let device = me.deviceId { proven.insert(device) }

        // The same pairing, or a device the server says is this person's; a private space has
        // only one person who could have written for it.
        func claims(_ rowOwner: String?, _ spaceId: String) -> Bool {
            book.provenOwner(rowOwner, devices: proven) || (isUnresolvedOwner(rowOwner) && spaceId == personal)
        }
        func refusal(_ spaceId: String) -> String {
            if readable.contains(spaceId) { return "Not sent: you can now only read \(names[spaceId] ?? "it")." }
            if spaceId.isEmpty { return "Not sent: there is nowhere you can save to." }
            return "Not sent: you no longer have access to \(names[spaceId] ?? "the organization it was for")."
        }
        // An empty space waits for a choice, unless there is nowhere it could be sent at all.
        func unsendable(_ spaceId: String) -> Bool {
            spaceId.isEmpty ? writable.isEmpty : !writable.contains(spaceId)
        }

        for note in await outbox.all() {
            var space = note.spaceId
            if claims(note.accountId, space) {
                await outbox.claim(id: note.id, accountId: account)
                if space.isEmpty, let fallback {
                    await outbox.setSpace(id: note.id, spaceId: fallback)
                    space = fallback
                }
            } else if note.accountId != account {
                continue
            }
            switch note.state {
            case .pending, .sending:
                if unsendable(space) { await outbox.markFailure(id: note.id, state: .refused, error: refusal(space)) }
            case .sent:
                if !readable.contains(space) { await outbox.clearTitle(id: note.id) }
            case .refused:
                break
            }
        }

        for command in await commands.all() {
            var space = command.spaceId
            if claims(command.accountId, space) {
                await commands.claim(id: command.id, accountId: account)
                if space.isEmpty, let fallback {
                    await commands.setSpace(id: command.id, spaceId: fallback)
                    space = fallback
                }
            } else if command.accountId != account {
                continue
            }
            switch command.state {
            case .pending:
                if unsendable(space) { await commands.markRefused(id: command.id, reason: refusal(space)) }
            case .sent:
                // A sent command still holds its text; it goes with the space.
                if !readable.contains(space) { await commands.delete(id: command.id) }
            case .refused:
                break
            }
        }

        await cache.keepOnly(readable)
        return lost
    }

    /// What `deviceId` holds that nobody can be proven to own, oldest first.
    public func strays(_ notes: [OutboxNote], _ queued: [PendingCommand], deviceId: String?) -> [Stray] {
        let book = accounts.book
        guard book.current != nil, let deviceId else { return [] }
        func claimable(_ spaceId: String) -> Bool { spaceId.isEmpty || mayChoose(spaceId) }
        let recordings = notes
            .filter { $0.state != .sent && book.isUnclaimed($0.accountId, deviceId: deviceId) }
            .map { Stray(id: $0.id, command: nil, atEpochMs: $0.recordedAtEpochMs, claimable: claimable($0.spaceId)) }
        let decisions = queued
            .filter { $0.state != .sent && book.isUnclaimed($0.accountId, deviceId: deviceId) }
            .map { Stray(id: $0.id, command: $0.commandType, atEpochMs: $0.issuedAtMs, claimable: claimable($0.spaceId)) }
        return (recordings + decisions).sorted { $0.atEpochMs < $1.atEpochMs }
    }

    /// "This is mine", said by the person. Never called on its own.
    @discardableResult
    public func claimStray(_ id: String, deviceId: String?) async -> Bool {
        guard let account = accounts.current else { return false }
        let notes = await outbox.all()
        let queued = await commands.all()
        guard let stray = strays(notes, queued, deviceId: deviceId).first(where: { $0.id == id && $0.claimable })
        else { return false }
        let personal = accounts.claimTarget()?.spaceId ?? ""
        if stray.command == nil {
            await outbox.claim(id: id, accountId: account)
            if !personal.isEmpty, notes.first(where: { $0.id == id })?.spaceId.isEmpty == true {
                await outbox.setSpace(id: id, spaceId: personal)
            }
        } else {
            await commands.claim(id: id, accountId: account)
            if !personal.isEmpty, queued.first(where: { $0.id == id })?.spaceId.isEmpty == true {
                await commands.setSpace(id: id, spaceId: personal)
            }
        }
        return true
    }

    /// Deletes a stray and its audio.
    @discardableResult
    public func discardStray(_ id: String, deviceId: String?) async -> Bool {
        let notes = await outbox.all()
        let queued = await commands.all()
        guard let stray = strays(notes, queued, deviceId: deviceId).first(where: { $0.id == id }) else { return false }
        if stray.command == nil {
            await outbox.discard(id: id)
        } else {
            await commands.delete(id: id)
        }
        return true
    }

    /// Whether the device list is worth asking for: rows exist from a pairing other than this.
    public func needsDeviceProof(_ me: MeResponse) async -> Bool {
        let owners = await outbox.all().map(\.accountId) + commands.all().map(\.accountId)
        return !accounts.book.unprovenDevices(owners, deviceId: me.deviceId).isEmpty
    }

    private func mayChoose(_ spaceId: String) -> Bool {
        accounts.book.spaces.writable().contains { $0.id == spaceId }
    }

    /// Files a recording that was waiting for a destination. Only its owner, only once.
    @discardableResult
    public func chooseForRecording(_ id: String, spaceId: String) async -> Bool {
        if !mayChoose(spaceId) { return false }
        let account = accounts.current
        guard let row = await outbox.all().first(where: {
            $0.id == id && $0.spaceId.isEmpty && $0.accountId == account && $0.state == .pending
        }) else { return false }
        await outbox.setSpace(id: row.id, spaceId: spaceId)
        return true
    }

    /// The same, for a typed note or a mission.
    @discardableResult
    public func chooseForCommand(_ id: String, spaceId: String) async -> Bool {
        if !mayChoose(spaceId) { return false }
        let account = accounts.current
        guard let row = await commands.all().first(where: {
            $0.id == id && $0.spaceId.isEmpty && $0.accountId == account && $0.state == .pending
        }) else { return false }
        await commands.setSpace(id: row.id, spaceId: spaceId)
        return true
    }
}
