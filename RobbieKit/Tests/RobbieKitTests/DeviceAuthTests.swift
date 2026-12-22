import Crypto
import XCTest
@testable import RobbieKit

private final class FakeKey: SigningKey, @unchecked Sendable {
    var generated = 0
    var discarded = 0
    func ensure() -> String { generated += 1; return "PUBLIC-KEY" }
    func publicKeyBase64() -> String { "PUBLIC-KEY" }
    func sign(_ message: Data) -> String { "SIGNED(\(String(decoding: message, as: UTF8.self)))" }
    func discard() { discarded += 1 }
}

private actor FakeAuthApi: DeviceAuthApi {
    var enrollFails: BrainError?
    var challengeFails: BrainError?
    var nonce = "NONCE-1"
    private(set) var lastEnrollment: EnrollDeviceBody?
    private(set) var challenges = 0
    private(set) var tokens = 0
    private(set) var lastSignature: String?
    private var beforeAnswering: (@Sendable () -> Void)?
    private var enrolling = 0
    private(set) var mostEnrollingAtOnce = 0
    private var whileEnrolling: (@Sendable () -> Void)?

    func duringEnrollment(_ body: @escaping @Sendable () -> Void) { whileEnrolling = body }

    func set(enrollFails: BrainError? = nil, challengeFails: BrainError? = nil, nonce: String = "NONCE-1") {
        self.enrollFails = enrollFails
        self.challengeFails = challengeFails
        self.nonce = nonce
    }

    func during(_ body: @escaping @Sendable () -> Void) { beforeAnswering = body }

    func enroll(_ body: EnrollDeviceBody) async throws -> DeviceSession {
        lastEnrollment = body
        enrolling += 1
        mostEnrollingAtOnce = max(mostEnrollingAtOnce, enrolling)
        try? await Task.sleep(nanoseconds: 20_000_000)
        enrolling -= 1
        whileEnrolling?()
        if let enrollFails { throw enrollFails }
        return DeviceSession(deviceId: "device-1", organizationId: "org-1", accessToken: "token-from-enroll", expiresIn: 3600)
    }

    func challenge(_ body: ChallengeBody) throws -> Challenge {
        challenges += 1
        if let challengeFails { throw challengeFails }
        return Challenge(nonce: nonce, expiresIn: 120)
    }

    func token(_ body: DeviceTokenBody) async -> DeviceSession {
        tokens += 1
        lastSignature = body.signature
        try? await Task.sleep(nanoseconds: 20_000_000)
        beforeAnswering?()
        return DeviceSession(deviceId: body.deviceId, organizationId: "org-1", accessToken: "token-\(tokens)", expiresIn: 3600)
    }
}

private final class SpyStore: SessionStore, @unchecked Sendable {
    private let held: InMemorySessionStore
    let tokenAtSave = Box<[String?]>([])
    init(_ held: InMemorySessionStore) { self.held = held }
    func load() -> PairedSession? { held.load() }
    func save(_ session: PairedSession) {
        held.save(session)
        tokenAtSave.change { $0.append(held.token()?.value) }
    }
    func token() -> CachedToken? { held.token() }
    func saveToken(_ token: CachedToken) { held.saveToken(token) }
    func clearToken() { held.clearToken() }
    func clear() { held.clear() }
}

final class DeviceAuthTests: XCTestCase {

    private let paired = PairedSession(baseUrl: "http://brain:8080", organizationId: "org-1", deviceId: "device-1")

    private func auth(
        _ store: InMemorySessionStore, _ api: FakeAuthApi, key: any SigningKey = FakeKey(),
        now: Int64 = 0, refused: Box<Int> = Box(0)
    ) -> DeviceAuth {
        DeviceAuth(
            sessions: store, key: key, apiFor: { _ in api }, now: { now },
            onRefused: { _ in refused.change { $0 += 1 } }
        )
    }

    func testPairingStoresTheDeviceTheOrganizationAndTheFirstToken() async throws {
        let store = InMemorySessionStore(), api = FakeAuthApi(), key = FakeKey()
        let session = try await auth(store, api, key: key, now: 1_000)
            .pair(baseUrl: "http://brain:8080/", code: " abc-def ", deviceName: "Phone")
        XCTAssertEqual(session, paired)
        XCTAssertEqual(key.generated, 1)
        let sent = await api.lastEnrollment
        XCTAssertEqual(sent?.publicKey, "PUBLIC-KEY")
        XCTAssertEqual(sent?.keyAlgorithm, "ecdsa-p256")
        XCTAssertEqual(sent?.platform, "mobile")
        XCTAssertEqual(sent?.code, "abc-def")
        XCTAssertEqual(store.token(), CachedToken(value: "token-from-enroll", expiresAtEpochMs: 1_000 + 3_600_000))
    }

