import SwiftUI

/// The calendar layout (collection-calendar.tsx): a month of weeks, each
/// note on the day its date field holds; arrows move a month, Today comes
/// back. Notes without a date are counted under the grid.
struct CollectionCalendar: View {
    let rows: [TypeRow]
    let field: SchemaProperty
    @Environment(MacSession.self) private var session
    @State private var month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()

    private static let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.firstWeekday = 2
        return c
    }()

    var body: some View {
        let byDay = Dictionary(grouping: rows.compactMap { row in TypeLens.day(TypeLens.cell(row, field).text).map { ($0, row) } }, by: \.0)
            .mapValues { $0.map(\.1) }
        let undated = rows.count - byDay.values.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space2) {
                Text(month.formatted(.dateTime.month(.wide).year())).font(MacTokens.headline).foregroundStyle(MacTokens.text)
                Spacer(minLength: 0)
                step("ChevronLeft", -1)
                Button("Today") { month = Self.calendar.dateInterval(of: .month, for: Date())?.start ?? Date() }
                    .buttonStyle(.plain).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                step("ChevronRight", 1)
            }
            HStack(spacing: MacTokens.space1) {
                ForEach(Array(Self.weekdays.enumerated()), id: \.offset) { _, name in
                    Text(name).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, MacTokens.space2)
                }
            }
            VStack(spacing: MacTokens.space1) {
                ForEach(weeks, id: \.self) { week in
                    HStack(alignment: .top, spacing: MacTokens.space1) {
                        ForEach(week, id: \.self) { day in
                            DayCell(day: day, inMonth: Self.calendar.isDate(day, equalTo: month, toGranularity: .month),
                                    rows: byDay[TypeViewsDay.key(day)] ?? [])
                        }
                    }
                }
            }
            if undated > 0 {
                Text("\(undated) without \(field.name.lowercased())").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
            }
        }
        .padding(.horizontal, NotesTable.inset)
        .padding(.top, MacTokens.space2)
    }

    private func step(_ icon: String, _ by: Int) -> some View {
        Button { month = Self.calendar.date(byAdding: .month, value: by, to: month) ?? month } label: {
            KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textSecondary).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static var weekdays: [String] {
        let symbols = calendar.shortWeekdaySymbols
        return Array(symbols[1...]) + [symbols[0]]
    }

    /// The weeks the month touches, Monday first.
    private var weeks: [[Date]] {
        let c = Self.calendar
        guard let first = c.dateInterval(of: .weekOfYear, for: month)?.start,
              let end = c.dateInterval(of: .month, for: month)?.end else { return [] }
        var weeks: [[Date]] = []
        var start = first
        while start < end {
            weeks.append((0..<7).compactMap { c.date(byAdding: .day, value: $0, to: start) })
            start = c.date(byAdding: .day, value: 7, to: start) ?? end
        }
        return weeks
    }
}

/// `YYYY-MM-DD` for a day, as the views store dates.
enum TypeViewsDay {
    static func key(_ day: Date) -> String { TypeLens.dayFormat.string(from: day) }
}

private struct DayCell: View {
    let day: Date
    let inMonth: Bool
    let rows: [TypeRow]
    @Environment(MacSession.self) private var session

    var body: some View {
        let today = Calendar.current.isDateInToday(day)
        VStack(alignment: .leading, spacing: 2) {
            Text(day.formatted(.dateTime.day()))
                .font(MacTokens.font(MacTokens.text2xs, today ? .semibold : .regular))
                .foregroundStyle(today ? MacTokens.textOnAccent : inMonth ? MacTokens.textSecondary : MacTokens.textMuted)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(today ? MacTokens.accentFill : .clear))
            ForEach(rows.prefix(3)) { row in
                Button { session.go(.note(row.note.path)) } label: {
                    // Narrow days still read the title: smaller type, two lines.
                    Text(row.note.displayTitle).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.text)
                        .lineLimit(2).truncationMode(.tail).multilineTextAlignment(.leading)
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MacTokens.surface))
                }
                .buttonStyle(.plain)
            }
            if rows.count > 3 {
                Text("+\(rows.count - 3) more").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).padding(.leading, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(MacTokens.space1)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(inMonth ? MacTokens.surfaceApp : .clear))
    }
}

/// The timeline layout (collection-timeline.tsx): a bar per note from its
/// start to its end date on a scale of days, zoomed by week, month or
/// quarter; today marked. Notes without dates are counted under it.
struct CollectionTimeline: View {
    let rows: [TypeRow]
    let fields: (start: SchemaProperty, end: SchemaProperty?)
    let zoom: SavedView.Zoom
    let change: (SavedView.Zoom) -> Void
    @Environment(MacSession.self) private var session

    private static let labelWidth: CGFloat = 200
    private static let rowHeight: CGFloat = 32

