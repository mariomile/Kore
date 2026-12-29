import SwiftUI

/// The first notes of a block in its view's layout: a preview, each a tap
/// from its page.
struct CollectionEmbedRows: View {
    let rows: [TypeRow]
    let properties: [SchemaProperty]
    let lens: SavedView
    /// Every note, not the first ones alone.
    let showsAll: Bool
    let setZoom: (SavedView.Zoom) -> Void
    let open: (NoteSummary) -> Void
    private let laneCards = 4

    private var shown: [SchemaProperty] { properties.filter { lens.hidden?.contains($0.key) != true } }

    var body: some View {
        switch lens.noteLayout.fits(properties) ? lens.noteLayout : .table {
        case .board: board
        case .calendar: calendar
        case .timeline: timeline
        case .grid: grid
        default: table
        }
    }

    /// The type page's table, edge to edge in the card: its first notes, a
    /// tap opening each.
    private var table: some View {
        let limit = showsAll ? rows.count : CollectionEmbedView.preview
        let plot = TypeTablePlot(rows: rows, properties: properties, lens: lens, hidden: Set(lens.hidden ?? []),
                                 folded: [], frozen: "", widths: TypeTablePlot.widths(shown, Array(rows.prefix(limit))))
        var room = limit
        // The first notes, each under its group's head.
        let lines = plot.lines.prefix { line in
            guard case .note = line else { return room > 0 }
            room -= 1
            return room >= 0
        }
        return ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    headCell("Title", width: TypeTablePlot.titleWidth, alignment: .leading, lead: Tokens.space3)
                    ForEach(plot.columns) { headCell($0.property.name, width: $0.width, alignment: $0.trailing ? .trailing : .leading) }
                }
                .gridLine(.bottom)
                ForEach(lines) { line in
                    switch line {
                    case .group(let lane, _):
                        TypeGroupLabel(lane: lane)
                            .padding(.horizontal, Tokens.space3)
                            .frame(minHeight: TypeTablePlot.headerHeight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .gridLine(.bottom)
                    case .note(let row):
                        tableRow(row, plot)
                    }
                }
            }
        }
        .padding(.horizontal, -Tokens.space3)
    }

    private func tableRow(_ row: TypeRow, _ plot: TypeTablePlot) -> some View {
        let height = plot.heights[row.id] ?? TypeTablePlot.rowHeight
        return Button { open(row.note) } label: {
            HStack(spacing: 0) {
                Text(row.note.displayTitle)
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .padding(.leading, Tokens.space3)
                    .padding(.trailing, TypeTablePlot.cellPadding)
                    .frame(width: TypeTablePlot.titleWidth, height: height, alignment: .leading)
                    .gridLine(.trailing)
                ForEach(plot.columns) { column in
                    TypeValue(row: row, property: column.property, finished: plot.finished.contains(row.id), colors: column.colors)
                        .padding(.horizontal, TypeTablePlot.cellPadding)
                        .frame(width: column.width, height: height, alignment: column.trailing ? .trailing : .leading)
                        .clipped()
                        .gridLine(.trailing, shown: column != plot.columns.last)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CellPressStyle())
        .gridLine(.bottom)
        .accessibilityLabel(row.note.displayTitle)
    }

    private func headCell(_ name: String, width: CGFloat, alignment: Alignment, lead: CGFloat = TypeTablePlot.cellPadding) -> some View {
        Text(name)
            .font(.kore(.secondary, .medium))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .lineLimit(1)
            .padding(.leading, lead)
            .padding(.trailing, TypeTablePlot.cellPadding)
            .frame(width: width, height: TypeTablePlot.headerHeight, alignment: alignment)
            .gridLine(.trailing)
    }

    @ViewBuilder private var board: some View {
        let choices = TypeBoardLayout.groupable(properties)
        if let property = choices.first(where: { $0.key == lens.group }) ?? choices.first {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Tokens.space2) {
                    // A preview keeps the lanes that hold notes.
                    ForEach(TypeBoardLayout.lanes(rows, by: property).filter { !$0.rows.isEmpty }) { lane in
                        // Tauri's lane: a grey column, its dot, name and count on top.
                        VStack(alignment: .leading, spacing: Tokens.space2) {
                            HStack(spacing: 6) {
                                if let color = lane.color {
                                    Circle().fill(Color(token: Tokens.optionDot(color))).frame(width: 8, height: 8)
                                }
                                Text(lane.label).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                Text("\(lane.rows.count)").font(.kore(.secondary)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            .padding(.horizontal, Tokens.space1)
                            .padding(.vertical, Tokens.space1)
                            ForEach(lane.rows.prefix(laneCards)) { row in
                                card(row, fields: shown.filter { $0.key != property.key }, of: properties)
                            }
                            if lane.rows.count > laneCards {
                                Text("+\(lane.rows.count - laneCards) more")
                                    .font(.kore(.secondary))
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                    .padding(.leading, Tokens.space1)
                            }
                        }
                        .padding(Tokens.space2)
                        .frame(width: 216, alignment: .topLeading)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                    }
                }
            }
        }
    }

    private func card(_ row: TypeRow, fields: [SchemaProperty], of properties: [SchemaProperty]) -> some View {
        let filled = fields.filter { !TypeLens.cell(row, $0).text.isEmpty }.prefix(2)
        // The status that ends a note may be a field the card doesn't show.
        let finished = TypeTableModel.finished(row, properties)
        return Button { open(row.note) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(row.note.displayTitle)
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                ForEach(Array(filled), id: \.key) { TypeValue(row: row, property: $0, finished: finished, role: .secondary) }
            }
            .padding(Tokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous))
        }
        .buttonStyle(KorePressStyle())
        .accessibilityLabel(row.note.displayTitle)
    }

    @ViewBuilder private var calendar: some View {
        if let field = TypeLens.dateField(properties) {
            let today = TaskDates.iso.string(from: Date())
            let dated = rows.compactMap { row -> (day: String, row: TypeRow)? in
                guard let day = row.values[field.key].flatMap({ TypeLens.day($0.text) }), day >= today else { return nil }
                return (day, row)
            }
            .sorted { $0.day < $1.day }
            .prefix(CollectionEmbedView.preview)
            if dated.isEmpty {
                BlockMessage("Nothing on the calendar from today on.")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(dated), id: \.row.id) { item in
                        Button { open(item.row.note) } label: {
                            HStack(spacing: Tokens.space3) {
                                Text(Self.dayLabel(item.day))
                                    .font(.kore(.secondary, .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(Color(token: item.day == today ? Tokens.accentSoftText : Tokens.textMuted))
                                    .frame(width: 92, alignment: .leading)
                                Text(item.row.note.displayTitle)
                                    .font(.kore(.control, .medium))
                                    .foregroundStyle(Color(token: Tokens.text))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: KoreLayout.rowSingle)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(KorePressStyle())
                        .accessibilityLabel(item.row.note.displayTitle)
                    }
                }
            }
        }
    }

    /// The type page's timeline, edge to edge in the card.
    @ViewBuilder private var timeline: some View {
        if let fields = TypeTimelineLayout.fields(properties, start: lens.start, end: lens.end) {
            TypeTimeline(rows: rows, fields: fields, zoom: lens.zoom ?? .month, setZoom: setZoom, open: open).padding(.horizontal, -Tokens.space3)
        }
    }

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return formatter
    }()

    static func dayLabel(_ day: String) -> String {
        guard let date = TaskDates.iso.date(from: day) else { return day }
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
        return dayFormat.string(from: date)
    }

    private var grid: some View {
        let limit = showsAll ? rows.count : CollectionEmbedView.preview
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.space2), GridItem(.flexible(), spacing: Tokens.space2)], spacing: Tokens.space2) {
            ForEach(rows.prefix(limit)) { row in card(row, fields: shown, of: properties) }
        }
    }
}

struct BlockMessage: View {
    let words: String
    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words)
            .font(.kore(.control))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Tokens.space2)
    }
}