    func testAFailedPairingLeavesThePhoneAsItWas() async {
        let store = InMemorySessionStore(), api = FakeAuthApi()
        await api.set(enrollFails: failure(401))
        _ = try? await auth(store, api).pair(baseUrl: "http://brain:8080", code: "wrong", deviceName: "Phone")
        XCTAssertNil(store.load())
        XCTAssertNil(store.token())
    }

    func testTwoPairingsDoNotRunAtOnce() async throws {
        let store = InMemorySessionStore(), api = FakeAuthApi()
        let device = auth(store, api, key: InMemorySigningKey())
        async let first = device.pair(baseUrl: "http://brain:8080", code: "one", deviceName: "Phone")
        async let second = device.pair(baseUrl: "http://brain:8080", code: "two", deviceName: "Phone")
        _ = try await (first, second)
        let most = await api.mostEnrollingAtOnce
        XCTAssertEqual(most, 1)
    }

    func testAPairingWhoseKeyWasReplacedMeanwhileStoresNothing() async {
        let store = InMemorySessionStore(), api = FakeAuthApi(), key = InMemorySigningKey()
        await api.duringEnrollment {
            key.discard()
            _ = try? key.ensure()
        }
        do {
            try await auth(store, api, key: key).pair(baseUrl: "http://brain:8080", code: "abc", deviceName: "Phone")
            XCTFail("paired with a key that is not the stored one")
        } catch {}
        XCTAssertNil(store.load())
        XCTAssertNil(store.token())
    }

    func testAnEarlierTokenIsNeverHeldBesideANewPairing() async throws {
        let store = SpyStore(InMemorySessionStore(
            session: PairedSession(baseUrl: "http://old:8080", organizationId: "org-0", deviceId: "device-0"),
            token: CachedToken(value: "old-token", expiresAtEpochMs: 10_000_000)
        ))
        let device = DeviceAuth(sessions: store, key: InMemorySigningKey(), apiFor: { _ in FakeAuthApi() })
        try await device.pair(baseUrl: "http://brain:8080", code: "abc", deviceName: "Phone")
        XCTAssertEqual(store.tokenAtSave.value, [nil])
    }

    func testACachedTokenIsUsedWithoutTheNetwork() async throws {
        let store = InMemorySessionStore(session: paired, token: CachedToken(value: "cached", expiresAtEpochMs: 10_000_000))
        let api = FakeAuthApi()
        let token = try await auth(store, api).token()
        XCTAssertEqual(token, "cached")
        let asked = await api.challenges
        XCTAssertEqual(asked, 0)
    }

    func testATokenAboutToExpireAndAForcedOneAreReplaced() async throws {
        let api = FakeAuthApi()
        let nearly = InMemorySessionStore(session: paired, token: CachedToken(value: "nearly-gone", expiresAtEpochMs: 30_000))
        let first = try await auth(nearly, api).token()
        XCTAssertEqual(first, "token-1")
        let stale = InMemorySessionStore(session: paired, token: CachedToken(value: "stale", expiresAtEpochMs: 10_000_000))
        let second = try await auth(stale, api).token(force: true)
        XCTAssertEqual(second, "token-2")
    }

    func testTheSignatureIsOverTheNonceStringItself() async throws {
        let api = FakeAuthApi()
        await api.set(nonce: "THE-NONCE")
        _ = try await auth(InMemorySessionStore(session: paired), api).token()
        let signature = await api.lastSignature
        XCTAssertEqual(signature, "SIGNED(THE-NONCE)")
    }

    func testTwoCallersWakingTogetherMintOneToken() async throws {
        let api = FakeAuthApi()
        let deviceAuth = auth(InMemorySessionStore(session: paired), api)
        async let first = deviceAuth.token()
        async let second = deviceAuth.token()
        let tokens = try await [first, second]
        XCTAssertEqual(tokens, ["token-1", "token-1"])
        let minted = await api.tokens
        XCTAssertEqual(minted, 1)
    }

    func testAnUnpairedPhoneAsksNothing() async throws {
        let api = FakeAuthApi()
        let token = try await auth(InMemorySessionStore(), api).token()
        XCTAssertNil(token)
        let asked = await api.challenges
        XCTAssertEqual(asked, 0)
    }

