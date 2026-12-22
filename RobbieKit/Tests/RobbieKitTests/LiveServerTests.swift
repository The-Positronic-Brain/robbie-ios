import XCTest
@testable import RobbieKit

/**
 Against a real Brain Server, opt-in: the one place the digest, the envelope and the review queue
 meet the code that checks them.

     cd robbie && pnpm dev:api
     ROBBIE_LIVE_URL=http://localhost:8080 ROBBIE_LIVE_TOKEN=$(pnpm -s dev:token alice | tail -1) \
     ROBBIE_LIVE_ORG=<org uuid> ROBBIE_LIVE_SPACE=<space uuid> swift test --filter LiveServerTests

 Skipped when the variables are absent, so `swift test` stays offline.
 */
final class LiveServerTests: XCTestCase {

    private func live() throws -> (BrainClient, String) {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["ROBBIE_LIVE_URL"], let token = env["ROBBIE_LIVE_TOKEN"],
              let org = env["ROBBIE_LIVE_ORG"], let space = env["ROBBIE_LIVE_SPACE"]
        else { throw XCTSkip("set ROBBIE_LIVE_URL, _TOKEN, _ORG and _SPACE to run against a server") }
        return (try BrainClient(baseURL: url, token: token, organizationId: org), space)
    }

    func testAQueuedNoteIsAcceptedByTheServer() async throws {
        let (client, space) = try live()
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CommandStore(directory: directory)
        try await store.insert(textCaptureCommand(
            spaceId: space,
            text: "# From RobbieKit\n\nWritten offline — \"quoted\", at \(Date()).",
            title: nil
        ))

        let result = await CommandSender(store: store) { client }.drain()

        XCTAssertEqual(result, .init(sent: 1))
        let left = await store.pending()
        XCTAssertTrue(left.isEmpty)
    }

    func testTheReviewQueueDecodes() async throws {
        let (client, space) = try live()
        let queue = try await client.reviewQueue(spaceIds: [space])
        XCTAssertTrue(queue.items.allSatisfy { $0.spaceId == space })
    }
}
