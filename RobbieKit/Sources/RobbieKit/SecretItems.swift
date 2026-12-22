import Foundation

/// The item operations of a keychain, so that what is built on them can be tested off a Mac.
protocol SecretItems: Sendable {
    /// Nil when there is no item; throws when it cannot be read now.
    func read(_ account: String) throws -> Data?
    /// False, changing nothing, when there already is one.
    func add(_ account: String, _ data: Data) throws -> Bool
    /// False when there is none.
    func update(_ account: String, _ data: Data) throws -> Bool
    func delete(_ account: String)
}

extension SecretItems {
    /// Replaces in place: at no moment is there no item for a reader to find.
    func write(_ account: String, _ data: Data) throws {
        if try update(account, data) { return }
        if try add(account, data) { return }
        // Added by someone else between the two.
        if try !update(account, data) { throw NotStored() }
    }

    /// The item that is there, else what `make` gives. Whoever loses a race to add one gets the
    /// stored one, not its own.
    func keep(_ account: String, _ make: () throws -> Data) throws -> Data {
        if let held = try read(account) { return held }
        let made = try make()
        if try add(account, made) { return made }
        guard let held = try read(account) else { throw NotStored() }
        return held
    }
}

private struct NotStored: Error, LocalizedError {
    var errorDescription: String? { "The Keychain did not keep the item." }
}
