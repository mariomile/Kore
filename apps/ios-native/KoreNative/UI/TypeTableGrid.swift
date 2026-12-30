import SwiftUI

/// A type's notes as a table (Tauri's `CollectionTable` on the phone): Title
/// stays while the fields slide sideways under it, the header stays while the
/// rows go up. Both live inside the sideways scroll, so a drag that starts on
/// them moves the table too. Nothing here is drawn again while it scrolls: the
/// notes themselves are `TypeTableRows`.
struct TypeTableGrid: View {
    let plot: TypeTablePlot
    let lens: SavedView
    let commands: TypeViewCommands
    let actions: TypeRowActions
    @Environment(VaultStore.self) private var store
    @Environment(TitleFlight.self) private var flight: TitleFlight?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                TypeTableHeader(plot: plot, lens: lens, commands: commands)
                    .pinnedToTop(within: plot.height)
                    .zIndex(1)
                ForEach(plot.stretches) { stretch in
                    if let lane = stretch.lane { groupHead(lane, folded: stretch.folded) }
                    if let window = plot.windows[stretch.id], !stretch.rows.isEmpty {
                        TypeTableRows(rows: stretch.rows, window: window, plot: plot, actions: actions, store: store, away: flight?.away ?? [])
                            .frame(maxWidth: .infinity)
                            .frame(height: window.height)
                            .flyingTitles(look: .init(font: .kore(.control, .medium), lines: TypeTablePlot.titleLines)) { _, sight in
                                titles(of: stretch.rows, window, in: sight)
                            }
                    }
                }
                if plot.grouping == nil {
                    NewTypeRow(add: actions.addTitled)
                        .containerRelativeFrame(.horizontal, alignment: .leading)
                        .pinnedToLeading()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .gridLine(.bottom)
                }
                if !plot.totals.isEmpty { TypeTotalsRow(plot: plot) }
            }
            // Never narrower than the screen, known as the page is laid out:
            // a width kept in state would lay the whole table out twice.
            .containerRelativeFrame(.horizontal, alignment: .leading) { [width = plot.width] screen, _ in max(screen, width) }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollTargetBehavior(ColumnSnap(stops: plot.stops))
    }

    /// The titles in sight, where their cells draw them.
    private func titles(of rows: [TypeRow], _ window: LineWindow, in sight: CGRect) -> [TitleFlight.Drawn] {
        let left = plot.titleStays ? max(0, sight.minX) : 0
        return window.lines(from: sight.minY, to: sight.maxY).map { line in
            let title = rows[line].note.displayTitle, top = window.tops[line]
            let box = TypeCellView.titleBox(title, in: CGSize(width: TypeTablePlot.titleWidth, height: window.tops[line + 1] - top))
            return .init(id: rows[line].id, title: title, box: box.offsetBy(dx: left, dy: top))
        }
    }

    private func groupHead(_ lane: BoardLane, folded: Bool) -> some View {
        TypeGroupHead(lane: lane, folded: folded, toggle: { actions.toggle(lane) }, add: {
            if let grouping = plot.grouping { actions.add(lane, grouping) }
        })
        .frame(height: TypeTablePlot.groupHeight, alignment: .bottom)
        .containerRelativeFrame(.horizontal)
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

extension View {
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

// MARK: Under the notes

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
