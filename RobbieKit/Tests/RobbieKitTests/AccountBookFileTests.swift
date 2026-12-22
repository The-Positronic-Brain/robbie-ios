import XCTest
@testable import RobbieKit

/// What happens to the account book when its file cannot be read, or reads as damaged.
final class AccountBookFileTests: XCTestCase {

    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("accounts.json") }
    private let personal = [Space(id: "ines-private", name: "Ines", kind: "personal", role: "owner")]

    override func setUp() {
        directory = temporaryDirectory(self)
    }

    private func signedIn() {
        AccountStore(file: file).signIn("ines", personal)
    }

    private func setReadable(_ readable: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: readable ? 0o644 : 0o000], ofItemAtPath: file.path)
    }

    func testABookThatCannotBeReadNowIsNeverOverwritten() throws {
        signedIn()
        let before = try Data(contentsOf: file)
        try setReadable(false)
        let store = AccountStore(file: file, pairedBeforeFirstRun: { "device-1" })
        XCTAssertNil(store.current)
        XCTAssertNil(store.book.legacyDevice)
        XCTAssertNil(store.signIn("lucia", personal))
        try setReadable(true)
        XCTAssertEqual(try Data(contentsOf: file), before)
        // The same store finds it once it can be read.
        XCTAssertEqual(store.current, "ines")
        XCTAssertEqual(store.book.spaces, personal)
    }

    func testSigningOutWhileTheBookCannotBeReadStillSignsOut() throws {
        signedIn()
        try setReadable(false)
        let store = AccountStore(file: file)
        store.signOut()
        try setReadable(true)
        XCTAssertNil(store.current)
        XCTAssertNil(AccountStore(file: file).current)
    }

    func testADamagedBookIsSetAsideAndAssumesNothingAboutEarlierRows() throws {
        for text in ["garbage one", "garbage two"] {
            try Data(text.utf8).write(to: file)
            let store = AccountStore(file: file, pairedBeforeFirstRun: { "device-1" })
            XCTAssertNil(store.current)
            XCTAssertNil(store.book.legacyDevice)
            XCTAssertFalse(store.book.mayReadCache("device-1"))
        }
        let aside = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasPrefix("accounts.json.unreadable") }
            .map { String(decoding: try Data(contentsOf: directory.appendingPathComponent($0)), as: UTF8.self) }
        XCTAssertEqual(aside.sorted(), ["garbage one", "garbage two"])
    }

    /// The cache may hold anyone's content once the book no longer says whose it is.
    func testSigningInAfterADamagedBookEmptiesTheCache() async throws {
        let cacheFile = directory.appendingPathComponent("cache.json")
        let cache = NoteCache(file: cacheFile)
        await cache.putNotifications([try decode(BrainNotification.self, """
            {"id":"n1","kind":"note","title":"Lucia's","created_at":"2026-01-01T00:00:00Z"}
            """)])
        try Data("garbage".utf8).write(to: file)
        let accounts = AccountStore(file: file)
        let sync = AccountSync(
            accounts: accounts, outbox: OutboxStore(directory: directory),
            commands: CommandStore(directory: directory), cache: cache
        )
        await sync.apply(try decode(MeResponse.self, """
            {"user":{"id":"ines","display_name":"Ines"},"device_id":"device-1","organizations":[],
             "spaces":[{"id":"ines-private","name":"Ines","kind":"personal","role":"owner"}]}
            """))
        XCTAssertEqual(accounts.current, "ines")
        let left = await cache.notifications()
        XCTAssertTrue(left.isEmpty)
    }
}
