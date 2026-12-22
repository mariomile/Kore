import SwiftUI

/// A note's row: a cell per column on the thin grid. A click selects the cell
/// under it, a click on the title's words opens the note, the button at the
/// title's end opens it beside the table.
struct CollectionTableRow: View, Equatable {
    let row: TypeRow
    let layout: CollectionTableLayout
    /// The selected cell's column, when it is in this row.
    let cursor: String?
    let editing: Bool
    /// Picked with ⌘ or ⇧.
    let selected: Bool
    /// The note the peek shows.
    let peeked: Bool
    let finished: Bool
    let actions: CollectionTableActions
    let fill: RowFill
    /// Its cells are in, not only its title.
    @State var whole: Bool
    @State private var hovering = false

    nonisolated static func == (lhs: CollectionTableRow, rhs: CollectionTableRow) -> Bool {
        lhs.cursor == rhs.cursor && lhs.editing == rhs.editing && lhs.selected == rhs.selected && lhs.peeked == rhs.peeked
            && lhs.finished == rhs.finished && lhs.layout == rhs.layout && lhs.row.note == rhs.row.note && lhs.row.values == rhs.row.values
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(layout.columns.prefix(whole ? layout.columns.count : 1).enumerated()), id: \.element.id) { index, column in
                cell(column)
                    .frame(width: column.width, height: CollectionTablePlot.rowHeight, alignment: .leading)
                    .overlay(alignment: .trailing) { if index < layout.columns.count - 1 { GridLine(vertical: true) } }
                    .overlay(alignment: .bottom) { GridLine() }
                    .overlay { if cursor == column.id { CellRing() } }
                    .background(tone)
                    .frozenColumn(layout.stop(of: index))
            }
            if !whole {
                ColumnLines(widths: layout.columns.dropFirst().map(\.width))
                    .fill(MacTokens.border)
                    .frame(width: layout.width - layout.start(of: 1), height: CollectionTablePlot.rowHeight)
                    .background(tone)
                    .onAppear { fill.add { whole = true } }
            }
        }
        .onPointer { hovering = $0 }
        .contextMenu { NoteMenu(note: row.note) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("type.row")
    }

    private var tone: Color {
        if selected || peeked { return MacTokens.surfaceActive }
        return hovering ? MacTokens.surfaceHover : .clear
    }

    @ViewBuilder private func cell(_ column: CollectionColumn) -> some View {
        let editingHere = editing && cursor == column.id
        if editingHere, CollectionCellEditor.isInline(column.property) {
            DraftField(text: column.property.map { row.values[$0.key]?.text ?? "" } ?? row.note.displayTitle,
                       label: "Edit \(column.name)", weight: column.property == nil ? .medium : .regular) { typed in
                actions.type(row.note, column, typed)
            }
            .padding(.leading, lead(column))
            .padding(.trailing, MacTokens.space1)
            .frame(maxHeight: .infinity)
            .background(MacTokens.surface)
        } else {
            face(column)
                .padding(.leading, lead(column))
                .padding(.trailing, CollectionTablePlot.trail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture { actions.click(row.note, column) }
                .overlay(alignment: .trailing) { if column.property == nil, hovering, !peeked { peekButton } }
                .overlay { if editingHere, let property = column.property { editor(property) } }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("type.cell.\(column.property?.key ?? "title")")
                .accessibilityAddTraits(cursor == column.id ? .isSelected : [])
        }
    }

    private func lead(_ column: CollectionColumn) -> CGFloat { column.property == nil ? MacTokens.space2 : CollectionTablePlot.lead }

    @ViewBuilder private func face(_ column: CollectionColumn) -> some View {
        if let property = column.property {
            CollectionCell(value: TypeLens.value(row, property), property: property, colors: column.colors, font: MacTokens.row,
                           ink: property.type == "text" ? MacTokens.textSecondary : MacTokens.text,
                           late: !finished && TypeTableModel.isDeadline(property))
        } else {
            Text(row.note.displayTitle)
                .font(MacTokens.font(MacTokens.textXs, .medium))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
                .contentShape(Rectangle())
                .onTapGesture { actions.open(row.note, column.id) }
        }
    }

    private var peekButton: some View {
        Button { actions.peek(row.note) } label: {
            KoreIcon(name: "SplitRight", size: 15)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surfaceActive))
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surface))
        }
        .buttonStyle(.korePlain)
        .iconHelp("Open beside the table  Space")
        .padding(.trailing, 6)
    }

    private func editor(_ property: SchemaProperty) -> some View {
        CollectionCellEditor(property: property, value: row.values[property.key],
                             set: { actions.set(row.note, property, $0) }, done: actions.done)
    }
}

