import Foundation
import UserNotifications

/// Local notifications for tasks due at a time (`[[2026-12-10]] @15:00`),
/// the native version of the desktop's task-reminders-runner. What comes and
/// when is `TaskReminder`'s to say; here they go to the system, so they fire
/// with the app closed.
enum TaskReminders {
    private static let prefix = "kore.task."

    /// Banners also show while the app is open, as the desktop's do.
    private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
            [.banner, .sound]
        }
    }

    private static let presenter = Presenter()

    static func install() {
        UNUserNotificationCenter.current().delegate = presenter
    }

    /// Asks for permission the first time a time is set; later calls are free.
    static func requestIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Makes the pending notifications exactly the ones ahead for `tasks`.
    static func reschedule(_ tasks: [TaskItem]) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        #if os(iOS)
        guard status == .authorized || status == .provisional || status == .ephemeral else { return }
        #else
        // macOS has no ephemeral (App Clip) authorization.
        guard status == .authorized || status == .provisional else { return }
        #endif
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for reminder in TaskReminder.ahead(for: tasks) {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fire)
            try? await center.add(UNNotificationRequest(identifier: prefix + reminder.id, content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }
}
