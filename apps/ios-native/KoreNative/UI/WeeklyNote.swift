import SwiftUI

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

    func adding(weeks: Int) -> IsoWeek {
        IsoWeek(date: Self.calendar.date(byAdding: .day, value: weeks * 7, to: start) ?? start)
    }

    /// `Dec 1 – 7, 2026`, as Kore's `formatWeekRange`.
    var range: String {
        let first = start, last = days.last ?? start
        let calendar = Self.calendar
        if !calendar.isDate(first, equalTo: last, toGranularity: .year) {
            return "\(first.formatted(.dateTime.month(.abbreviated).day().year())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
        }
        if !calendar.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
        }
        return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.day().year()))"
    }
}

extension Notification.Name {
    /// object: a `Date`. Shows that day in the Daily tab.
    static let koreOpenDay = Notification.Name("koreOpenDay")
    /// object: a tag. Shows All notes filtered by it.
    static let koreOpenTag = Notification.Name("koreOpenTag")
}

/// The top of a weekly note, in the daily subject's grammar: `Week 47` over
/// its dates, the previous and next week, then the seven days (a tap opens
/// that day in Daily; a dot marks days that have a note). The days are drawn
/// from the week, never written into the file.
struct WeekHeader: View {
    let week: IsoWeek
    let model: NoteChromeModel

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let thisWeek = IsoWeek(date: today)
        VStack(alignment: .leading, spacing: Tokens.space3) {
            HStack(alignment: .top, spacing: Tokens.space3) {
                VStack(alignment: .leading, spacing: Tokens.space1) {
                    Text(week.title)
                        .font(.inter(Tokens.subjectSize, .bold))
                        .kerning(-0.02 * Tokens.subjectSize)
                        .foregroundStyle(Color(token: Tokens.text))
                    Text(week.range)
                        .font(.inter(15))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
                Spacer(minLength: Tokens.space2)
                HStack(spacing: Tokens.space1) {
                    step("ChevronLeft", label: "Previous week", to: week.adding(weeks: -1))
                    Button { model.openNote(thisWeek.summary) } label: {
                        Text("This week")
                            .font(.inter(14, .semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(Color(token: week == thisWeek ? Tokens.textMuted : Tokens.accent))
                            .padding(.horizontal, Tokens.space3)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(PressScaleStyle())
                    .disabled(week == thisWeek)
                    step("ChevronRight", label: "Next week", to: week.adding(weeks: 1))
                }
            }
            HStack(spacing: Tokens.space1) {
                ForEach(week.days, id: \.self) { day in dayCard(day, today: today) }
            }
        }
        .padding(.horizontal, Tokens.space5)
        .padding(.top, Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ icon: String, label: String, to target: IsoWeek) -> some View {
        Button { model.openNote(target.summary) } label: {
            KoreIcon(name: icon, size: 18)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }

    private func dayCard(_ day: Date, today: Date) -> some View {
        let isToday = Calendar.current.isDate(day, inSameDayAs: today)
        let noted = model.vault.map { FileManager.default.fileExists(atPath: $0.url(for: DailyLayout.load(root: $0.root).path(for: day)).path) } ?? false
        return Button {
            NotificationCenter.default.post(name: .koreOpenDay, object: day)
        } label: {
            VStack(spacing: Tokens.space1) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.inter(11, .medium))
                    .foregroundStyle(Color(token: isToday ? Tokens.accent : Tokens.textMuted))
                Text(day.formatted(.dateTime.day()))
                    .font(.inter(17, .semibold))
                    .foregroundStyle(Color(token: isToday ? Tokens.accent : Tokens.text))
                Circle()
                    .fill(Color(token: noted ? Tokens.textMuted : .clear))
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: isToday ? Tokens.accentSoft : Tokens.surfaceHover)))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted) + (noted ? ", has a daily note" : ""))
    }
}
