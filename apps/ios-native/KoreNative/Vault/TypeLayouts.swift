import Foundation

/// The board, calendar and timeline of a type page, as Kore lays them out
/// (apps/desktop/src/components/all-notes/collection-board.tsx,
/// collection-calendar.tsx, lib/tags/timeline-layout.ts).

/// One column of a board: its label, the value a card takes when moved in
/// (nil clears the field), the option colour of its pill, and its cards.
struct BoardLane: Identifiable, Equatable {
    let label: String
    let commit: FrontmatterValue?
    /// The pill's option colour, nil for a neutral lane.
    let color: OptionColor?
    var rows: [TypeRow]
    var id: String { label }

    static func == (a: BoardLane, b: BoardLane) -> Bool {
        a.label == b.label && a.commit == b.commit && a.color == b.color && a.rows.map(\.id) == b.rows.map(\.id)
    }
}

extension SavedView.Layout {
    /// Whether a type with these fields can be drawn so: a board needs a
    /// field to lane by, a calendar and a timeline a date.
    func fits(_ properties: [SchemaProperty]) -> Bool {
        switch self {
        case .board: !TypeBoardLayout.groupable(properties).isEmpty
        case .calendar, .timeline: TypeLens.dateField(properties) != nil
        case .table, .list, .grid: true
        }
    }
}

enum TypeBoardLayout {
    /// The fields a board can lane by, in schema order.
    static func groupable(_ properties: [SchemaProperty]) -> [SchemaProperty] {
        properties.filter { TypeLens.boardGroupable.contains($0.type) }
    }

    /// The fields a table or timeline can group by.
    static func tableGroupable(_ properties: [SchemaProperty]) -> [SchemaProperty] {
        properties.filter { TypeLens.tableGroupable.contains($0.type) }
    }

    /// The lanes of `rows` by `property` (Kore's boardColumns): declared
    /// options first, stray values after in the order met, one lane per
    /// linked note A to Z, and "No <Name>" always last.
    static func lanes(_ rows: [TypeRow], by property: SchemaProperty) -> [BoardLane] {
        let none = "No \(property.name)"
        var lanes: [BoardLane]
        var empty: [TypeRow] = []
        switch property.type {
        case "checkbox":
            var on: [TypeRow] = [], off: [TypeRow] = []
            for row in rows {
                if TypeLens.cell(row, property).checked { on.append(row) } else { off.append(row) }
            }
            return [BoardLane(label: "\(property.name) \u{2713}", commit: .bool(true), color: nil, rows: ranked(on)),
                    BoardLane(label: none, commit: .bool(false), color: nil, rows: ranked(off))]
        case "multiselect":
            var order = property.options
            var members: [String: [TypeRow]] = [:]
            for row in rows {
                let items = (row.values[property.key]?.items ?? []).filter { !$0.isEmpty }
                if items.isEmpty { empty.append(row); continue }
                for item in items {
                    if !order.contains(item) { order.append(item) }
                    members[item, default: []].append(row)
                }
            }
            let colors = property.shownColors
            lanes = order.map { BoardLane(label: $0, commit: .string($0), color: OptionColor.of($0, colors: colors), rows: ranked(members[$0] ?? [])) }
        case "relation", "person":
            var raw: [String: String] = [:]
            var members: [String: [TypeRow]] = [:]
            for row in rows {
                guard case let .string(s)? = row.values[property.key], !s.isEmpty else { empty.append(row); continue }
                let label = TypeLens.linkLabel(s)
                if raw[label] == nil { raw[label] = s }
                members[label, default: []].append(row)
            }
            lanes = raw.keys.sorted { $0.localizedCompare($1) == .orderedAscending }.map {
                BoardLane(label: $0, commit: .string(raw[$0]!), color: nil, rows: ranked(members[$0] ?? []))
            }
        default:
            var order = property.options
            var members: [String: [TypeRow]] = [:]
            for row in rows {
                let cell = TypeLens.cell(row, property)
                if cell.mismatch || cell.text.isEmpty { empty.append(row); continue }
                if !order.contains(cell.text) { order.append(cell.text) }
                members[cell.text, default: []].append(row)
            }
            let colored = property.type == "select" || property.type == "status", colors = property.shownColors
            lanes = order.map { BoardLane(label: $0, commit: .string($0), color: colored ? OptionColor.of($0, colors: colors) : nil, rows: ranked(members[$0] ?? [])) }
        }
        lanes.append(BoardLane(label: none, commit: nil, color: nil, rows: ranked(empty)))
        return lanes
    }

    /// Cards with an `order:` number first, lowest first; the rest after in
    /// the order they came.
    static func ranked(_ rows: [TypeRow]) -> [TypeRow] {
        let rank: (TypeRow) -> Double? = { row in
            guard let value = row.values["order"] else { return nil }
            if case let .number(n) = value { return n }
            return Double(value.text)
        }
        let withRank = rows.enumerated().compactMap { i, row in rank(row).map { (i, $0, row) } }
        let sorted = withRank.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1 }.map(\.2)
        return sorted + rows.filter { rank($0) == nil }
    }

    /// What `property` holds after moving `row` from one lane to another
    /// (Kore's laneMove); `.some(nil)` clears it, nil leaves the note alone.
    static func move(_ row: TypeRow, from: BoardLane, to: BoardLane, property: SchemaProperty) -> FrontmatterValue?? {
        guard from.label != to.label else { return nil }
        guard property.type == "multiselect" else { return .some(to.commit) }
        var list = (row.values[property.key]?.items ?? []).filter { $0 != from.label && $0 != to.label && !$0.isEmpty }
        if case let .string(s)? = to.commit { list.append(s) }
        return .some(list.isEmpty ? nil : .list(list))
    }

    /// The field a new card in `lane` starts with.
    static func starting(_ lane: BoardLane, property: SchemaProperty) -> [String: FrontmatterValue] {
        guard let commit = lane.commit else { return [:] }
        if property.type == "multiselect", case let .string(s) = commit { return [property.key: .list([s])] }
        return [property.key: commit]
    }
}

