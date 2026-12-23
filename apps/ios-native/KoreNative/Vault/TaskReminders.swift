import Foundation
import UserNotifications

/// Local notifications for tasks due at a time (`[[2026-12-10]] @15:00`),
/// the phone's version of the desktop's task-reminders-runner: one
/// "Task due" notification at that local time, with the task's words and the
/// time. Scheduled with the system, so they fire with the app closed.
enum TaskReminders {
    private static let prefix = "kore.task."
    /// iOS keeps 64 pending local notifications per app: the soonest ones.
    private static let limit = 60

    /// Banners also show while the app is open, as the desktop's do.
    private final class Presenter: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
            [.banner, .sound]
        }
    }

    private static let presenter = Presenter()

    /// The host's switch (Settings > Writing > Due-task reminders, the
    /// `taskReminders` setting): off until turned on, as Kore's default.
    nonisolated(unsafe) static var enabled: () -> Bool = { DatePrefs.taskReminders }
    /// Also one morning line with the date-only tasks due or overdue (the
    /// desktop's daily summary): the same switch covers both, as Kore's
    /// "Due-task reminders" describes.
    nonisolated(unsafe) static var dailySummary = true

    static func install() {
        UNUserNotificationCenter.current().delegate = presenter
    }

    /// Asks for permission the first time a time is set; later calls are free.
    static func requestIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Makes the pending notifications exactly the open tasks whose due time
    /// is still ahead. A task an agent has is its to remember, until it
    /// waits for the user.
    static func reschedule(_ open: [TaskItem]) async {
        let tasks = open.filter { $0.isListed && $0.isYours }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        #if os(iOS)
        guard status == .authorized || status == .provisional || status == .ephemeral else { return }
        #else
        // macOS has no ephemeral (App Clip) authorization.
        guard status == .authorized || status == .provisional else { return }
        #endif
        let calendar = Calendar.current
        let now = Date()
        guard enabled() else {
            let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            return
        }
        let due: [(fire: Date, task: TaskItem, time: String)] = tasks.compactMap { task in
            guard let day = task.due, let time = task.dueTime else { return nil }
            let hm = time.split(separator: ":").compactMap { Int($0) }
            guard hm.count == 2, let fire = calendar.date(bySettingHour: hm[0], minute: hm[1], second: 0, of: day), fire > now else { return nil }
            return (fire, task, time)
        }
        .sorted { $0.fire < $1.fire }
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for item in due.prefix(limit) {
            let content = UNMutableNotificationContent()
            content.title = "Task due"
            content.body = body(words: item.task.words, time: item.time)
            content.sound = .default
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: item.fire)
            let request = UNNotificationRequest(
                identifier: prefix + item.task.id + item.time,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            )
            try? await center.add(request)
        }
        if dailySummary { await scheduleSummary(tasks, center: center, now: now) }
    }

    /// Tomorrow at 9:00 (today, if it is still before 9): how many date-only
    /// tasks are due by then.
    private static func scheduleSummary(_ tasks: [TaskItem], center: UNUserNotificationCenter, now: Date) async {
        let calendar = Calendar.current
        guard var fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now) else { return }
        if fire <= now { fire = calendar.date(byAdding: .day, value: 1, to: fire) ?? fire }
        let open = tasks.filter { !$0.checked && $0.dueTime == nil && ($0.due.map { calendar.startOfDay(for: $0) <= calendar.startOfDay(for: fire) } ?? false) }
        guard !open.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = open.count == 1 ? "1 task due" : "\(open.count) tasks due"
        content.body = open.prefix(3).map { $0.words.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
        content.sound = .default
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        try? await center.add(UNNotificationRequest(identifier: prefix + "summary", content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }

    /// `label · 15:00`, or `Open task at 15:00` for a task without words
    /// (task-reminders.ts `punctualReminderBody`).
    static func body(words: String, time: String) -> String {
        let label = words.trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? "Open task at \(time)" : "\(label) · \(time)"
    }
}
