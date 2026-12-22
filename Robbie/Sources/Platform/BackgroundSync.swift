import BackgroundTasks
import Foundation
import RobbieKit
import UIKit

/**
 When the queues drain and the inbox is asked, with or without a screen (Android `UploadWorker`
 and `InboxWorker`). iOS promises less than WorkManager: a background task runs when the system
 chooses to, so the drain also runs whenever the app is in front or the network returns.
 */
@MainActor
final class BackgroundSync {

    static let shared = BackgroundSync()
    static let drainTask = "org.positronicbrain.robbie.drain"
    static let inboxTask = "org.positronicbrain.robbie.inbox"

    /// Nil in the demo.
    var core: AppCore?
    private var running = false
    private var again = false
    private var assertion = UIBackgroundTaskIdentifier.invalid

    private init() {}

    /// Before the app finishes launching, or the system refuses the registration.
    func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.drainTask, using: DispatchQueue.main) { task in
            MainActor.assumeIsolated { BackgroundSync.shared.drain(task) }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.inboxTask, using: DispatchQueue.main) { task in
            MainActor.assumeIsolated { BackgroundSync.shared.poll(task) }
        }
    }

    /// Send now, and keep going for a while if the app is put away meanwhile.
    func uploadSoon() {
        guard let core else { return }
        if running {
            again = true
            return
        }
        running = true
        assertion = UIApplication.shared.beginBackgroundTask(withName: "robbie.upload") {
            MainActor.assumeIsolated { BackgroundSync.shared.releaseAssertion() }
        }
        Task {
            repeat {
                again = false
                if await core.uploadPass() { scheduleDrain() }
            } while again
            running = false
            releaseAssertion()
        }
    }

    private func releaseAssertion() {
        guard assertion != .invalid else { return }
        UIApplication.shared.endBackgroundTask(assertion)
        assertion = .invalid
    }

    func scheduleDrain() {
        guard core != nil else { return }
        let request = BGProcessingTaskRequest(identifier: Self.drainTask)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Fifteen minutes at the soonest, like the Android client; in practice when iOS likes.
    func scheduleInboxPoll() {
        guard core?.session != nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.inboxTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func cancelInboxPoll() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.inboxTask)
    }

    private func drain(_ task: BGTask) {
        guard let core else {
            task.setTaskCompleted(success: true)
            return
        }
        let work = Task {
            let waiting = await core.uploadPass()
            if waiting { scheduleDrain() }
            task.setTaskCompleted(success: !waiting)
        }
        task.expirationHandler = { work.cancel() }
    }

    private func poll(_ task: BGTask) {
        // The next one first: a task killed for running long must not end the polling.
        scheduleInboxPoll()
        guard let core else {
            task.setTaskCompleted(success: true)
            return
        }
        let work = Task {
            await core.pollInbox()
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { work.cancel() }
    }
}
