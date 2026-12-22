import XCTest
@testable import RobbieKit

private final class FakeItems: SecretItems, @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String: Data] = [:]
    private(set) var removals = 0

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func read(_ account: String) -> Data? { locked { held[account] } }
    func add(_ account: String, _ data: Data) -> Bool {
        locked {
            if held[account] != nil { return false }
            held[account] = data
            return true
        }
    }
    func update(_ account: String, _ data: Data) -> Bool {
        locked {
            if held[account] == nil { return false }
            held[account] = data
            return true
        }
    }
    func delete(_ account: String) { locked { removals += 1; held[account] = nil } }
}

final class SecretItemsTests: XCTestCase {

    func testReplacingAnItemNeverRemovesItFirst() throws {
        let items = FakeItems()
        try items.write("session", Data([1]))
        try items.write("session", Data([2]))
        XCTAssertEqual(items.read("session"), Data([2]))
        XCTAssertEqual(items.removals, 0)
    }

    /// Whoever loses the race to create a key must use the one that was stored.
    func testEveryoneCreatingAKeyGetsTheStoredOne() {
        let items = FakeItems()
        let answers = Box<[Data]>([])
        DispatchQueue.concurrentPerform(iterations: 8) { number in
            let key = try? items.keep("enclave") {
                Thread.sleep(forTimeInterval: 0.02)
                return Data([UInt8(number)])
            }
            if let key { answers.change { $0.append(key) } }
        }
        XCTAssertEqual(answers.value.count, 8)
        XCTAssertEqual(Set(answers.value), Set([items.read("enclave")!]))
    }
}
