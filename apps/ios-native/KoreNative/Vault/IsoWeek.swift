import Foundation

/// An ISO week (Monday to Sunday, in the year that holds its Thursday) and
/// its note, `weekly/2026-W47.md`: the same file the Mac app and Obsidian's
/// Periodic Notes use (`weeklyPath` in packages/core/src/graph/weekly.ts).
struct IsoWeek: Equatable {
    let year: Int
    let week: Int

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }()

    init(date: Date) {
        let parts = Self.calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        year = parts.yearForWeekOfYear ?? 1970
        week = parts.weekOfYear ?? 1
    }

    /// The week a `weekly/YYYY-Www.md` path names; nil for any other path
    /// and for a week the year does not have (`2026-W60`).
    init?(path: String) {
        guard path.hasPrefix("weekly/"), path.hasSuffix(".md") else { return nil }
        let key = path.dropFirst("weekly/".count).dropLast(3)
        let parts = key.split(separator: "-")
        guard parts.count == 2, parts[1].hasPrefix("W"), let year = Int(parts[0]), let week = Int(parts[1].dropFirst()) else { return nil }
        var components = DateComponents()
        components.yearForWeekOfYear = year
        components.weekOfYear = week
        components.weekday = 2
        guard let monday = Self.calendar.date(from: components) else { return nil }
        let resolved = IsoWeek(date: monday)
        guard resolved.year == year, resolved.week == week else { return nil }
        self = resolved
    }

    var key: String { String(format: "%04d-W%02d", year, week) }
    var path: String { "weekly/\(key).md" }
    var title: String { "Week \(week)" }

    var summary: NoteSummary {
        NoteSummary(path: path, title: title, preview: "", modified: .now, folder: "weekly")
    }

    var start: Date {
        var components = DateComponents()
        components.yearForWeekOfYear = year
        components.weekOfYear = week
        components.weekday = 2
        return Self.calendar.date(from: components) ?? .now
    }

    var days: [Date] { (0..<7).compactMap { Self.calendar.date(byAdding: .day, value: $0, to: start) } }

    /// What the week's empty note asks: this week and later ones for words,
    /// a past one nothing any more.
    func prompt(now: Date = .now) -> String {
        start < IsoWeek(date: now).start ? "Nothing written this week" : "What matters this week?"
    }

    func adding(weeks: Int) -> IsoWeek {
        IsoWeek(date: Self.calendar.date(byAdding: .day, value: weeks * 7, to: start) ?? start)
    }

    /// `Dec 1 – 7, 2026`, as Kore's `formatWeekRange`, in the phone's
    /// locale (`7–13 Dec 2026` in British English). An interval format, so a
    /// same-month week never prints a bare "day and year" pattern.
    var range: String {
        (start..<(days.last ?? start)).formatted(.interval.month(.abbreviated).day().year())
    }
}
