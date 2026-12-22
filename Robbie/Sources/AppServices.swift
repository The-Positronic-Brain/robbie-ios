import AVFoundation
import Network
import Observation
import RobbieKit
import SwiftUI

/**
 What the app owns for its whole life (Android `RobbieApp`), wired by hand once and shared with
 the background tasks.
 */
@MainActor
@Observable
final class AppServices {

    static let shared = AppServices.make()

    let model: RobbieModel
    let router = Router()
    let recording: RecordingController
    let player = NotePlayer()

    /// A note to open, handed over by a tapped notification.
    var pendingNote: String?
    /// The tapped notification, to be marked read.
    var pendingNotification: String?
    /// Counts the times the network came back, for screens that are waiting for it.
    private(set) var networkReturns = 0
    private(set) var notificationsAllowed = true

    /// False in the demo, which must not touch the system's notifications or background tasks.
    @ObservationIgnored let live: Bool
    @ObservationIgnored private var prepare: (@MainActor () async -> Void)?
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var online = true
    @ObservationIgnored private var started = false

    private init(core: AppCore, live: Bool, prepare: (@MainActor () async -> Void)? = nil) {
        let model = RobbieModel(core: core)
        self.model = model
        self.recording = RecordingController(model: model)
        self.live = live
        self.prepare = prepare
    }

    private static func make() -> AppServices {
        #if DEBUG
        if let demo = DemoLaunch.core() {
            return AppServices(core: demo.core, live: false, prepare: demo.prepare)
        }
        #endif
        let core = AppCore.onDevice(
            directory: URL.applicationSupportDirectory,
            hooks: DeviceHooks(),
            durationOf: { await audioDuration($0) }
        )
        BackgroundSync.shared.core = core
        return AppServices(core: core, live: true)
    }

    /// Call when the first screen appears.
    func start() async {
        guard !started else { return }
        started = true
        CaretFollower.shared.start()
        await prepare?()
        await model.start()
        watchNetwork()
        await refreshNotificationPermission()
        #if DEBUG
        DemoLaunch.open(self)
        #endif
    }

    /// The app came to the front.
    func active() {
        model.onResume()
        Task { await refreshNotificationPermission() }
        guard live else { return }
        BackgroundSync.shared.uploadSoon()
        if model.paired {
            BackgroundSync.shared.scheduleInboxPoll()
            Task {
                await model.core.pollInbox()
                model.loadInbox()
            }
        }
    }

    /// The app is leaving the front: ask for the background turns it needs.
    func background() {
        guard live, model.paired else { return }
        BackgroundSync.shared.scheduleInboxPoll()
        BackgroundSync.shared.scheduleDrain()
    }

    func opened(noteId: String?, notificationId: String?) {
        pendingNote = noteId
        pendingNotification = notificationId
    }

    func requestNotificationPermission() async {
        guard live else { return }
        if await Notifier.undecided() {
            _ = await Notifier.requestPermission()
        } else if await !Notifier.permitted(), let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            _ = await UIApplication.shared.open(url)
        }
        await refreshNotificationPermission()
    }

    /// Asked once, right after pairing: a prompt before the app has done anything gets refused.
    func askAfterPairing() async {
        guard live, await Notifier.undecided() else { return }
        _ = await Notifier.requestPermission()
        await refreshNotificationPermission()
    }

    func refreshNotificationPermission() async {
        guard live else { return }
        notificationsAllowed = await Notifier.permitted()
    }

    func unpair() {
        // Stopped, not dropped: the recording is filed for the person who started it.
        recording.stop()
        player.release()
        model.unpair()
        forgetScreens()
    }

    /// Nothing of an ended pairing stays on a screen or in a field.
    func forgetScreens() {
        router.path = []
        pendingNote = nil
        pendingNotification = nil
        recording.reset()
        player.release()
        WriteDraft.clear()
    }

    private func watchNetwork() {
        monitor.pathUpdateHandler = { [weak self] path in
            let now = path.status == .satisfied
            Task { @MainActor [weak self] in self?.networkChanged(now) }
        }
        monitor.start(queue: DispatchQueue(label: "org.positronicbrain.robbie.network"))
    }

    private func networkChanged(_ now: Bool) {
        if now && !online {
            networkReturns += 1
            if live { BackgroundSync.shared.uploadSoon() }
        }
        online = now
    }
}

/// Milliseconds of a playable file; nil for anything else.
func audioDuration(_ url: URL) async -> Int64? {
    let asset = AVURLAsset(url: url)
    guard let duration = try? await asset.load(.duration) else { return nil }
    let seconds = CMTimeGetSeconds(duration)
    return seconds.isFinite && seconds > 0 ? Int64(seconds * 1000) : nil
}
