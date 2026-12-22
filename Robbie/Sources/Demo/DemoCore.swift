#if DEBUG
import Foundation
import RobbieKit

/// The real `AppCore` on top of the invented server, in a temporary directory.
struct DemoCore {
    let core: AppCore
    /// Fills the account and what is still waiting on the phone. Run before the model starts.
    let prepare: @MainActor () async -> Void

    init(paired: Bool, directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("robbie-demo")) {
        try? FileManager.default.removeItem(at: directory)
        let brain = DemoBrain()
        let sessions = InMemorySessionStore()
        let core = AppCore(
            directory: directory, sessions: sessions, key: InMemorySigningKey(),
            transport: { try brain.respond($0) }
        )
        self.core = core
        guard paired else {
            prepare = {}
            return
        }
        // After AppCore, which clears a pairing it has no records for.
        sessions.save(PairedSession(baseUrl: "https://demo.invalid", organizationId: "demo-org", deviceId: DemoIds.device))
        sessions.saveToken(CachedToken(value: "demo", expiresAtEpochMs: Int64.max / 2))
        prepare = { await fill(core) }
    }
}

private func fill(_ core: AppCore) async {
    guard let client = core.client() else { return }
    _ = try? await core.syncAccount(core.pairing, client)
    let now = Int64(Date().timeIntervalSince1970 * 1000)

    let audio = demoWave(seconds: 8)
    try? FileManager.default.createDirectory(at: core.recordingsDirectory, withIntermediateDirectories: true)
    try? audio.write(to: core.recordingsDirectory.appendingPathComponent("demo-waiting.wav"))
    try? await core.outbox.insert(OutboxNote(
        id: "demo-waiting", fileName: "demo-waiting.wav", mediaType: "audio/wav", byteSize: Int64(audio.count),
        contentHash: sha256Of(audio), durationMs: 8_000, spaceId: DemoIds.meridian, title: "Idea on the way home",
        recordedAtEpochMs: now - 600_000, accountId: DemoIds.user
    ))

    // Held: nothing said where it goes.
    try? await core.commands.insert(
        textCaptureCommand(spaceId: "", text: "Ask Lucia about the venue.", title: nil).owned(by: DemoIds.user)
    )
    try? await core.commands.insert(PendingCommand(
        spaceId: DemoIds.halcyon, commandType: "mission.transition", payload: .object([:]), state: .refused,
        refusedReason: "The mission changed on the server. Open it and decide again.", accountId: DemoIds.user
    ))
}
#endif
