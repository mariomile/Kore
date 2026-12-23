import SwiftUI

/// A type's notes as a table (Tauri's `CollectionTable` on the phone): Title
/// stays while the fields slide sideways under it, the header stays while the
/// rows go up. Both live inside the sideways scroll, so a drag that starts on
/// them moves the table too. Only the lines near the screen are built.
struct TypeTableGrid: View {
    let plot: TypeTablePlot
    let lens: SavedView
    let commands: TypeViewCommands
    let actions: TypeRowActions
    @Environment(VaultStore.self) private var store
    /// The lines to draw. By small steps: the rows a scroll brings in are
    /// spread over its frames, one or two in each.
    @State private var near = 0..<24
    @State private var paneWidth: CGFloat = 0

    nonisolated private static let step = 2
    /// Lines ready beyond the screen's edges, in points.
    nonisolated private static let reach: CGFloat = 400

    var body: some View {
        let drawn = near.clamped(to: 0..<plot.lines.count)
        let tops = plot.window.tops
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                TypeTableHeader(plot: plot, lens: lens, commands: commands)
                    .pinnedToTop(within: plot.window.height)
                    .zIndex(1)
                Color.clear.frame(height: tops[drawn.lowerBound])
                ForEach(plot.lines[drawn]) { line in
                    switch line {
                    case .group(let lane, let folded):
                        groupHead(lane, folded: folded)
                    case .note(let row):
                        TypeTableRow(row: row, plot: plot, height: height(of: row), actions: actions, store: store)
                            .equatable()
                    }
                }
                Color.clear.frame(height: plot.window.height - tops[drawn.upperBound])
                if plot.grouping == nil {
                    NewTypeRow(add: actions.addTitled)
                        .frame(width: max(paneWidth, 1), alignment: .leading)
                        .pinnedToLeading()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .gridLine(.bottom)
                }
                if !plot.totals.isEmpty { TypeTotalsRow(plot: plot) }
            }
            .frame(minWidth: paneWidth, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollTargetBehavior(ColumnSnap(stops: plot.stops))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
        .onGeometryChange(for: Range<Int>.self) { [window = plot.window] proxy in
            guard let screen = proxy.bounds(of: .scrollView(axis: .vertical)) else { return 0..<24 }
            let top = screen.minY - TypeTablePlot.headerHeight
            let lines = window.lines(from: top - Self.reach, to: top + screen.height + Self.reach)
            return lines.lowerBound / Self.step * Self.step ..< (lines.upperBound / Self.step + 1) * Self.step
        } action: { near = $0 }
    }

    private func height(of row: TypeRow) -> CGFloat {
        plot.heights[row.id] ?? TypeTablePlot.rowHeight
    }

    private func groupHead(_ lane: BoardLane, folded: Bool) -> some View {
        TypeGroupHead(lane: lane, folded: folded, toggle: { actions.toggle(lane) }, add: {
            if let grouping = plot.grouping { actions.add(lane, grouping) }
        })
        .frame(width: max(paneWidth, 1), height: TypeTablePlot.groupHeight, alignment: .bottom)
        .pinnedToLeading()
        .frame(maxWidth: .infinity, alignment: .leading)
        .gridLine(.bottom)
    }
}

/// Comes to rest with a column's edge against Title, never mid-column.
private struct ColumnSnap: ScrollTargetBehavior {
    let stops: [CGFloat]

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let end = context.contentSize.width - context.containerSize.width
        guard end > 0, target.rect.minX < end else { return }
        let nearest = (stops.filter { $0 < end } + [end]).min { abs($0 - target.rect.minX) < abs($1 - target.rect.minX) }
        if let nearest { target.rect.origin.x = nearest }
    }
}

private extension View {
    /// Stays at the sideways scroll's left edge.
    func pinnedToLeading(_ stays: Bool = true) -> some View {
        visualEffect { content, proxy in
            content.offset(x: stays ? max(0, -proxy.frame(in: .scrollView(axis: .horizontal)).minX) : 0)
        }
        .zIndex(1)
    }

