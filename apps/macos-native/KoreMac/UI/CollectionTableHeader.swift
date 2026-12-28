import SwiftUI

/// One column resize in progress: the width it started at and the one under the pointer.
struct ColumnDrag: Equatable {
    let key: String
    let start: CGFloat
    let width: CGFloat
}

/// The columns' names, pinned over the rows. A click sorts by the column, the
/// same again flips it; the chevron and a right click open its menu; the edge
/// resizes it.
struct CollectionTableHeader: View {
    let layout: CollectionTableLayout
    let columns: ColumnActions
    @Binding var dragging: ColumnDrag?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(layout.columns.enumerated()), id: \.element.id) { index, column in
                ColumnHead(column: column, sort: columns.state.current.sorts.first { $0.key == column.id }, columns: columns)
                    .overlay(alignment: .trailing) { if index < layout.columns.count - 1 { GridLine(vertical: true) } }
                    .overlay(alignment: .trailing) { ColumnEdge(column: column, dragging: $dragging) { columns.state.setWidth(column.id, $0) } }
                    .frozenColumn(layout.stop(of: index))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("type.column.\(column.property?.key ?? "title")")
            }
        }
        .frame(height: CollectionTablePlot.headerHeight)
        .background(MacTokens.surface)
        .overlay(alignment: .bottom) { GridLine() }
    }
}

