import RobbieKit
import UserNotifications

/**
 Turning the server's decision into a phone that buzzes. Nothing is decided here: the
 interruption budget was applied by the server, and `interrupt` travels on the row.
 */
enum Notifier {
    static let openNoteKey = "org.positronicbrain.robbie.OPEN_NOTE"
    static let notificationIdKey = "org.positronicbrain.robbie.NOTIFICATION_ID"

    static func undecided() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
    }

    static func permitted() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional || status == .ephemeral
    }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// True when it was shown, so that a refused one is not marked as said.
    static func post(_ notification: NotificationPresentation) async -> Bool {
        guard await permitted() else { return false }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        content.threadIdentifier = notification.channel.rawValue
        var info = [notificationIdKey: notification.id]
        if let evidence = notification.evidenceId { info[openNoteKey] = evidence }
        content.userInfo = info
        // The notification's own id, so the same news replaces itself instead of stacking.
        let request = UNNotificationRequest(identifier: notification.id, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            return false
        }
    }

    /// Take down everything posted: it may name things this phone no longer shows.
    static func cancelAll() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }
}