    var body: some View {
        let scale = Scale(rows: rows, fields: fields, zoom: zoom)
        let spans = scale.spans, undated = rows.count - spans.count
        let calendar = Calendar.current, today = scale.today, origin = scale.origin, days = scale.days, width = scale.width
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space1) {
                ForEach(SavedView.Zoom.allCases, id: \.self) { level in
                    Button { change(level) } label: {
                        Text(level.label).font(MacTokens.control)
                            .foregroundStyle(level == zoom ? MacTokens.text : MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space3).frame(height: 28)
                            .background(Capsule().fill(level == zoom ? MacTokens.surfaceActive : .clear))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 24)
                    ForEach(spans, id: \.0.id) { row, _ in
                        Text(row.note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                            .frame(width: Self.labelWidth, height: Self.rowHeight, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { session.go(.note(row.note.path)) }
                    }
                }
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        // Laid out with leading space, not offsets, so every
                        // bar is a plain row the scroll view measures.
                        VStack(alignment: .leading, spacing: 0) {
                            ZStack(alignment: .topLeading) {
                                ForEach(monthStarts(origin, days: days), id: \.self) { start in
                                    Text(start.formatted(.dateTime.month(.abbreviated).year(.twoDigits)))
                                        .font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
                                        .fixedSize()
                                        .padding(.leading, scale.x(start))
                                }
                                Color.clear.frame(width: 1, height: 1).padding(.leading, scale.x(today)).id("today")
                            }
                            .frame(height: 24, alignment: .topLeading)
                            ForEach(Array(spans.enumerated()), id: \.offset) { _, item in
                                let row = item.0, span = item.1
                                let length = CGFloat((calendar.dateComponents([.day], from: span.first, to: span.last).day ?? 0) + 1) * width
                                Button { session.go(.note(row.note.path)) } label: {
                                    Text(length > 60 ? row.note.displayTitle : "").font(MacTokens.secondary).foregroundStyle(MacTokens.textOnAccent)
                                        .lineLimit(1).padding(.horizontal, MacTokens.space2)
                                        .frame(width: max(length, 8), height: 22, alignment: .leading)
                                        .background(Capsule().fill(MacTokens.accentFill))
                                }
                                .buttonStyle(.plain)
                                .help(row.note.displayTitle)
                                .padding(.leading, scale.x(span.first))
                                .frame(height: Self.rowHeight)
                            }
                        }
                        .frame(width: CGFloat(days) * width, alignment: .topLeading)
                        .overlay(alignment: .topLeading) {
                            Capsule().fill(MacTokens.accent).frame(width: 2)
                                .padding(.leading, scale.x(today) + width / 2 - 1)
                                .allowsHitTesting(false)
                        }
                    }
                    .scrollIndicators(.automatic)
                    .onAppear { reader.scrollTo("today", anchor: .center) }
                    .onChange(of: zoom) { _, _ in reader.scrollTo("today", anchor: .center) }
                }
            }
            if undated > 0 {
                Text("\(undated) without \(fields.start.name.lowercased())").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
            }
        }
        .padding(.horizontal, NotesTable.inset)
        .padding(.top, MacTokens.space2)
    }

    /// Where the days fall: the first day drawn, how many, points per day.
    private struct Scale {
        let spans: [(TypeRow, (first: Date, last: Date))]
        let today: Date, origin: Date
        let days: Int
        let width: CGFloat

        init(rows: [TypeRow], fields: (start: SchemaProperty, end: SchemaProperty?), zoom: SavedView.Zoom) {
            let calendar = Calendar.current
            spans = rows.compactMap { row in TypeLens.span(row, start: fields.start, end: fields.end).map { (row, $0) } }
            today = calendar.startOfDay(for: Date())
            let earliest = min(spans.map(\.1.first).min() ?? today, today)
            let latest = max(spans.map(\.1.last).max() ?? today, today)
            origin = calendar.date(byAdding: .day, value: -zoom.margin, to: earliest) ?? earliest
            days = (calendar.dateComponents([.day], from: origin, to: latest).day ?? 0) + zoom.margin * 2
            width = CGFloat(zoom.dayWidth)
        }

        func x(_ date: Date) -> CGFloat { CGFloat(Calendar.current.dateComponents([.day], from: origin, to: date).day ?? 0) * width }
    }

    private func monthStarts(_ origin: Date, days: Int) -> [Date] {
        let calendar = Calendar.current
        guard let end = calendar.date(byAdding: .day, value: days, to: origin) else { return [] }
        var starts: [Date] = []
        var next = calendar.dateInterval(of: .month, for: origin)?.end ?? end
        while next < end {
            starts.append(next)
            next = calendar.date(byAdding: .month, value: 1, to: next) ?? end
        }
        return starts
    }
}
