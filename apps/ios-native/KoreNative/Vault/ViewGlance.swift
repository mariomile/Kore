import Foundation

/// What a view shows, drawn small: how many notes it keeps and the first of
/// them in its layout. The cards that offer a view draw it.
struct ViewGlance: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        let title: String
        let color: OptionColor?
    }

    struct Lane: Equatable, Sendable {
        let color: OptionColor?
        let cards: Int
    }

    /// A bar, in parts of the picture's width.
    struct Bar: Equatable, Sendable {
        let start: Double
        let width: Double
    }

    enum Picture: Equatable, Sendable {
        case lines([Line])
        case lanes([Lane])
        case cards(Int)
        /// Four weeks of days, true where a note falls.
        case days([Bool])
        case bars([Bar])
    }

    let count: Int
    let picture: Picture

    /// `rows` are the type's notes with their fields.
    init(_ view: SavedView, of rows: [TypeRow], properties: [SchemaProperty], today: Date = Date(), calendar: Calendar = .current) {
        let kept = TypeLens.sort(TypeLens.filter(rows, view.filters, match: view.match, properties: properties), view.sorts, properties: properties)
        count = kept.count
        let lines = Picture.lines(Self.lines(kept, properties))
        picture = switch view.noteLayout {
        case .board: Self.lanes(kept, by: view.group, properties).map(Picture.lanes) ?? lines
        case .grid: .cards(min(kept.count, 6))
        case .calendar: TypeLens.dateField(properties).map { .days(Self.days(kept, $0, today: today, calendar: calendar)) } ?? lines
        case .timeline: TypeTimelineLayout.fields(properties, start: view.start, end: view.end).map { .bars(Self.bars(kept, $0)) } ?? lines
        case .table, .list: lines
        }
    }

    private static func lines(_ rows: [TypeRow], _ properties: [SchemaProperty]) -> [Line] {
        let choice = TypeLens.choiceField(properties)
        let colors = choice?.shownColors ?? [:]
        return rows.prefix(4).map { row in
            let option = choice.map { TypeLens.cell(row, $0).text } ?? ""
            return Line(title: row.note.displayTitle, color: option.isEmpty ? nil : OptionColor.of(option, colors: colors))
        }
    }

    private static func lanes(_ rows: [TypeRow], by key: String?, _ properties: [SchemaProperty]) -> [Lane]? {
        let fields = TypeBoardLayout.groupable(properties)
        guard let field = fields.first(where: { $0.key == key }) ?? fields.first else { return nil }
        var lanes = TypeBoardLayout.lanes(rows, by: field)
        if lanes.count > 1, lanes.last?.rows.isEmpty == true { lanes.removeLast() }
        return lanes.prefix(4).map { Lane(color: $0.color, cards: min($0.rows.count, 4)) }
    }

    /// The four weeks from this one, or from the week of the note nearest to
    /// today when these hold none.
    private static func days(_ rows: [TypeRow], _ field: SchemaProperty, today: Date, calendar: Calendar) -> [Bool] {
        let days = Set(rows.compactMap { TypeLens.day(TypeLens.cell($0, field).text) })
        func weeks(from day: Date) -> [Bool] {
            let back = (calendar.component(.weekday, from: day) - calendar.firstWeekday + 7) % 7
            return (0..<28).map { days.contains(TypeLens.dayFormat.string(from: calendar.date(byAdding: .day, value: $0 - back, to: day)!)) }
        }
        let shown = weeks(from: today)
        guard !shown.contains(true) else { return shown }
        let nearest = days.compactMap(TypeLens.dayFormat.date(from:)).min { abs($0.timeIntervalSince(today)) < abs($1.timeIntervalSince(today)) }
        return nearest.map(weeks) ?? shown
    }

    private static func bars(_ rows: [TypeRow], _ fields: TypeTimelineLayout.Fields) -> [Bar] {
        let spans = Array(rows.lazy.compactMap { TypeTimelineLayout.span($0, fields) }.prefix(5))
        guard let first = spans.map(\.first).min() else { return [] }
        let starts = spans.map { $0.first.timeIntervalSince(first) / 86_400 }
        let length = max(1, zip(starts, spans).map { $0 + Double($1.days) }.max() ?? 1)
        return zip(starts, spans).map { start, span in
            // A day among months still shows.
            let width = max(0.12, Double(span.days) / length)
            return Bar(start: min(start / length, 1 - width), width: width)
        }
    }
}

extension VaultStore {
    /// Every view of `type` drawn small, by its id; "All notes" by "".
    /// Read again only once the vault has changed: the slash menu asks at
    /// every opening, and a big type is thousands of files.
    func glances(of type: NoteType) async -> [String: ViewGlance] {
        let revision = revision
        if let read = glancesRead[type.key], read.revision == revision { return await read.glances.value }
        let glances = Task {
            await reading(type) { rows in
                Dictionary(([.allNotes] + type.views).map { ($0.id, ViewGlance($0, of: rows, properties: type.properties)) }, uniquingKeysWith: { first, _ in first })
            }
        }
        glancesRead[type.key] = (revision, glances)
        return await glances.value
    }
}
