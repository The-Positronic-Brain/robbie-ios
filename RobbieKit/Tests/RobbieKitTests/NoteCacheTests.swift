import XCTest
@testable import RobbieKit

final class NoteCacheTests: XCTestCase {

    private func notification(_ id: String, readAt: String? = nil) -> BrainNotification {
        BrainNotification(
            id: id, kind: "evidence.transcribed", title: "A note is ready", subjectType: "evidence",
            subjectId: "evidence-\(id)", createdAt: "2026-09-03T10:00:00Z", readAt: readAt
        )
    }

    func testReadingOneMarksThatOne() async {
        let cache = NoteCache(file: nil)
        await cache.putNotifications([notification("a"), notification("b")])
        await cache.markRead(["a"])
        let inbox = await cache.notifications()
        XCTAssertNotNil(inbox.first { $0.id == "a" }?.readAt)
        XCTAssertNil(inbox.first { $0.id == "b" }?.readAt)
        let unread = await cache.unreadCount()
        XCTAssertEqual(unread, 1)
    }

    func testMarkingEverythingReadClearsTheBadge() async {
        let cache = NoteCache(file: nil)
        await cache.putNotifications([notification("a"), notification("b")])
        await cache.markRead(nil)
        let unread = await cache.unreadCount()
        XCTAssertEqual(unread, 0)
        let inbox = await cache.notifications()
        XCTAssertTrue(inbox.allSatisfy { $0.readAt != nil })
    }

    func testARefreshDoesNotUnreadWhatTheServerHasNotBeenTold() async {
        let cache = NoteCache(file: nil)
        await cache.putNotifications([notification("a")])
        await cache.markRead(["a"])
        await cache.putNotifications([notification("a")])
        let inbox = await cache.notifications()
        XCTAssertNotNil(inbox.first?.readAt)
        let unread = await cache.unreadCount()
        XCTAssertEqual(unread, 0)
    }

    func testTheServersOwnReadMarkIsKept() async {
        let cache = NoteCache(file: nil)
        await cache.putNotifications([notification("a", readAt: "2026-09-03T11:00:00Z")])
        let inbox = await cache.notifications()
        XCTAssertEqual(inbox.first?.readAt.map { epochMillis(of: $0) }, epochMillis(of: "2026-09-03T11:00:00Z"))
        let unread = await cache.unreadCount()
        XCTAssertEqual(unread, 0)
    }

    func testANotificationAlreadyShownIsNotShownTwice() async {
        let cache = NoteCache(file: nil)
        let fresh = [notification("a"), notification("b")]
        await cache.putNotifications(fresh)
        let first = await cache.notPostedYet(fresh)
        XCTAssertEqual(first.count, 2)
        await cache.markPosted(["a"])
        await cache.putNotifications(fresh)
        let after = await cache.notPostedYet(fresh)
        XCTAssertEqual(after.map(\.id), ["b"])
    }

    func testSigningOutLeavesNothingAndItSurvivesARestartBeforeThat() async {
        let file = temporaryDirectory(self).appendingPathComponent("cache.json")
        await NoteCache(file: file).putNotifications([notification("a")])
        let again = NoteCache(file: file)
        var count = await again.notifications().count
        XCTAssertEqual(count, 1)
        await again.clear()
        count = await NoteCache(file: file).notifications().count
        XCTAssertEqual(count, 0)
    }
}
