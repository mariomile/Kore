import Foundation

/// A block of lines moved to a day's note, on the iPhone's week strip and the
/// Mac's sidebar calendar: how it reads there, and the words that say so.
enum DayMove {
    /// "Friday" this week and next, else "Dec 18".
    static func name(of day: Date) -> String {
        let english = Locale(identifier: "en_US")
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: day).day ?? 99
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow" }
        if (-6...6).contains(days) { return day.formatted(Date.FormatStyle(locale: english).weekday(.wide)) }
        return DatePrefs.shortDate(day)
    }

    /// The moving lines as they go into the day: indented as a top-level
    /// block, and a task's due date, if it had one, becomes that day.
    static func block(_ text: String, for day: Date) -> String {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let indent = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        lines = lines.map { String($0.dropFirst(min(indent, $0.prefix { $0 == " " || $0 == "\t" }.count))) }
        if let first = lines.first, TaskDates.due(first) != nil {
            lines[0] = TaskDates.settingDue(day, in: first)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The moved block's first line as words, for the Undo pill: no list,
    /// task, number, heading or quote marker.
    static func words(of block: String) -> String {
        let first = block.components(separatedBy: "\n").first ?? ""
        return first.replacingOccurrences(of: #"^\s*(?:> |(?:[-*+] (?:\#(TaskMarks.box) )?|\d+[.)] )?(?:#{1,6} )?)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The header while a block is carried: "Move to Fri, Dec 11", the
    /// weekday and compact date Tauri's strip shows.
    static func label(of day: Date) -> String {
        DatePrefs.weekdayShortDate(day)
    }
}
