#if canImport(Security) && canImport(CryptoKit)
import CryptoKit
import Foundation
import Security

public struct KeychainError: Error, LocalizedError {
    public let status: OSStatus
    public var errorDescription: String? { "The Keychain refused (\(status))." }
}

/**
 Generic password items, readable after the first unlock so that a background upload works while
 the phone is locked, and never leaving this device.
 */
struct Keychain: SecretItems {
    let service: String

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Nil when there is no item; throws when it cannot be read now.
    func read(_ account: String) throws -> Data? {
        var lookup = query(account)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return item as? Data
    }

    func add(_ account: String, _ data: Data) throws -> Bool {
        var item = query(account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem { return false }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return true
    }

    func update(_ account: String, _ data: Data) throws -> Bool {
        let change = [kSecValueData as String: data]
        let status = SecItemUpdate(query(account) as CFDictionary, change as CFDictionary)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return true
    }

    func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    func deleteAll() {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ] as CFDictionary)
    }
}

/**
 A non-exportable P-256 key in the Secure Enclave where there is one, else a software key in the
 Keychain (the simulator).
 */
public struct DeviceKey: SigningKey {
    private let keychain: Keychain
    private static let enclave = "enclave"
    private static let software = "software"
    /// Across every instance: two creating at once would leave one signing with a lost key.
    private static let changing = NSLock()

    public init(service: String = "org.positronicbrain.robbie.device-key") {
        self.keychain = Keychain(service: service)
    }

    private enum Held {
        case enclave(SecureEnclave.P256.Signing.PrivateKey)
        case software(P256.Signing.PrivateKey)

        var publicKey: P256.Signing.PublicKey {
            switch self {
            case .enclave(let key): return key.publicKey
            case .software(let key): return key.publicKey
            }
        }
    }

    private func stored() throws -> Held? {
        if let data = try keychain.read(Self.enclave) {
            return .enclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: data))
        }
        if let data = try keychain.read(Self.software) {
            return .software(try P256.Signing.PrivateKey(rawRepresentation: data))
        }
        return nil
    }

    private func generate() throws {
        if SecureEnclave.isAvailable {
            var failure: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &failure
            ) else { throw NoDeviceKey() }
            // Only an opaque handle that this enclave alone can use.
            _ = try keychain.keep(Self.enclave) {
                try SecureEnclave.P256.Signing.PrivateKey(accessControl: access).dataRepresentation
            }
        } else {
            _ = try keychain.keep(Self.software) { P256.Signing.PrivateKey().rawRepresentation }
        }
    }

    public func ensure() throws -> String {
        Self.changing.lock()
        defer { Self.changing.unlock() }
        if try stored() == nil { try generate() }
        // Read back, so that what is enrolled is what will sign.
        return try publicKeyBase64()
    }

    public func publicKeyBase64() throws -> String {
        guard let held = try stored() else { throw NoDeviceKey() }
        return held.publicKey.derRepresentation.base64EncodedString()
    }

    public func sign(_ message: Data) throws -> String {
        guard let held = try stored() else { throw NoDeviceKey() }
        switch held {
        case .enclave(let key):
            return try key.signature(for: message).derRepresentation.base64EncodedString()
        case .software(let key):
            return try key.signature(for: message).derRepresentation.base64EncodedString()
        }
    }

    public func discard() {
        Self.changing.lock()
        defer { Self.changing.unlock() }
        keychain.delete(Self.enclave)
        keychain.delete(Self.software)
    }
}

/// The pairing and the cached token, in the Keychain (§17.1 `secure_tokens`).
public struct KeychainSessionStore: SessionStore {
    private let keychain: Keychain

    public init(service: String = "org.positronicbrain.robbie.device-session") {
        self.keychain = Keychain(service: service)
    }

    private func value<T: Decodable>(_ account: String) -> T? {
        guard let data = try? keychain.read(account) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public func load() -> PairedSession? { value("session") }
    public func save(_ session: PairedSession) throws { try keychain.write("session", JSONEncoder().encode(session)) }
    public func token() -> CachedToken? { value("token") }
    public func saveToken(_ token: CachedToken) throws { try keychain.write("token", JSONEncoder().encode(token)) }
    public func clearToken() { keychain.delete("token") }

    /// Unpair: the credential and nothing else. Unsent recordings survive on purpose.
    public func clear() {
        keychain.delete("session")
        keychain.delete("token")
    }

    /// The pasted token the first iOS app kept: dropped, never used again.
    public static func dropLegacySession() {
        Keychain(service: "org.positronicbrain.robbie.session").deleteAll()
    }
}
#endif
