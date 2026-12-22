import Foundation
import RobbieKit

/// What only the app can do for `AppCore`.
struct DeviceHooks: PlatformHooks {
    func post(_ notification: NotificationPresentation) async -> Bool {
        await Notifier.post(notification)
    }

    func cancelAllNotifications() { Notifier.cancelAll() }

    func deletePlaybackFiles() { PlaybackFiles.deleteAll() }

    func deletePlaybackFile(evidenceId: String) { PlaybackFiles.delete(evidenceId) }

    func scheduleUpload() {
        Task { @MainActor in BackgroundSync.shared.uploadSoon() }
    }

    func scheduleInboxPoll() {
        Task { @MainActor in BackgroundSync.shared.scheduleInboxPoll() }
    }

    func cancelInboxPoll() {
        Task { @MainActor in BackgroundSync.shared.cancelInboxPoll() }
    }
}

/// Audio downloaded for replay. Caches, not files: a phone that keeps every recording is a replica.
enum PlaybackFiles {
    static var directory: URL { URL.cachesDirectory }

    private static func all() -> [URL] {
        let found = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return (found ?? []).filter { $0.lastPathComponent.hasPrefix("playback-") }
    }

    static func find(_ evidenceId: String) -> URL? {
        all().first { $0.deletingPathExtension().lastPathComponent == "playback-\(evidenceId)" }
    }

    static func store(_ audio: PlayableAudio, for evidenceId: String) throws -> URL {
        let url = directory.appendingPathComponent("playback-\(evidenceId).\(audio.fileExtension)")
        try audio.data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }

    static func delete(_ evidenceId: String) {
        if let url = find(evidenceId) { try? FileManager.default.removeItem(at: url) }
    }

    static func deleteAll() {
        for url in all() { try? FileManager.default.removeItem(at: url) }
    }
}
