import AppKit
import SwiftUI

/// A type's notes as a table: a thin grid, a header that sorts, groups that
/// fold, and one selected cell the keyboard moves. Return edits it where it
/// is, Space opens its note beside the table.
struct CollectionTable: View {
    let rows: [TypeRow]
    let properties: [SchemaProperty]
    let state: TypeViewState
    let tag: String
    /// A search is on: it looks inside the folded groups too.
    var searching = false
    /// The values each field's filter offers, by field key.
    var choices: [String: [String]] = [:]
    /// Computed fields (a base's formulas): shown, never edited.
    var readOnly: Set<String> = []
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    /// Makes a titled row holding the values its group asks for.
    let create: (String, [String: FrontmatterValue]) -> Void
    @State private var folded: Set<String> = []
    @State private var plotOnce = Once<CollectionTablePlot.Key, CollectionTablePlot>()

    var body: some View {
        let view = state.current
        let key = CollectionTablePlot.Key(rows: rows, properties: properties, view: view, hidden: Set(state.hidden),
                                          folded: searching ? [] : folded, scale: MacAppearance.uiScale)
        CollectionTableGrid(plot: plotOnce(key) { CollectionTablePlot(key) },
                            columns: ColumnActions(state: state, tag: tag, choices: choices),
                            readOnly: readOnly, write: write, create: create,
                            fold: { lane, shut in
                                withAnimation(MacTokens.snappy) { if shut { folded.insert(lane) } else { folded.remove(lane) } }
                            })
            .onChange(of: view.tableGroup) { folded = [] }
    }
}

/// A cell by its note and its column.
struct CollectionCursor: Equatable {
    let path: String
    let column: String
}

/// The table as drawn, with what moves inside it: the cursor, the cell being
/// edited, the peek, a new row's title, the rows picked with ⌘ and ⇧.
private struct CollectionTableGrid: View {
    let plot: CollectionTablePlot
    let columns: ColumnActions
    let readOnly: Set<String>
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    let create: (String, [String: FrontmatterValue]) -> Void
    let fold: (String, Bool) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @Environment(TitleFlight.self) private var flight: TitleFlight?
    @State private var cursor: CollectionCursor?
    /// The cell whose editor is open.
    @State private var editing: CollectionCursor?
    @State private var peeking = false
    /// The note the peek shows: it follows the cursor once the arrows rest.
    @State private var peeked: String?
    /// Where a new row's title is typed: a group's id, or `endOfTable`.
    @State private var draft: String?
    @State private var selection = RowSelection()
    /// The notes the Set property dialog writes to, snapshotted when it opens.
    @State private var settingProperty: BulkTarget?
    /// The column being resized: only the drag's end is stored.
    @State private var dragging: ColumnDrag?
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var view = Viewport()
    @State private var actions = CollectionTableActions()
    @State private var seat = KeySeat()

    private static let endOfTable = "\u{0}"
    private static let peekWidth: CGFloat = 380

    /// Where the table is scrolled to, and the row the cursor was last seen
    /// on: kept without a redraw.
    private final class Viewport {
        var shown = CGRect.zero
        var row = 0
    }

    var body: some View {
        GeometryReader { frame in
            let peek = peeking ? min(Self.peekWidth, (frame.size.width / 2).rounded()) : 0
            let bar = NSScroller.shownWidth
            let room = frame.size.width - peek - 2 * CollectionTablePlot.gutter - bar
            let layout = self.layout(in: room)
            let here = settled(layout)
            let _ = connect()
            HStack(spacing: 0) {
                table(layout, here, height: frame.size.height - (layout.width > room ? bar : 0))
                    .frame(width: frame.size.width - peek)
                if peeking, let path = peeked ?? here?.path {
                    CollectionPeek(path: path, close: { peeking = false }, open: { session.open(.note(path)) })
                        .frame(width: peek)
                }
            }
            .background(TaskKeyWatch(seat: seat) { event, typing in !typing && press(event, layout, here) })
        }
        .task(id: peeking ? cursor?.path : nil) {
            guard peeking else { peeked = nil; return }
            // Held arrows run past notes nobody asked to read.
            if peeked != nil { try? await Task.sleep(for: .milliseconds(70)) }
            if !Task.isCancelled { peeked = cursor?.path }
        }
        .koreDialog(item: $settingProperty) { target in
            BulkPropertySheet(count: target.notes.count, properties: settable) { property, value in
                settingProperty = nil
                CollectionBulkBar.set(property, value, on: target.notes, write: write, session: session)
                selection.clear()
            } cancel: { settingProperty = nil }
        }
        // The selection's actions float over the foot of the window, where
        // Reopen and the notices are: drawn inside the page (its foot, then
        // above the table) its buttons never fired on a click (CI hit log).
        .koreActionBar(key: chosenKey) {
            let notes = selection.kept(in: plot.paths).compactMap { plot.row($0)?.note }
            CollectionBulkBar(notes: notes, properties: settable, write: write,
                              clear: { selection.clear() },
                              setProperty: { settingProperty = BulkTarget(notes: notes) })
        }
    }

