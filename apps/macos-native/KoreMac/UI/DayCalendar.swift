import SwiftUI

/// The day rail's month (context-sidebar/day-calendar.tsx): ISO week numbers
/// down the side, Monday first, the open day on a soft tile, days of the
/// next and last month muted. A click opens that day.
struct DayCalendar: View {
    let day: Date
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var month: Date?

    /// ISO weeks, starting on the day Settings > Writing names.
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        calendar.firstWeekday = MacAppearance.weekStart.weekday
        return calendar
    }

    private static var weekdayNames: [String] {
        let names = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
        return (0..<7).map { names[($0 + calendar.firstWeekday - 1) % 7] }
    }

    var body: some View {
        let calendar = Self.calendar
        let shown = month ?? Self.startOfMonth(day)
        VStack(spacing: 0) {
            HStack {
                Text(shown.formatted(.dateTime.month(.wide).year()))
                    .font(MacTokens.font(MacTokens.textSm, .semibold))
                    .foregroundStyle(MacTokens.text)
                Spacer()
                StripButton(icon: "ChevronLeft", help: "Previous month") { month = calendar.date(byAdding: .month, value: -1, to: shown) }
                StripButton(icon: "CalendarDays", help: "Jump to today") { month = nil; session.go(.today) }
                StripButton(icon: "ChevronRight", help: "Next month") { month = calendar.date(byAdding: .month, value: 1, to: shown) }
            }
            .padding(.horizontal, MacTokens.space4)
            .padding(.vertical, MacTokens.space2)
            Grid(horizontalSpacing: 0, verticalSpacing: 2) {
                GridRow {
                    Color.clear.frame(width: 24, height: 1)
                    ForEach(Self.weekdayNames, id: \.self) { name in
                        Text(name)
                            .font(MacTokens.font(MacTokens.textXs, .medium))
                            .foregroundStyle(MacTokens.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                }
                ForEach(Self.weeks(of: shown), id: \.self) { monday in
                    GridRow {
                        Text("\(calendar.component(.weekOfYear, from: monday))")
                            .font(MacTokens.font(MacTokens.text2xs))
                            .foregroundStyle(MacTokens.textMuted)
                            .frame(width: 24)
                        ForEach(0..<7, id: \.self) { offset in
                            let date = calendar.date(byAdding: .day, value: offset, to: monday) ?? monday
                            DayCell(date: date, inMonth: calendar.isDate(date, equalTo: shown, toGranularity: .month),
                                    open: calendar.isDate(date, inSameDayAs: day)) {
                                session.go(calendar.isDateInToday(date) ? .today : .day(date))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, MacTokens.space3)
        }
        .onChange(of: day) { month = nil }
    }

    static func startOfMonth(_ date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    /// The first day of every week that touches the month.
    static func weeks(of month: Date) -> [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: month),
              let last = calendar.date(byAdding: .day, value: range.count - 1, to: month),
              var monday = calendar.dateInterval(of: .weekOfYear, for: month)?.start else { return [] }
        var out: [Date] = []
        while monday <= last {
            out.append(monday)
            monday = calendar.date(byAdding: .day, value: 7, to: monday) ?? last.addingTimeInterval(86_400)
        }
        return out
    }
}

private struct DayCell: View {
    let date: Date
    let inMonth: Bool
    let open: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("\(Calendar.current.component(.day, from: date))")
                .font(MacTokens.font(MacTokens.textXs, open ? .semibold : .regular))
                .foregroundStyle(open ? MacTokens.textOnAccent : inMonth ? MacTokens.text : MacTokens.textMuted.opacity(0.6))
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .frame(height: MacTokens.rowSingle)
                // The open day is the accent's one solid mark (§4 today).
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(open ? MacTokens.accentFill : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}

/// The week the day sits in, as a card that opens its weekly note.
struct WeekCard: View {
    let week: IsoWeek
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var hovering = false

    var body: some View {
        Button { session.go(.note(week.path)) } label: {
            HStack(spacing: MacTokens.space3) {
                KoreIcon(name: "Calendar", size: 16).foregroundStyle(MacTokens.textSecondary)
                // One line: the week, then its days and state in meta.
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    Text(week.title).font(MacTokens.row).foregroundStyle(MacTokens.text)
                    Text("\(week.range.replacingOccurrences(of: #", \d{4}$"#, with: "", options: .regularExpression)) · \(store.exists(week.path) ? "Planned" : "Not started")")
                        .font(MacTokens.meta)
                        .foregroundStyle(MacTokens.textMuted)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(height: MacTokens.rowDouble - MacTokens.space1)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onHover { hovering = $0 }
    }
}
