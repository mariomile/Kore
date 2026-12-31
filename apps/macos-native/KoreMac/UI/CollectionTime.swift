import SwiftUI

/// The calendar layout (collection-calendar.tsx): a month of weeks, each
/// note on the day its date field holds; arrows move a month, Today comes
/// back. Notes without a date are counted under the grid.
struct CollectionCalendar: View {
    let rows: [TypeRow]
    let field: SchemaProperty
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
                step("ChevronLeft", -1, "Previous month")
                Button("Today") { month = Self.calendar.dateInterval(of: .month, for: Date())?.start ?? Date() }
                    .buttonStyle(.korePlain).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                step("ChevronRight", 1, "Next month")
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
                                    rows: byDay[TypeLens.dayFormat.string(from: day)] ?? [])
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

    private func step(_ icon: String, _ by: Int, _ name: String) -> some View {
        Button { month = Self.calendar.date(byAdding: .month, value: by, to: month) ?? month } label: {
            KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textSecondary).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .iconHelp(name)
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
                    // Narrow days still read the title's start: smaller type.
                    Text(row.note.displayTitle).font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.text)
                        .lineLimit(1).truncationMode(.tail)
                        .flyingTitle(row.id, row.note.displayTitle, look: .init(font: MacTokens.font(MacTokens.text2xs, .medium)))
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(MacTokens.surface))
                }
                .buttonStyle(.korePlain)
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
    let fields: TypeTimelineLayout.Fields
    let zoom: SavedView.Zoom
    let change: (SavedView.Zoom) -> Void
    @Environment(MacSession.self) private var session
    /// Scrolled by offset, as the iPhone's TypeTimeline: opens with today a
    /// quarter in, again on every zoom.
    @State private var position = ScrollPosition(edge: .leading)
    @State private var viewport: CGFloat = 0

    private static let labelWidth: CGFloat = 160
    private static let rowHeight: CGFloat = 32
    private static let headerHeight = CollectionTimelineHeader.height
    private let calendar = Calendar.current

    var body: some View {
        // The shared layout (Kore's timeline-layout.ts): bars, window, today.
        let bars = rows.compactMap { row in TypeTimelineLayout.span(row, fields).map { (row, $0) } }
        let today = calendar.startOfDay(for: .now)
        let window = TypeTimelineLayout.window(bars.map(\.1), zoom: zoom, today: today, calendar: calendar)
        let dayWidth = CGFloat(zoom.dayWidth)
        let todayX = (CGFloat(days(window.start, today)) + 0.5) * dayWidth
        let height = Self.headerHeight + CGFloat(bars.count) * Self.rowHeight
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space1) {
                ForEach(SavedView.Zoom.allCases, id: \.self) { level in
                    Button { change(level) } label: {
                        Text(level.label).font(MacTokens.control)
                            .foregroundStyle(level == zoom ? MacTokens.text : MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space3).frame(height: 28)
                            .background(Capsule().fill(level == zoom ? MacTokens.surfaceActive : .clear))
                    }
                    .buttonStyle(.korePlain)
                }
                Spacer(minLength: 0)
                Button { withAnimation(MacTokens.smooth) { position.scrollTo(x: max(0, todayX - viewport / 4)) } } label: {
                    Text("Today").font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                        .padding(.horizontal, MacTokens.space3).frame(height: 28)
                        .background(Capsule().fill(MacTokens.surfaceHover))
                }
                .buttonStyle(.korePlain)
            }
            if bars.isEmpty {
                Text(TypeTimelineLayout.emptyLine(field: fields.start.name)).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
            } else {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: Self.headerHeight)
                        ForEach(bars, id: \.0.id) { row, _ in
                            Text(row.note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                                .flyingTitle(row.id, row.note.displayTitle, look: .init(font: MacTokens.row))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Self.rowHeight)
                                .contentShape(Rectangle())
                                .onTapGesture { session.go(.note(row.note.path)) }
                        }
                    }
                    .frame(width: Self.labelWidth)
                    ScrollView(.horizontal) {
                        ZStack(alignment: .topLeading) {
                            weekLines(window.days / 7, week: 7 * dayWidth, height: height)
                            CollectionTimelineHeader(start: window.start, days: window.days, zoom: zoom, todayX: todayX)
                            Rectangle().fill(MacTokens.accent).frame(width: 1.5, height: height - Self.headerHeight)
                                .offset(x: todayX - 0.75, y: Self.headerHeight)
                                .allowsHitTesting(false)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(bars, id: \.0.id) { row, span in
                                    bar(row, span, x: CGFloat(days(window.start, span.first)) * dayWidth, dayWidth: dayWidth)
                                }
                            }
                            .padding(.top, Self.headerHeight)
                        }
                        .frame(width: CGFloat(window.days) * dayWidth, height: height, alignment: .topLeading)
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                    // A scroll bar that always shows comes a pass after the bars: its room is there from the first.
                    .frame(height: height + NSScroller.shownWidth)
                    .scrollPosition($position)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewport = $0 }
                    .onAppear { position.scrollTo(x: max(0, todayX - viewport / 4)) }
                    .onChange(of: viewport) { old, _ in if old == 0 { position.scrollTo(x: max(0, todayX - viewport / 4)) } }
                    .onChange(of: zoom) { position.scrollTo(x: max(0, todayX - viewport / 4)) }
                }
            }
            let undated = rows.count - bars.count
            if undated > 0 {
                Text(TypeCalendarLayout.undatedLine(undated, field: fields.start.name)).font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
            }
        }
        .padding(.horizontal, NotesTable.inset)
        .padding(.top, MacTokens.space2)
    }

    /// A hairline at every week's start, drawn as one shape.
    private func weekLines(_ weeks: Int, week: CGFloat, height: CGFloat) -> some View {
        Path { path in
            for index in 0..<weeks {
                path.addRect(CGRect(x: CGFloat(index) * week, y: Self.headerHeight, width: 1, height: height - Self.headerHeight))
            }
        }
        .fill(MacTokens.border)
        .allowsHitTesting(false)
    }

    private func bar(_ row: TypeRow, _ span: TypeTimelineLayout.Span, x: CGFloat, dayWidth: CGFloat) -> some View {
        let length = max(CGFloat(span.days) * dayWidth, 8)
        let days = span.startText == span.endText ? span.startText : "\(span.startText) to \(span.endText)"
        return HStack(spacing: 0) {
            Color.clear.frame(width: x, height: 1)
            Button { session.go(.note(row.note.path)) } label: {
                Text(length > 60 ? row.note.displayTitle : "").font(MacTokens.secondary).foregroundStyle(MacTokens.textOnAccent)
                    .lineLimit(1).padding(.horizontal, MacTokens.space2)
                    .frame(width: length, height: 22, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.accentFill))
            }
            .buttonStyle(.korePlain)
            // A short bar shows no words.
            .accessibilityLabel("\(row.note.displayTitle), \(days)")
            .help("\(row.note.displayTitle), \(days)")
        }
        .frame(height: Self.rowHeight)
    }

    private func days(_ from: Date, _ to: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }
}