enum TypeCalendarLayout {
    /// The first date field, the one the calendar places notes by.
    static func dateProperty(_ properties: [SchemaProperty]) -> SchemaProperty? {
        properties.first { $0.type == "date" }
    }

    /// `YYYY-MM-DD` and nothing else.
    static func isCalendarDate(_ s: String) -> Bool {
        s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil && TypeLens.dayFormat.date(from: s) != nil
    }

    /// The rows by day, and how many have no day.
    static func byDay(_ rows: [TypeRow], _ property: SchemaProperty) -> (days: [String: [TypeRow]], undated: Int) {
        var days: [String: [TypeRow]] = [:]
        var undated = 0
        for row in rows {
            let cell = TypeLens.cell(row, property)
            if !cell.mismatch, isCalendarDate(cell.text) { days[cell.text, default: []].append(row) } else { undated += 1 }
        }
        return (days, undated)
    }

    /// The weeks a month shows, padded to whole weeks with the days of the
    /// months beside it.
    static func grid(month: Date, calendar: Calendar) -> [Date] {
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: month))!
        let days = calendar.range(of: .day, in: .month, for: start)!.count
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let total = Int((Double(lead + days) / 7).rounded(.up)) * 7
        return (0..<total).map { calendar.date(byAdding: .day, value: $0 - lead, to: start)! }
    }

    /// "1 note has no Due, so it shows in the table."
    static func undatedLine(_ count: Int, field: String) -> String {
        count == 1 ? "1 note has no \(field), so it shows in the table."
                   : "\(count) notes have no \(field), so they show in the table."
    }
}

enum TypeTimelineLayout {
    struct Fields: Equatable {
        let start: SchemaProperty
        let end: SchemaProperty?
    }

    struct Span: Equatable {
        let row: String
        /// Days from the window's first day.
        let first: Date
        let days: Int
        let startText: String
        let endText: String
    }

    /// Which date fields a bar runs between (Kore's timelineFieldsOf).
    static func fields(_ properties: [SchemaProperty], start: String? = nil, end: String? = nil) -> Fields? {
        let dates = properties.filter { $0.type == "date" }
        guard !dates.isEmpty else { return nil }
        func named(_ pattern: String, _ p: SchemaProperty) -> Bool {
            [p.key, p.name].contains { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        }
        let startPattern = #"^(?:start|starts|begin|from|inizio|dal|kickoff)\b"#
        let endPattern = #"^(?:end|ends|finish|to|until|fine|al|due|deadline|scadenza)\b"#
        let first = dates.first { $0.key == start } ?? dates.first { named(startPattern, $0) } ?? dates[0]
        var last = dates.first { $0.key == end && $0.key != first.key }
            ?? dates.first { $0.key != first.key && named(endPattern, $0) }
        if last == nil, let i = dates.firstIndex(where: { $0.key == first.key }), i + 1 < dates.count { last = dates[i + 1] }
        if last?.key == first.key { last = nil }
        return Fields(start: first, end: last)
    }

    /// A row's bar, nil when it has neither date.
    static func span(_ row: TypeRow, _ fields: Fields) -> Span? {
        func day(_ p: SchemaProperty?) -> (Date, String)? {
            guard let p else { return nil }
            let text = String(TypeLens.cell(row, p).text.prefix(10))
            return TypeLens.dayFormat.date(from: text).map { ($0, text) }
        }
        let startDay = day(fields.start), endDay = day(fields.end)
        guard let first = startDay ?? endDay else { return nil }
        let last = endDay.map { $0.0 >= first.0 ? $0 : first } ?? first
        let days = (Calendar(identifier: .gregorian).dateComponents([.day], from: first.0, to: last.0).day ?? 0) + 1
        return Span(row: row.id, first: first.0, days: max(days, 1), startText: first.1, endText: last.1)
    }

    /// The days the timeline shows: every bar (or today) with the zoom's
    /// margin on each side, from a week's start, in whole weeks.
    static func window(_ spans: [Span], zoom: SavedView.Zoom, today: Date, calendar: Calendar) -> (start: Date, days: Int) {
        let earliest = spans.map(\.first).min() ?? today
        let latest = spans.map { calendar.date(byAdding: .day, value: $0.days - 1, to: $0.first)! }.max() ?? today
        let from = calendar.date(byAdding: .day, value: -zoom.margin, to: min(earliest, today))!
        let to = calendar.date(byAdding: .day, value: zoom.margin, to: max(latest, today))!
        let back = (calendar.component(.weekday, from: from) - calendar.firstWeekday + 7) % 7
        let start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -back, to: from)!)
        let span = (calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: to)).day ?? 0) + 1
        return (start, Int((Double(span) / 7).rounded(.up)) * 7)
    }

    /// "No notes have a Start yet."
    static func emptyLine(field: String) -> String { "No notes have a \(field) yet." }
}
