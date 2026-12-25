import Foundation

extension TaskReminders {
    /// `label · 15:00`, or `Open task at 15:00` for a task without words
    /// (task-reminders.ts `punctualReminderBody`).
    static func body(words: String, time: String) -> String {
        let label = words.trimmingCharacters(in: .whitespaces)
        return label.isEmpty ? "Open task at \(time)" : "\(label) · \(time)"
    }
}
