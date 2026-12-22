import Crypto
import Foundation

/**
 The key this phone proves itself with (§7.5). Only the public half and signatures ever leave:
 base64 SPKI DER, and base64 DER ECDSA P-256 over SHA-256, which is what the server verifies.
 */
public protocol SigningKey: Sendable {
    /// Creates the key if there is none, and returns the public half.
    func ensure() throws -> String
    func publicKeyBase64() throws -> String
    /// A signature over these exact bytes.
    func sign(_ message: Data) throws -> String
    /// Forgets the key. Pairing again makes a new one.
    func discard()
}

public struct NoDeviceKey: Error, LocalizedError {
    public var errorDescription: String? { "This phone has no device key." }
}

public func encodePublicKey(_ key: P256.Signing.PublicKey) -> String {
    key.derRepresentation.base64EncodedString()
}

public func encodeSignature(_ signature: P256.Signing.ECDSASignature) -> String {
    signature.derRepresentation.base64EncodedString()
}

/// A key held in memory: for tests, and nothing that must survive a launch.
public final class InMemorySigningKey: SigningKey, @unchecked Sendable {
    private let lock = NSLock()
    private var key: P256.Signing.PrivateKey?

    public init(_ key: P256.Signing.PrivateKey? = nil) { self.key = key }

    public func ensure() throws -> String {
        lock.lock()
        defer { lock.unlock() }
        let held = key ?? P256.Signing.PrivateKey()
        key = held
        return encodePublicKey(held.publicKey)
    }

    public func publicKeyBase64() throws -> String {
        encodePublicKey(try held().publicKey)
    }

    public func sign(_ message: Data) throws -> String {
        encodeSignature(try held().signature(for: message))
    }

    public func discard() {
        lock.lock()
        defer { lock.unlock() }
        key = nil
    }

    private func held() throws -> P256.Signing.PrivateKey {
        lock.lock()
        defer { lock.unlock() }
        guard let key else { throw NoDeviceKey() }
        return key
    }
}