private struct ColumnHead: View {
    let column: CollectionColumn
    let sort: ViewSort?
    let columns: ColumnActions
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 2) {
            Button { columns.sortOrFlip(column.id) } label: {
                HStack(spacing: MacTokens.space1) {
                    Text(column.name).lineLimit(1)
                    if let sort { KoreIcon(name: sort.ascending ? "ArrowUp" : "ArrowDown", size: 12) }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel(sort.map { "\(column.name), sorted, \(columns.words(column.property, $0.ascending))" } ?? column.name)
            Menu { ColumnMenu(property: column.property, columns: columns) } label: {
                KoreIcon(name: "ChevronDown", size: 12, spoken: "\(column.name) options")
                    .frame(width: 18, height: 22)
                    .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .opacity(hovering ? 1 : 0)
            .accessibilityLabel("\(column.name) options")
            Spacer(minLength: 0)
        }
        .font(MacTokens.font(MacTokens.text2xs, .medium))
        .foregroundStyle(sort != nil || hovering ? MacTokens.text : MacTokens.textSecondary)
        .padding(.leading, column.property == nil ? MacTokens.space2 : CollectionTablePlot.lead)
        .frame(width: column.width, height: CollectionTablePlot.headerHeight, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu { ColumnMenu(property: column.property, columns: columns) }
        .onPointer { hovering = $0 }
    }
}

/// The header's right edge: drag to resize, double-click for the width the
/// column picks itself; an accent hairline while it moves.
private struct ColumnEdge: View {
    let column: CollectionColumn
    @Binding var dragging: ColumnDrag?
    let resize: (Double?) -> Void

    var body: some View {
        Color.clear
            .frame(width: 7)
            .decoration(alignment: .trailing) { Capsule().fill(MacTokens.accent).frame(width: 2).opacity(dragging?.key == column.id ? 1 : 0) }
            // Inside the column's own end, so the next header's words never take its clicks.
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { drag in
                    let start = dragging.flatMap { $0.key == column.id ? $0.start : nil } ?? column.width
                    let next = ((start + drag.translation.width) / MacTokens.space1).rounded() * MacTokens.space1
                    dragging = ColumnDrag(key: column.id, start: start, width: max(column.minimum, next))
                }
                .onEnded { _ in
                    if let dragging, dragging.key == column.id { resize(Double(dragging.width)) }
                    dragging = nil
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded { resize(nil) })
            .accessibilityElement()
            .accessibilityLabel("Resize column")
            .accessibilityIdentifier("type.resize.\(column.property?.key ?? "title")")
    }
}

/// What a column's header changes in the view on screen.
@MainActor
struct ColumnActions {
    let state: TypeViewState
    let tag: String
    /// The values each field's filter offers, by field key.
    let choices: [String: [String]]

    /// The two directions of a sort, in the words of the field's kind.
    func words(_ property: SchemaProperty?, _ ascending: Bool) -> String {
        let words = TypeLens.sortWords(property?.type ?? "text")
        return ascending ? words.ascending : words.descending
    }

    /// A click on the header: sorts by the column alone, or turns its sort around.
    func sortOrFlip(_ key: String) {
        let first = state.current.sorts.first
        sort([ViewSort(key: key, ascending: first?.key == key ? !(first?.ascending ?? false) : true)])
    }

    func sort(_ sorts: [ViewSort]) { change { $0.sorts = sorts } }

    func change(_ edit: (inout SavedView) -> Void) {
        state.change(in: MacSession.current, edit)
    }
}

/// A column header's menu: sort by it, filter by it, group by it, keep it in
/// place, hide it, or edit it in its type.
struct ColumnMenu: View {
    /// Nil for Title.
    let property: SchemaProperty?
    let columns: ColumnActions
    @Environment(MacSession.self) private var session

    var body: some View {
        let key = property?.key ?? ViewSort.title
        let state = columns.state, sorts = state.current.sorts
        ForEach([true, false], id: \.self) { ascending in
            let sort = ViewSort(key: key, ascending: ascending)
            Toggle(isOn: Binding(get: { sorts.contains(sort) }, set: { _ in columns.sort(sorts == [sort] ? [] : [sort]) })) {
                Label(columns.words(property, ascending), image: ascending ? "ArrowUp" : "ArrowDown").menuIcon()
            }
        }
        if !sorts.isEmpty, !sorts.contains(where: { $0.key == key }) {
            Menu("Then sort by this") {
                ForEach([true, false], id: \.self) { ascending in
                    Button(columns.words(property, ascending)) { columns.sort(sorts + [ViewSort(key: key, ascending: ascending)]) }
                }
            }
        }
        if let property {
            Divider()
            Menu {
                FilterChoices(property: property, values: columns.choices[property.key] ?? property.options) { filter in columns.change { if !$0.filters.contains(filter) { $0.filters.append(filter) } } }
            } label: { Label("Filter by \(property.name)", image: "Sym-filter").menuIcon() }
            if TypeLens.tableGroupable.contains(property.type) {
                Button { columns.change { $0.tableGroup = property.key } } label: { Label("Group by \(property.name)", image: "Layers").menuIcon() }
            }
        }
        Divider()
        Button("Freeze up to column") { state.setFrozen(property?.key ?? TypeViewState.frozenTitle) }
        if !state.frozen.isEmpty { Button("Unfreeze columns") { state.setFrozen("") } }
        if let property {
            Divider()
            Button { state.setHidden(state.hidden + [property.key], in: session) } label: { Label("Hide", image: "EyeClosed").menuIcon() }
            Button { session.editingType = EditingType(tag: columns.tag) } label: { Label("Edit property…", image: "Settings").menuIcon() }
        }
    }
}

/// The filters one field offers: its values, ticked or not, empty or not.
struct FilterChoices: View {
    let property: SchemaProperty
    let values: [String]
    let add: (ViewFilter) -> Void

    var body: some View {
        if property.type == "checkbox" {
            Button("Checked") { add(filter(.notEmpty)) }
            Button("Not checked") { add(filter(.empty)) }
        } else {
            ForEach(values, id: \.self) { value in Button(value) { add(filter(.is, value)) } }
            if !values.isEmpty { Divider() }
            Button("Is empty") { add(filter(.empty)) }
            Button("Is not empty") { add(filter(.notEmpty)) }
        }
    }

    /// What each field offers: its options, and what the notes hold when that
    /// is a name or a few words. Long texts and links in a list stay out.
    static func values(_ rows: [TypeRow], _ properties: [SchemaProperty]) -> [String: [String]] {
        Dictionary(properties.map { property in
            let named = ["select", "status", "relation", "person", "text"].contains(property.type)
            return (property.key, named ? TypeLens.inventory(rows, property).filter { $0.count <= 40 } : property.options)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func filter(_ operation: ViewFilter.Operator, _ text: String = "") -> ViewFilter {
        ViewFilter(key: property.key, op: operation, text: text)
    }
}