/// The grid of the cells still to come, as one shape.
private struct ColumnLines: Shape {
    let widths: [CGFloat]

    func path(in rect: CGRect) -> Path {
        var path = Path(CGRect(x: 0, y: rect.maxY - 1, width: rect.width, height: 1))
        var end: CGFloat = 0
        for width in widths.dropLast() {
            end += width
            path.addRect(CGRect(x: end - 1, y: 0, width: 1, height: rect.height - 1))
        }
        return path
    }
}

/// What the columns of numbers add up to, under the last row.
struct CollectionTotals: View {
    let layout: CollectionTableLayout
    let totals: [String: String]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(layout.columns.enumerated()), id: \.element.id) { index, column in
                Text(totals[column.id] ?? "")
                    .font(MacTokens.secondary)
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineLimit(1)
                    .padding(.leading, CollectionTablePlot.lead)
                    .frame(width: column.width, height: CollectionTablePlot.rowHeight, alignment: .leading)
                    .frozenColumn(layout.stop(of: index))
                    .accessibilityIdentifier("type.total.\(column.id)")
            }
        }
    }
}

/// The selected cell's outline, inside its own lines.
private struct CellRing: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .strokeBorder(MacTokens.accent, lineWidth: 1.5)
            .allowsHitTesting(false)
    }
}

/// A group's name as its rows would show it: a coloured option as its label,
/// anything else in words.
struct CollectionGroupLabel: View {
    let lane: BoardLane

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            if let color = lane.color {
                OptionBadge(option: lane.label, color: color)
            } else {
                Text(lane.label).font(MacTokens.font(MacTokens.textXs, .semibold)).foregroundStyle(MacTokens.text).lineLimit(1)
            }
            Text("\(lane.rows.count)").font(MacTokens.secondary).monospacedDigit().foregroundStyle(MacTokens.textMuted)
        }
    }
}

/// The head of a group of rows: its fold chevron, its label and its count,
/// then a + that starts a note already in the group.
struct CollectionGroupHead: View {
    let lane: BoardLane
    let shut: Bool
    let width: CGFloat
    let toggle: () -> Void
    let add: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            Button(action: toggle) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "ChevronDown", size: 14)
                        .foregroundStyle(MacTokens.textMuted)
                        .rotationEffect(.degrees(shut ? -90 : 0))
                    CollectionGroupLabel(lane: lane)
                }
                .padding(.leading, MacTokens.space1)
                .padding(.trailing, MacTokens.space2)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onPointer { hovering = $0 }
            .accessibilityLabel("\(lane.label), \(lane.rows.count)")
            .accessibilityValue(shut ? "Closed" : "Open")
            .accessibilityIdentifier("type.group.\(lane.label)")
            StripButton(icon: "Plus", size: 14, muted: true, help: "New note in \(lane.label)", action: add)
        }
        // The label stays in view while the columns slide.
        .visualEffect { content, frame in content.offset(x: max(0, -frame.frame(in: .scrollView).minX)) }
        .frame(width: width, height: CollectionTablePlot.groupHeight, alignment: .leading)
        .overlay(alignment: .bottom) { GridLine() }
    }
}
