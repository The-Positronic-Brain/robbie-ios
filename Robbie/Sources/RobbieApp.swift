import RobbieKit
import SwiftUI
import UIKit
import UserNotifications

@main
struct RobbieApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            MainView()
                .environment(AppServices.shared)
                .environment(AppServices.shared.model)
                .environment(AppServices.shared.router)
        }
    }
}

/// What has to happen before launch finishes: background tasks and the notification delegate.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BackgroundSync.shared.register()
        _ = AppServices.shared
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let noteId = info[Notifier.openNoteKey] as? String
        let notificationId = info[Notifier.notificationIdKey] as? String
        Task { @MainActor in AppServices.shared.opened(noteId: noteId, notificationId: notificationId) }
        completionHandler()
    }
}