    private func layout(in room: CGFloat) -> CollectionTableLayout {
        var widths = columns.state.widths.mapValues { CGFloat($0) }
        if let dragging { widths[dragging.key] = dragging.width }
        return plot.layout(in: room, widths: widths, frozen: columns.state.frozen, peeking: peeking)
    }

    /// The cursor on a cell that is there: a note a filter took away leaves it
    /// on the row in its place, a column no longer shown leaves it on Title.
    private func settled(_ layout: CollectionTableLayout) -> CollectionCursor? {
        guard let cursor, !plot.paths.isEmpty else { return nil }
        let row = plot.order[cursor.path] ?? min(view.row, plot.paths.count - 1)
        view.row = row
        return CollectionCursor(path: plot.paths[row], column: layout.columns.contains { $0.id == cursor.column } ? cursor.column : ViewSort.title)
    }

    // MARK: Drawing

    private func table(_ layout: CollectionTableLayout, _ here: CollectionCursor?, height: CGFloat) -> some View {
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(plot.lines) { line in
                        switch line {
                        case .group(let lane, let shut): group(lane, shut, layout)
                        case .note(let row): note(row, layout, here)
                        }
                    }
                    lastLine(layout)
                    if !plot.totals.isEmpty { CollectionTotals(layout: layout, totals: plot.totals) }
                } header: {
                    CollectionTableHeader(layout: layout, columns: columns, dragging: $dragging)
                }
            }
            .padding(.horizontal, CollectionTablePlot.gutter)
            .padding(.bottom, MacTokens.space6)
            // The scroll view proposes no width: the lazy stack gets its columns' own.
            .frame(width: layout.width + 2 * CollectionTablePlot.gutter, alignment: .leading)
            // A 2-D scroll view centres what is smaller than it: pin the table top-left.
            .frame(minHeight: height, alignment: .topLeading)
        }
        .defaultScrollAnchor(.topLeading)
        .scrollPosition($scroll)
        .onAppear {
            // Opened from another layout: at the first note that one showed.
            if let line = flight?.opening.flatMap({ plot.lineOf[$0] }), line > 0 { scroll.scrollTo(point: CGPoint(x: 0, y: plot.window.tops[line])) }
        }
        .onScrollGeometryChange(for: CGRect.self) { CGRect(origin: $0.contentOffset, size: $0.containerSize) } action: { _, shown in
            view.shown = shown
        }
        .accessibilityIdentifier("type.table")
    }

    private func note(_ row: TypeRow, _ layout: CollectionTableLayout, _ here: CollectionCursor?) -> some View {
        let held = here?.path == row.id
        return CollectionTableRow(row: row, layout: layout, cursor: held ? here?.column : nil, editing: held && editing == here,
                                  selected: selection.contains(row.id), peeked: peeking && (peeked ?? here?.path) == row.id,
                                  finished: plot.finished.contains(row.id), actions: actions)
            .equatable()
    }

    private func group(_ lane: BoardLane, _ shut: Bool, _ layout: CollectionTableLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CollectionGroupHead(lane: lane, shut: shut, width: layout.width, toggle: { fold(lane.id, !shut) }, add: {
                if shut { fold(lane.id, false) }
                draft = lane.id
            })
            if draft == lane.id { draftRow(layout, lane: lane) }
        }
    }

    /// The table's last line is always the next row.
    @ViewBuilder private func lastLine(_ layout: CollectionTableLayout) -> some View {
        if draft == Self.endOfTable {
            draftRow(layout, lane: nil)
        } else {
            Button { draft = Self.endOfTable } label: {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "Plus", size: 14)
                    Text("New").font(MacTokens.row)
                }
                .foregroundStyle(MacTokens.textMuted)
                .padding(.leading, MacTokens.space2)
                .frame(width: layout.width, height: CollectionTablePlot.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .accessibilityLabel("New row")
        }
    }

    private func draftRow(_ layout: CollectionTableLayout, lane: BoardLane?) -> some View {
        DraftField(placeholder: "Title, then Enter", label: "New row title") { typed in
            // Leaving the field after Enter or Escape has nothing left to make.
            guard draft != nil else { return }
            draft = nil
            guard let title = typed?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return }
            // A base's formula is computed: a note never starts with one.
            let grouping = plot.grouping.flatMap { readOnly.contains($0.key) ? nil : $0 }
            let values = lane.flatMap { lane in grouping.map { TypeBoardLayout.starting(lane, property: $0) } } ?? [:]
            create(title, values)
        }
        .padding(.leading, MacTokens.space2)
        .frame(width: layout.width, height: CollectionTablePlot.rowHeight, alignment: .leading)
        .overlay(alignment: .bottom) { GridLine() }
    }

    // MARK: What rows ask for

    private func connect() {
        actions.click = click
        actions.open = { note, column in
            // ⌘ and ⇧ pick rows wherever on them the click lands.
            guard !picks(note.path) else { cursor = CollectionCursor(path: note.path, column: column); return }
            session.go(.note(note.path))
        }
        actions.peek = { note in
            cursor = CollectionCursor(path: note.path, column: ViewSort.title)
            editing = nil
            peeking = true
            seat.take()
        }
        actions.type = { note, column, typed in
            guard editing == CollectionCursor(path: note.path, column: column.id) else { return }
            editing = nil
            if let typed { commit(typed, note, column) }
        }
        actions.set = { note, property, value in write(note, property.key, value) }
        actions.done = { editing = nil }
    }

    private func picks(_ path: String) -> Bool { selection.click(path, order: plot.paths, flags: NSEvent.modifierFlags) }

    private func click(_ note: NoteSummary, _ column: CollectionColumn) {
        // The keys leave whatever field had them: it stores what was typed.
        seat.take()
        let at = CollectionCursor(path: note.path, column: column.id)
        let again = cursor == at
        cursor = at
        editing = nil
        guard !picks(note.path) else { return }
        if again || column.property?.type == "checkbox" { edit(at) }
    }

    /// What was typed over a cell: Title renames the note, a number is stored as one.
    private func commit(_ typed: String, _ note: NoteSummary, _ column: CollectionColumn) {
        let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let property = column.property else {
            guard !words.isEmpty, words != note.displayTitle else { return }
            // The cursor and the peek stay on the note under its new name.
            FileActions.rename(note, to: words, store: store, session: session, moved: { path in
                if let cursor, cursor.path == note.path { self.cursor = CollectionCursor(path: path, column: cursor.column) }
                if peeked == note.path { peeked = path }
            })
            return
        }
        guard words != (plot.row(note.path)?.values[property.key]?.text ?? "") else { return }
        let value: FrontmatterValue? = words.isEmpty ? nil : property.type == "number" ? Double(words).map(FrontmatterValue.number) ?? .string(words) : .string(words)
        write(note, property.key, value)
    }

    /// Opens a cell's editor; a checkbox just flips.
    private func edit(_ cell: CollectionCursor) {
        guard let row = plot.row(cell.path) else { return }
        guard let property = plot.properties.first(where: { $0.key == cell.column }) else { editing = cell; return }
        guard !readOnly.contains(property.key), !PropertyLine.readOnly.contains(property.type), property.type != "files" else { return }
        if property.type == "checkbox" {
            write(row.note, property.key, .bool(!TypeLens.cell(row, property).checked))
        } else {
            // The keys come back here when the picker closes.
            seat.take()
            editing = cell
        }
    }

    // MARK: Keys

    /// Arrows move the cell, Return edits it, ⌘Return opens its note, Space
    /// peeks, Escape steps back out.
    private func press(_ event: NSEvent, _ layout: CollectionTableLayout, _ here: CollectionCursor?) -> Bool {
        guard visibility.front, editing == nil || editing != here, draft == nil else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, flags) {
        case (123, []): return move(rows: 0, columns: -1, layout, here)
        case (124, []): return move(rows: 0, columns: 1, layout, here)
        case (125, []): return move(rows: 1, columns: 0, layout, here)
        case (126, []): return move(rows: -1, columns: 0, layout, here)
        case (36, []), (76, []):
            guard let here else { return false }
            cursor = here
            // A row out of sight is not built, and its editor would not be either.
            reveal(here, layout)
            edit(here)
        case (36, .command), (76, .command):
            guard let here else { return false }
            session.go(.note(here.path))
        case (49, []):
            guard let here else { return false }
            cursor = here
            peeking.toggle()
        case (53, []):
            if peeking { peeking = false } else if !selection.isEmpty { selection.clear() } else if cursor != nil { cursor = nil } else { return false }
        default: return false
        }
        return true
    }

    private func move(rows: Int, columns: Int, _ layout: CollectionTableLayout, _ here: CollectionCursor?) -> Bool {
        guard !plot.paths.isEmpty else { return false }
        let last = plot.paths.count - 1
        let row = here.flatMap { plot.order[$0.path] }.map { min(max($0 + rows, 0), last) } ?? 0
        let column = min(max((layout.columns.firstIndex { $0.id == here?.column } ?? 0) + columns, 0), layout.columns.count - 1)
        let next = CollectionCursor(path: plot.paths[row], column: layout.columns[column].id)
        cursor = next
        reveal(next, layout)
        return true
    }

    /// Scrolls just enough to show the whole cell, clear of the header and of
    /// the columns that stay put.
    private func reveal(_ cell: CollectionCursor, _ layout: CollectionTableLayout) {
        guard let line = plot.lineOf[cell.path], let column = layout.columns.firstIndex(where: { $0.id == cell.column }), view.shown.height > 0 else { return }
        var target = view.shown.origin
        let top = plot.window.tops[line], bottom = CollectionTablePlot.headerHeight + plot.window.tops[line + 1]
        // The first row of a group brings the group's head with it.
        let above: CGFloat = if line > 0, case .group = plot.lines[line - 1] { CollectionTablePlot.groupHeight } else { 0 }
        if top - above < target.y { target.y = max(0, top - above) } else if bottom > target.y + view.shown.height {
            target.y = bottom - view.shown.height + MacTokens.space3
        }
        if column >= layout.frozen {
            let start = CollectionTablePlot.gutter + layout.start(of: column), end = start + layout.columns[column].width
            if start - layout.frozenWidth < target.x { target.x = column == 0 ? 0 : max(0, start - layout.frozenWidth) } else if end > target.x + view.shown.width {
                target.x = end - view.shown.width + CollectionTablePlot.gutter
            }
        }
        if target != view.shown.origin { scroll.scrollTo(point: target) }
    }

    // MARK: Bulk

    private var settable: [SchemaProperty] { CollectionBulkBar.settable(plot.properties.filter { !readOnly.contains($0.key) }) }

    /// What the bar shows depends on: nil while nothing is selected.
    private var chosenKey: [String]? {
        let chosen = selection.isEmpty ? [] : selection.kept(in: plot.paths)
        return chosen.isEmpty ? nil : chosen + plot.properties.map(\.key)
    }
}

