import Foundation

/// Rows that share a label: Pinned, Today, Yesterday, Last 7 days, a month.
struct DayGroup<Item> {
    let label: String
    var items: [Item]
}

/// A list sorted by date, cut into groups of days. The order of the rows is
/// the list's own: a group is a run of rows with one label.
enum DayGroups {
    static let pinned = "Pinned", yesterday = "Yesterday", lastDays = "Last 7 days"

    static func of<Item>(_ items: [Item], now: Date = .now, calendar: Calendar = .current,
                         date: (Item) -> Date, pinned: (Item) -> Bool = { _ in false }) -> [DayGroup<Item>] {
        var labels = Labels(now: now, calendar: calendar)
        var groups: [DayGroup<Item>] = []
        for item in items {
            let label = pinned(item) ? Self.pinned : labels.label(date(item))
            if groups.last?.label == label {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append(DayGroup(label: label, items: [item]))
            }
        }
        return groups
    }

    /// The label of a date. The bounds are worked out once and the last month
    /// is kept, so a list of thousands costs a few comparisons a row.
    private struct Labels {
        private let calendar: Calendar
        private let today: Date, yesterday: Date, week: Date
        private let thisYear: Int
        private var month: (span: DateInterval, name: String)?

        init(now: Date, calendar: Calendar) {
            self.calendar = calendar
            today = calendar.startOfDay(for: now)
            yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
            week = calendar.date(byAdding: .day, value: -6, to: today) ?? today
            thisYear = calendar.component(.year, from: now)
        }

        mutating func label(_ date: Date) -> String {
            if date >= today { return "Today" }
            if date >= yesterday { return DayGroups.yesterday }
            if date >= week { return DayGroups.lastDays }
            // The end of an interval is the first moment of the next month.
            if let month, date >= month.span.start, date < month.span.end { return month.name }
            guard let span = calendar.dateInterval(of: .month, for: date) else { return "Earlier" }
            let name = DatePrefs.monthName(date, year: calendar.component(.year, from: date) != thisYear)
            month = (span, name)
            return name
        }
    }
}

/// The sentence a row shows under or beside a title.
enum PreviewLine {
    /// The opening line without its tags: those that lead or close it go,
    /// one said in the middle of a sentence stays as its word.
    static func withoutTags(_ preview: String) -> String {
        guard preview.utf8.contains(UInt8(ascii: "#")) else { return preview }
        var words = preview.split(separator: " ", omittingEmptySubsequences: true)
        guard words.contains(where: isTag) else { return preview }
        words = Array(words.drop(while: isTag))
        while let last = words.last, isTag(last) { words.removeLast() }
        return words.map { isTag($0) ? String($0.dropFirst()) : String($0) }.joined(separator: " ")
    }

    /// `#name`, maybe followed by a comma or the sentence's end. The tag
    /// grammar: a letter, then letters, digits, `/`, `_`, `-`.
    private static func isTag(_ word: Substring) -> Bool {
        guard word.first == "#" else { return false }
        var name = word.dropFirst()
        while let last = name.last, ",.;:!?".contains(last) { name = name.dropLast() }
        guard name.first?.isLetter == true else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || "/_-".contains($0) }
    }
}