    /// Stays at the top of the page's scroll until the table's rows are gone.
    func pinnedToTop(within height: CGFloat) -> some View {
        visualEffect { content, proxy in
            content.offset(y: min(max(0, -proxy.frame(in: .scrollView(axis: .vertical)).minY), height))
        }
    }
}

// MARK: Header

/// The columns' names. A tap opens the column's menu; the sorted one is in
/// full ink with its arrow.
private struct TypeTableHeader: View {
    let plot: TypeTablePlot
    let lens: SavedView
    let commands: TypeViewCommands

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                titleCell
                ForEach(plot.pinned) { cell($0) }
            }
            .background(Color(token: Tokens.surfaceApp))
            .pinnedToLeading(plot.titleStays)
            ForEach(plot.sliding) { cell($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: TypeTablePlot.headerHeight)
        .background(alignment: .bottom) {
            // Reaches up behind the status bar, so no row shows above the names.
            Color(token: Tokens.surfaceApp).frame(height: TypeTablePlot.headerHeight + 120)
        }
        .gridLine(.bottom)
    }

    private var titleCell: some View {
        let sort = sort(ViewSort.title)
        return Menu {
            TypeSortMenu(key: ViewSort.title, kind: "text", sort: sort, commands: commands)
        } label: {
            name("Title", sort: sort)
                .padding(.leading, Tokens.space4)
                .frame(width: TypeTablePlot.titleWidth, height: TypeTablePlot.headerHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Title")
        .accessibilityValue(spoken(sort, "text"))
        .accessibilityIdentifier("column-title")
        .gridLine(.trailing, shown: !plot.columns.isEmpty)
    }

    private func cell(_ column: TypeTablePlot.Column) -> some View {
        let sort = sort(column.id)
        return Menu {
            TypeColumnMenu(property: column.property, sort: sort, commands: commands)
        } label: {
            name(column.property.name, sort: sort)
                .padding(.horizontal, TypeTablePlot.cellPadding)
                .frame(width: column.width, height: TypeTablePlot.headerHeight, alignment: column.trailing ? .trailing : .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(column.property.name)
        .accessibilityValue(spoken(sort, column.property.type))
        .accessibilityIdentifier("column-\(column.id)")
        .gridLine(.trailing, shown: column != plot.columns.last)
    }

    private func name(_ text: String, sort: ViewSort?) -> some View {
        HStack(spacing: Tokens.space1) {
            Text(text).lineLimit(1)
            if let sort { KoreIcon(name: sort.ascending ? "ArrowUp" : "ArrowDown", size: 14) }
        }
        .font(.kore(.secondary, .medium))
        .foregroundStyle(Color(token: sort == nil ? Tokens.textSecondary : Tokens.text))
    }

    /// The view's first sort, when it is by this column.
    private func sort(_ key: String) -> ViewSort? { lens.sorts.first.flatMap { $0.key == key ? $0 : nil } }

    private func spoken(_ sort: ViewSort?, _ kind: String) -> String {
        let words = TypeLens.sortWords(kind)
        return sort.map { $0.ascending ? words.ascending : words.descending } ?? ""
    }
}

// MARK: Rows

/// One note: its title, up to three lines, then a cell per field.
private struct TypeTableRow: View, Equatable {
    let row: TypeRow
    let plot: TypeTablePlot
    let height: CGFloat
    let actions: TypeRowActions
    let store: VaultStore

    nonisolated static func == (one: TypeTableRow, other: TypeTableRow) -> Bool {
        one.row.note == other.row.note && one.row.values == other.row.values && one.height == other.height
            && one.plot.pinned == other.plot.pinned && one.plot.sliding == other.plot.sliding && one.plot.titleStays == other.plot.titleStays
    }

    var body: some View {
        let finished = plot.finished.contains(row.id)
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                title
                ForEach(plot.pinned) { cell($0, finished: finished) }
            }
            .background(Color(token: Tokens.surfaceApp))
            .pinnedToLeading(plot.titleStays)
            ForEach(plot.sliding) { cell($0, finished: finished) }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .gridLine(.bottom)
    }

    private var title: some View {
        Button { actions.open(row.note) } label: {
            Text(row.note.displayTitle)
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .padding(.leading, Tokens.space4)
                .padding(.trailing, TypeTablePlot.cellPadding)
                .frame(width: TypeTablePlot.titleWidth, height: height, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(CellPressStyle())
        .typeRowMenu(row, plot: plot, actions: actions, store: store)
        .accessibilityLabel(row.note.displayTitle)
        .gridLine(.trailing, shown: !plot.columns.isEmpty)
    }

    @ViewBuilder private func cell(_ column: TypeTablePlot.Column, finished: Bool) -> some View {
        let property = column.property
        let face = TypeValue(row: row, property: property, finished: finished, colors: column.colors)
            .padding(.horizontal, TypeTablePlot.cellPadding)
            .frame(width: column.width, height: height, alignment: column.trailing ? .trailing : .leading)
            .clipped()
            .contentShape(Rectangle())
        Group {
            if ["select", "status"].contains(property.type), !actions.isReadOnly(property) {
                // A held finger opens this menu too: the note's own is inside it.
                Menu {
                    TypeOptionMenu(row: row, property: property, actions: actions)
                    Menu { TypeRowMenu(row: row, properties: plot.properties, actions: actions) } label: { Label("Note", image: "Note") }
                } label: { face }
                    .buttonStyle(CellPressStyle())
            } else {
                Button { actions.tap(row.note, property) } label: { face }
                    .buttonStyle(CellPressStyle())
                    .typeRowMenu(row, plot: plot, actions: actions, store: store)
            }
        }
        .accessibilityLabel("\(row.note.displayTitle), \(property.name)")
        .accessibilityValue(row.values[property.key].map { $0.items.map(NoteField.linkLabel).joined(separator: ", ") } ?? "")
        .accessibilityIdentifier("cell-\(row.note.displayTitle)-\(property.key)")
        .gridLine(.trailing, shown: column != plot.columns.last)
    }
}

/// What the columns of numbers add up to, under the last note.
private struct TypeTotalsRow: View {
    let plot: TypeTablePlot

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: TypeTablePlot.titleWidth)
                ForEach(plot.pinned) { total($0) }
            }
            .background(Color(token: Tokens.surfaceApp))
            .pinnedToLeading(plot.titleStays)
            ForEach(plot.sliding) { total($0) }
        }
        .frame(height: TypeTablePlot.headerHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func total(_ column: TypeTablePlot.Column) -> some View {
        Text(plot.totals[column.id] ?? "")
            .font(.kore(.secondary))
            .monospacedDigit()
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .lineLimit(1)
            .padding(.horizontal, TypeTablePlot.cellPadding)
            .frame(width: column.width, alignment: column.trailing ? .trailing : .leading)
            .accessibilityIdentifier("total-\(column.id)")
    }
}

/// The line under the last note: "New" until tapped, then a title to type
/// (Tauri's NewRow). Return makes the note, and so does leaving the field.
private struct NewTypeRow: View {
    let add: (String) -> Void
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if draft != nil {
                TextField("Title", text: Binding(get: { draft ?? "" }, set: { draft = $0 }))
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(commit)
                    .onChange(of: focused) { _, focused in if !focused { commit() } }
                    .onAppear { focused = true }
                    .accessibilityLabel("New note title")
            } else {
                Button { draft = "" } label: {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "Plus", size: 16)
                        Text("New").font(.kore(.control))
                    }
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(CellPressStyle())
                .accessibilityIdentifier("table-new")
            }
        }
        .padding(.horizontal, Tokens.space4)
        .frame(height: TypeTablePlot.rowHeight)
    }

    private func commit() {
        guard let title = draft?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        draft = nil
        focused = false
        if !title.isEmpty { add(title) }
    }
}