    func testATokenMintedForThePreviousPairingIsNeitherStoredNorUsed() async throws {
        let store = InMemorySessionStore(session: paired)
        let api = FakeAuthApi()
        await api.during { store.clear() }
        let token = try await auth(store, api).token()
        XCTAssertNil(token)
        XCTAssertNil(store.token())
    }

    func testARefusedChallengeSaysTheDeviceIsRevoked() async {
        let store = InMemorySessionStore(session: paired), api = FakeAuthApi(), refused = Box(0)
        await api.set(challengeFails: failure(401, "Unauthorized", "This device cannot authenticate."))
        do {
            _ = try await auth(store, api, refused: refused).token()
            XCTFail("should have thrown")
        } catch {
            XCTAssertEqual((error as? BrainError)?.status, 401)
        }
        XCTAssertEqual(refused.value, 1)

        // A busy server is not a revocation.
        await api.set(challengeFails: failure(429))
        _ = try? await auth(store, api, refused: refused).token()
        XCTAssertEqual(refused.value, 1)
    }

    func testUnpairingDiscardsThePairingAndTheKey() async throws {
        let store = InMemorySessionStore(), key = FakeKey()
        let deviceAuth = auth(store, FakeAuthApi(), key: key)
        try await deviceAuth.pair(baseUrl: "http://brain:8080", code: "code", deviceName: "Phone")
        deviceAuth.unpair()
        XCTAssertNil(store.load())
        XCTAssertNil(store.token())
        XCTAssertEqual(key.discarded, 1)
    }

    // MARK: The encodings the server reads

    /// The private scalar 1…32, its public half as `openssl pkey -pubout -outform DER` writes it.
    static let vectorScalar = Data((1...32).map { UInt8($0) })
    static let vectorPublicKey = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEUVw9brnjlrkE0/7Kf1T9zQzB6Ze/N13KUVrQpsO0A19FNr46UPMY+/mlR1kCoiFQK+8NV+CMU7LMClbxfZ+TVA=="

    func testThePublicKeyIsSpkiDerInBase64() throws {
        let key = InMemorySigningKey(try P256.Signing.PrivateKey(rawRepresentation: Self.vectorScalar))
        XCTAssertEqual(try key.publicKeyBase64(), Self.vectorPublicKey)
        XCTAssertEqual(try key.ensure(), Self.vectorPublicKey)
        // The 26-byte SubjectPublicKeyInfo header for an uncompressed P-256 point.
        let der = try XCTUnwrap(Data(base64Encoded: Self.vectorPublicKey))
        XCTAssertEqual(der.count, 91)
        XCTAssertEqual(
            der.prefix(27).map { String(format: "%02x", $0) }.joined(),
            "3059301306072a8648ce3d020106082a8648ce3d03010703420004"
        )
    }

    func testASignatureIsDerOverTheSha256OfTheMessage() throws {
        let key = InMemorySigningKey()
        let publicKey = try XCTUnwrap(Data(base64Encoded: try key.ensure()))
        let signature = try XCTUnwrap(Data(base64Encoded: try key.sign(Data("a-nonce".utf8))))
        XCTAssertEqual(signature.first, 0x30)
        let read = try P256.Signing.ECDSASignature(derRepresentation: signature)
        let verifier = try P256.Signing.PublicKey(derRepresentation: publicKey)
        XCTAssertTrue(verifier.isValidSignature(read, for: SHA256.hash(data: Data("a-nonce".utf8))))
        XCTAssertFalse(verifier.isValidSignature(read, for: SHA256.hash(data: Data("another".utf8))))
    }

    /// Writes what the server's own verification is run against; see `verify-with-server.mjs`.
    func testExportsASignatureForTheServersVerifier() throws {
        guard let path = ProcessInfo.processInfo.environment["ROBBIE_SIGNATURE_OUT"] else {
            throw XCTSkip("set ROBBIE_SIGNATURE_OUT to export")
        }
        let key = InMemorySigningKey()
        let publicKey = try key.ensure()
        let cases = try (0..<200).map { i -> [String: String] in
            let nonce = "nonce-\(i)-\(UUID().uuidString)"
            return ["nonce": nonce, "publicKey": publicKey, "signature": try key.sign(Data(nonce.utf8))]
        }
        try JSONSerialization.data(withJSONObject: cases).write(to: URL(fileURLWithPath: path))
    }
}