/// The rows a dialog over the table acts on.
private struct BulkTarget: Identifiable {
    let id = UUID()
    let notes: [NoteSummary]
}

/// What a row can ask of its table: one object for every row, so a row
/// compares by what it shows and redraws only when that changes.
@MainActor
final class CollectionTableActions {
    var click: (NoteSummary, CollectionColumn) -> Void = { _, _ in }
    /// A click on the title's words, with the column it is in.
    var open: (NoteSummary, String) -> Void = { _, _ in }
    var peek: (NoteSummary) -> Void = { _ in }
    /// The words typed over a cell, nil when Escape dropped them.
    var type: (NoteSummary, CollectionColumn, String?) -> Void = { _, _, _ in }
    var set: (NoteSummary, SchemaProperty, FrontmatterValue?) -> Void = { _, _, _ in }
    var done: () -> Void = {}
}

/// A field that takes the keys as it appears and answers once: the words on
/// Return or on leaving it, nil on Escape.
struct DraftField: View {
    var text = ""
    var placeholder = ""
    let label: String
    var weight: MacTokens.Weight = .medium
    let finish: (String?) -> Void
    @State private var typed: String?

    var body: some View {
        KeyField(text: Binding(get: { typed ?? text }, set: { typed = $0 }), placeholder: placeholder, weight: weight, accessibilityLabel: label,
                 submit: { finish(typed ?? text) }, cancel: { finish(nil) }, leave: { finish(typed ?? text) })
    }
}

/// A line of the table's grid.
struct GridLine: View {
    var vertical = false

    var body: some View {
        MacTokens.border
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .allowsHitTesting(false)
    }
}

extension View {
    /// A column that stays put while the others slide under it: held at
    /// `stop` from the table's left edge, on the page's own surface.
    @ViewBuilder func frozenColumn(_ stop: CGFloat?) -> some View {
        if let stop {
            background(MacTokens.surface)
                .visualEffect { content, frame in content.offset(x: max(0, stop - frame.frame(in: .scrollView).minX)) }
                .zIndex(1)
        } else {
            self
        }
    }
}

extension NSScroller {
    /// What a scroll bar that always shows (a Mac with a mouse) takes from the
    /// page: a table filling past it would scroll with nothing more to show.
    static var shownWidth: CGFloat {
        preferredScrollerStyle == .legacy ? scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
}
