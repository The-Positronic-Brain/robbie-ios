import Foundation

/// What makes this phone this device. Durable: it survives a token expiring and a reboot.
public struct PairedSession: Codable, Sendable, Equatable {
    public var baseUrl: String
    public var organizationId: String
    public var deviceId: String

    public init(baseUrl: String, organizationId: String, deviceId: String) {
        self.baseUrl = baseUrl
        self.organizationId = organizationId
        self.deviceId = deviceId
    }
}

/// An hour-long bearer token, cached only so that every request does not cost a signature.
public struct CachedToken: Codable, Sendable, Equatable {
    public var value: String
    public var expiresAtEpochMs: Int64

    public init(value: String, expiresAtEpochMs: Int64) {
        self.value = value
        self.expiresAtEpochMs = expiresAtEpochMs
    }
}

public protocol SessionStore: Sendable {
    func load() -> PairedSession?
    func save(_ session: PairedSession) throws
    func token() -> CachedToken?
    func saveToken(_ token: CachedToken) throws
    /// Drop the cached token without unpairing.
    func clearToken()
    /// Unpair.
    func clear()
}

public final class InMemorySessionStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: PairedSession?
    private var cached: CachedToken?

    public init(session: PairedSession? = nil, token: CachedToken? = nil) {
        self.session = session
        self.cached = token
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public func load() -> PairedSession? { locked { session } }
    public func save(_ session: PairedSession) { locked { self.session = session } }
    public func token() -> CachedToken? { locked { cached } }
    public func saveToken(_ token: CachedToken) { locked { cached = token } }
    public func clearToken() { locked { cached = nil } }
    public func clear() { locked { session = nil; cached = nil } }
}

/// The three calls that carry no bearer token: the point of two of them is to obtain one.
public protocol DeviceAuthApi: Sendable {
    func enroll(_ body: EnrollDeviceBody) async throws -> DeviceSession
    func challenge(_ body: ChallengeBody) async throws -> Challenge
    func token(_ body: DeviceTokenBody) async throws -> DeviceSession
}

/// Pairing this phone, and keeping it signed in (spec §7.5).
public final class DeviceAuth: Sendable {

    /// Refresh a minute early rather than discovering expiry mid-upload.
    static let refreshMarginMs: Int64 = 60_000

    private let sessions: any SessionStore
    private let key: any SigningKey
    private let apiFor: @Sendable (String) throws -> any DeviceAuthApi
    private let now: @Sendable () -> Int64
    private let onRefused: @Sendable (PairedSession) async -> Void
    /// One refresh at a time: each challenge is single use.
    private let refreshing = AsyncLock()
    /// One pairing at a time: two would race for the key and the stored session.
    private let pairing = AsyncLock()

    /// `onRefused` hears that the server will not give this device a challenge any more: it
    /// was revoked (or never enrolled).
    public init(
        sessions: any SessionStore,
        key: any SigningKey,
        apiFor: @escaping @Sendable (String) throws -> any DeviceAuthApi,
        now: @escaping @Sendable () -> Int64 = { epochMillis(Date()) },
        onRefused: @escaping @Sendable (PairedSession) async -> Void = { _ in }
    ) {
        self.sessions = sessions
        self.key = key
        self.apiFor = apiFor
        self.now = now
        self.onRefused = onRefused
    }

    public var session: PairedSession? { sessions.load() }

    /**
     Redeem a pairing code. On failure nothing is stored. `beforeStoring` runs once the server
     has accepted the code and before anything says this phone is paired: what an earlier
     pairing left is removed there.
     */
    @discardableResult
    public func pair(
        baseUrl: String, code: String, deviceName: String,
        beforeStoring: @Sendable () async throws -> Void = {}
    ) async throws -> PairedSession {
        await pairing.lock()
        do {
            let session = try await enroll(baseUrl, code, deviceName, beforeStoring)
            await pairing.unlock()
            return session
        } catch {
            await pairing.unlock()
            throw error
        }
    }

    private func enroll(
        _ baseUrl: String, _ code: String, _ deviceName: String,
        _ beforeStoring: @Sendable () async throws -> Void
    ) async throws -> PairedSession {
        var normalized = baseUrl.trimmed
        while normalized.hasSuffix("/") { normalized.removeLast() }
        let api = try apiFor(normalized)
        let publicKey = try key.ensure()

        let enrolled = try await api.enroll(
            EnrollDeviceBody(code: code.trimmed, name: deviceName, publicKey: publicKey)
        )
        let session = PairedSession(
            baseUrl: normalized, organizationId: enrolled.organizationId, deviceId: enrolled.deviceId
        )
        try await beforeStoring()
        // No refresh of an earlier pairing may write its token beside the new session.
        await refreshing.lock()
        do {
            // Unpairing meanwhile discards the key the server has just been given.
            guard try key.publicKeyBase64() == publicKey else { throw NoDeviceKey() }
            sessions.clearToken()
            try sessions.save(session)
            try sessions.saveToken(token(from: enrolled))
            await refreshing.unlock()
        } catch {
            await refreshing.unlock()
            throw error
        }
        return session
    }

    private func usable() -> String? {
        guard let cached = sessions.token(), cached.expiresAtEpochMs > now() + Self.refreshMarginMs else { return nil }
        return cached.value
    }

    /// A usable access token, or nil when this phone is not paired. `force` answers a 401.
    public func token(force: Bool = false) async throws -> String? {
        guard let paired = sessions.load() else { return nil }
        if !force, let cached = usable() { return cached }

        await refreshing.lock()
        do {
            let value = try await refresh(paired, force: force)
            await refreshing.unlock()
            return value
        } catch {
            await refreshing.unlock()
            if let refused = error as? Refused {
                await onRefused(paired)
                throw refused.error
            }
            throw error
        }
    }

    private struct Refused: Error { let error: BrainError }

    private func refresh(_ paired: PairedSession, force: Bool) async throws -> String? {
        // Whoever held the lock may have just minted one.
        if !force, let cached = usable() { return cached }
        if sessions.load() != paired { return nil }

        let api = try apiFor(paired.baseUrl)
        let challenge: Challenge
        do {
            challenge = try await api.challenge(ChallengeBody(deviceId: paired.deviceId))
        } catch let error as BrainError where error.status == 401 {
            if sessions.load() == paired { throw Refused(error: error) }
            throw error
        }
        // The nonce string's own UTF-8 bytes, not the bytes it encodes.
        let signature = try key.sign(Data(challenge.nonce.utf8))
        let minted = try await api.token(
            DeviceTokenBody(deviceId: paired.deviceId, nonce: challenge.nonce, signature: signature)
        )
        // Paired again while the server was answering: this token is the previous person's.
        if sessions.load() != paired { return nil }
        try sessions.saveToken(token(from: minted))
        return minted.accessToken
    }

    /// Forget the pairing and the key. Revoking the device row is done from elsewhere.
    public func unpair() {
        sessions.clear()
        key.discard()
    }

    private func token(from session: DeviceSession) -> CachedToken {
        CachedToken(value: session.accessToken, expiresAtEpochMs: now() + session.expiresIn * 1000)
    }
}
