import Foundation

/// One notification about the tasks due: when it comes and what it says.
/// `TaskReminders` hands them to the system.
struct TaskReminder: Equatable, Sendable {
    let id: String
    let fire: Date
    let title: String
    let body: String

    /// iOS keeps 64 pending local notifications per app: the soonest ones.
    private static let limit = 60

    /// Every reminder still ahead for the open `tasks`: one at each task's
    /// own time, and a morning line for those due on a day without one. None
    /// while the setting (Due-task reminders) is off. A task an agent has is
    /// its to remember, until it waits for the user.
    static func ahead(for open: [TaskItem], now: Date = Date(), calendar: Calendar = .current) -> [TaskReminder] {
        guard DatePrefs.taskReminders else { return [] }
        let tasks = open.filter { $0.isListed && $0.isYours }
        let timed = tasks.compactMap { task -> TaskReminder? in
            guard let day = task.due, let time = task.dueTime else { return nil }
            let parts = time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, let fire = calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day), fire > now else { return nil }
            return TaskReminder(id: task.id + time, fire: fire, title: "Task due", body: body(words: task.label, time: time))
        }
        return timed.sorted { $0.fire < $1.fire }.prefix(limit) + [morning(tasks, now: now, calendar: calendar)].compactMap(\.self)
    }

    /// The next 9:00: how many tasks without a time are due by then.
    private static func morning(_ tasks: [TaskItem], now: Date, calendar: Calendar) -> TaskReminder? {
        guard var fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now) else { return nil }
        if fire <= now { fire = calendar.date(byAdding: .day, value: 1, to: fire) ?? fire }
        let due = tasks.filter { task in
            task.dueTime == nil && task.due.map { calendar.startOfDay(for: $0) <= calendar.startOfDay(for: fire) } == true
        }
        guard !due.isEmpty else { return nil }
        return TaskReminder(id: "summary", fire: fire, title: due.count == 1 ? "1 task due" : "\(due.count) tasks due",
                            body: due.prefix(3).map { $0.label.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · "))
    }

    /// `label · 15:00`, or `Open task at 15:00` for a task without words
    /// (task-reminders.ts `punctualReminderBody`).
    static func body(words: String, time: String) -> String {
        let label = words.trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? "Open task at \(time)" : "\(label) · \(time)"
    }
}
