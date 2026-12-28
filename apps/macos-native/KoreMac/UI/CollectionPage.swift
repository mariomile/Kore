import SwiftUI

/// A type's notes as Kore's collection (all-notes/collection-*.tsx): the
/// type's name, its saved views as tabs, the view's tools on the right, then
/// the view itself: a table with a column per field, a board by a select
/// field, or cards. Views live in the type's note (`views:`), so a view made
/// here opens in Kore on the Mac and the iPhone too (TypeViewState, shared).
struct CollectionPage: View {
    let type: NoteType
    /// An Obsidian base (`.base`) shown as this page: its views are the
    /// file's (every change is a `.base` edit) and its rows come from the base
    /// engine, filtered, sorted and with formulas computed.
    var base: BasePage? = nil
    /// The page it is, for the view this pane shows on it.
    var route: MacRoute? = nil
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @Environment(\.paneID) private var pane
    @State private var loaded: [String]?
    @State private var state: TypeViewState?
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    /// The values each field's filter offers, as the notes were last read.
    @State private var choices: [String: [String]] = [:]
    @State private var query = ""
    @State private var searching = false
    /// When the type's definition was last read for its views.
    @State private var viewsStamp: Date?

    /// The base's rows for the view on screen.
    private var source: TypeSource? { base.flatMap { page in page.database.map(page.source) } }
    private var shownView: String? { route.flatMap { session.shownView(on: $0, in: pane) } }
    private var viewState: TypeViewState? { base?.state ?? state }
    private var title: String { base.map { BaseFile.displayName($0.path) } ?? type.name }

    var body: some View {
        // One source and membership per draw, for rendering and reading:
        // each builds the rows again and a store lookup walks the vault.
        let source = self.source
        let notes = source?.notes ?? store.notes(ofType: type.key, ownOnly: viewState?.ownOnly == true)
        let paths = notes.map(\.path)
        let key = paths + [String(store.revision), String(base?.revision ?? 0)]
        VStack(alignment: .leading, spacing: 0) {
            if let state = viewState {
                header(state, count: notes.count)
                content(state, notes: notes, based: source != nil, loading: loaded != key)
            }
            Spacer(minLength: 0)
        }
        // The page never widens the window's columns: wide views scroll inside it.
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        // The grid's cards sit one step above a sunken ground, the header on
        // it too, so the page reads as one surface (Tauri's grid, as All notes).
        .background(viewState?.current.view == .grid ? MacTokens.surfaceApp : .clear)
        .onAppear {
            guard base == nil, state == nil else { return }
            let store = store, type = type
            let state = TypeViewState(type: type, saved: store.vault.savedViews(of: type), opening: shownView) { try store.changeViews(of: type, $0) }
            if let route { state.onShow = { [session, pane] in session.showView($0, on: route, in: pane) } }
            self.state = state
        }
        // Opened again, the page goes back to the type's first view.
        .onChange(of: shownView) { state?.open(on: $1) }
        // The definition's views are read again only when its file changed.
        .onChange(of: store.revision) {
            guard base == nil else { return }
            let stamp = store.vault.modified(type.path)
            guard stamp != viewsStamp || stamp == nil else { return }
            viewsStamp = stamp
            state?.reload(store.vault.savedViews(of: type))
        }
        .task(id: visibility.front ? key : nil) {
            guard visibility.front, key != loaded else { return }
            guard let read = await TypeSource.values(of: paths, in: store, source: source), visibility.front else { return }
            values = read
            choices = FilterChoices.values(notes.map { TypeRow(note: $0, values: read[$0.path] ?? [:]) }, type.properties)
            loaded = key
            Perf.shared.end("collectionMetadata")
        }
    }

    // MARK: Header

    private func header(_ state: TypeViewState, count: Int) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space2) {
                if base != nil {
                    KoreIcon(name: "Sym-database", size: 18).foregroundStyle(MacTokens.textSecondary)
                } else {
                    TypeGlyph(type: type, size: 18)
                }
                Text(title)
                    .lineLimit(1)
                    .font(MacTokens.headline)
                    .foregroundStyle(MacTokens.text)
                Text("\(count)")
                    .font(MacTokens.row)
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.textMuted)
                    .accessibilityIdentifier("type.count")
            }
            // Tabs and tools on one line when they fit, the tools below the
            // tabs when the page is narrow (as Kore wraps them).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: MacTokens.space2) {
                    tabs(state)
                    Spacer(minLength: MacTokens.space4)
                    tools(state)
                }
                HStack(spacing: MacTokens.space2) {
                    tabs(state)
                    Spacer(minLength: MacTokens.space4)
                    tools(state, compact: true)
                }
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    // Too narrow for every view: they scroll under a soft edge.
                    ViewTabs(state: state, type: type)
                    AdaptiveToolbar(title: "View options", dismissOnSearch: searching, besideCorner: false) { tools(state, compact: true) }
                }
            }
            if searching { FilterField(text: $query) }
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, MacTokens.space6)
        .padding(.top, MacTokens.space5)
        .padding(.bottom, MacTokens.space3)
    }

    private func tabs(_ state: TypeViewState) -> some View {
        ViewTabs(state: state, type: type).fixedSize()
    }

    private func tools(_ state: TypeViewState, compact: Bool = false) -> some View {
        CollectionTools(state: state, type: type, choices: choices, query: $query, searching: $searching,
                        csv: base == nil ? CSVActions(export: { exportCSV(state) }, importFile: { CollectionCSV.importFile(type: type, store: store, session: session) }) : nil,
                        isBase: base != nil,
                        compact: compact) {
            create(state, values: [:])
        }.fixedSize()
    }

    /// Export CSV: the view's rows as the table shows them, filters and sorts applied.
    private func exportCSV(_ state: TypeViewState) {
        let view = state.current
        let source = self.source
        let rows = viewRows(view, notes: source?.notes ?? store.notes(ofType: type.key, ownOnly: viewState?.ownOnly == true), based: source != nil)
        CollectionCSV.export(rows, type: type, session: session)
    }

    // MARK: The view

    /// The view's rows before the temporary search, as the table shows them
    /// and the CSV exports them: a base's engine already filtered and sorted
    /// its rows, a type's are filtered and sorted here.
    private func viewRows(_ view: SavedView, notes: [NoteSummary], based: Bool) -> [TypeRow] {
        let typed = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        guard !based else { return typed }
        return TypeLens.sort(TypeLens.filter(typed, view.filters, match: view.match, properties: type.properties), view.sorts, properties: type.properties)
    }

    @ViewBuilder private func content(_ state: TypeViewState, notes: [NoteSummary], based: Bool, loading: Bool) -> some View {
        let view = state.current
        let properties = type.properties.filter { !state.hidden.contains($0.key) }
        let rows = TypeLens.search(viewRows(view, notes: notes, based: based), query, properties: type.properties)
        if notes.isEmpty, base != nil {
            EmptyState(icon: "Sym-database", title: "No notes in this view", detail: "Notes that match the base’s filters show up here.")
        } else if notes.isEmpty {
            EmptyState(icon: type.symbol ?? "Notes", title: "No \(type.name.lowercased()) yet", detail: "Notes tagged #\(type.tag) show up here.")
        } else if rows.isEmpty && loading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rows.isEmpty {
            EmptyState(icon: "SearchOff", title: "No matches", detail: TypeLens.noMatch(in: type.name, query: query))
        } else {
            switch view.view {
            case .board:
                if let lane = laneField(view) {
                    CollectionBoard(rows: rows, lane: lane, properties: properties, write: write, create: { create(state, values: $0) })
                } else {
                    EmptyState(icon: "BoardView", title: "Nothing to group by", detail: "Add a select, status or relation field to the type first.")
                }
            case .grid:
                CollectionGrid(rows: rows, properties: properties)
            case .calendar:
                if let field = type.properties.first(where: { $0.key == view.start && $0.type == "date" }) ?? TypeLens.dateField(type.properties) {
                    ScrollView { CollectionCalendar(rows: rows, field: field) }
                } else {
                    EmptyState(icon: "Calendar", title: "No date to place notes on", detail: "Add a date field to the type first.")
                }
            case .timeline:
                if let fields = TypeTimelineLayout.fields(type.properties, start: view.start, end: view.end) {
                    ScrollView {
                        CollectionTimeline(rows: rows, fields: fields, zoom: view.zoom ?? .month) { level in
                            state.change(in: session) { $0.zoom = level }
                        }
                    }
                } else {
                    EmptyState(icon: "TimelineView", title: "No dates to draw", detail: "Add a date field to the type first.")
                }
            default:
                CollectionTable(rows: rows, properties: type.properties, state: state, tag: type.tag,
                                searching: !TypeSearch.words(query).isEmpty, choices: choices, readOnly: source?.readOnly ?? [],
                                write: write, create: { create(state, values: $1, titled: $0) })
            }
        }
    }

    /// The board's lane field: the view's, else the first that can hold lanes.
    private func laneField(_ view: SavedView) -> SchemaProperty? {
        if let key = view.group, let property = type.properties.first(where: { $0.key == key }) { return property }
        return type.properties.first { CollectionPage.laneKinds.contains($0.type) }
    }

    /// A board needs a field to lane by, a calendar or timeline a date.
    static func fits(_ layout: SavedView.Layout, _ properties: [SchemaProperty]) -> Bool {
        switch layout {
        case .board: properties.contains { laneKinds.contains($0.type) }
        case .calendar, .timeline: properties.contains { $0.type == "date" }
        case .table, .grid: true
        case .list: false
        }
    }

    /// The layouts the Mac offers. The List is the iPhone's way to read a
    /// table on a narrow screen: here a view saved as one is a table.
    static let layouts = SavedView.Layout.allCases.filter { $0 != .list }

    static let laneKinds: Set<String> = ["select", "status", "multiselect", "relation", "person", "checkbox"]

    private func write(_ note: NoteSummary, _ key: String, _ value: FrontmatterValue?) {
        // A formula column is computed: never written into the note.
        if source?.readOnly.contains(key) == true { return }
        CollectionWriter(store: store, session: session, values: $values).set(note, key, value)
    }

    /// A new note of the type. With a title (the table's last row, "Title,
    /// then Enter") it stays a row in the table; without one it opens.
    private func create(_ state: TypeViewState, values: [String: FrontmatterValue], titled title: String? = nil) {
        let note: NoteSummary?
        if let source {
            note = source.create(title, values)
        } else if let title {
            note = store.newNote(of: type, titled: title, values: values)
        } else {
            note = store.newNote(of: type, values: values)
        }
        guard let note else { session.notify("Couldn’t create the note", failed: true); return }
        if title == nil { session.go(.note(note.path)) }
    }
}

/// A type's icon: its emoji, its Kore symbol, or the note glyph.
struct TypeGlyph: View {
    let type: NoteType
    var size: CGFloat = 16
    var tint = MacTokens.textSecondary

    var body: some View {
        if let glyph = type.glyph {
            Text(glyph).font(.system(size: size * 0.95))
        } else {
            KoreIcon(name: type.symbol ?? "Note", size: size).foregroundStyle(tint)
        }
    }
}

// MARK: Tabs

/// The saved views as pills (collection-view-tabs.tsx): the one on screen
/// tinted, `+` adds a layout.
private struct ViewTabs: View {
    let state: TypeViewState
    let type: NoteType
    @Environment(MacSession.self) private var session

    var body: some View {
        HStack(spacing: 2) {
            // More views than room: they scroll under a soft edge, the + stays put.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(state.views) { view in
                        ViewTab(view: view, selected: view.id == state.current.id) { state.show(view.id) }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollEdgeEffectStyle(.soft, for: .horizontal)
            .fixedSize(horizontal: false, vertical: true)
            Menu {
                ForEach(CollectionPage.layouts, id: \.self) { layout in
                    Button {
                        do { try state.add(layout) } catch { session.notify("Could not add the view", failed: true) }
                    } label: {
                        Label(layout.label, image: layout.icon).menuIcon()
                    }
                    .disabled(!CollectionPage.fits(layout, type.properties))
                }
            } label: {
                KoreIcon(name: "Plus", size: 14, spoken: "Add a view").foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .iconHelp("Add a view")
            .accessibilityIdentifier("type.addView")
        }
    }
}

private struct ViewTab: View {
    let view: SavedView
    let selected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: view.view == .list ? SavedView.Layout.table.icon : view.view.icon, size: 14)
            Text(view.name).font(MacTokens.control).lineLimit(1).fixedSize()
        }
        .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, MacTokens.space2)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
            .fill(selected ? MacTokens.surfaceHover : hovering ? MacTokens.surfaceHover.opacity(0.6) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onPointer { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("type.view.\(view.id)")
    }
}

// MARK: Board

/// The board (collection-board.tsx): a lane per option with its dot and
/// count, cards with the other fields under the title; drag a card to
/// another lane to change the field.
struct CollectionBoard: View {
    let rows: [TypeRow]
    let lane: SchemaProperty
    let properties: [SchemaProperty]
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    let create: ([String: FrontmatterValue]) -> Void

    var body: some View {
        let lanes = TypeLens.lanes(rows, by: lane)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: MacTokens.space4) {
                ForEach(lanes) { column in
                    CollectionLane(column: column, lanes: lanes, field: lane, properties: properties.filter { $0.key != lane.key },
                              write: write, create: create)
                }
            }
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, MacTokens.space6)
            .padding(.bottom, MacTokens.space6)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct CollectionLane: View {
    let column: TypeLane
    let lanes: [TypeLane]
    let field: SchemaProperty
    let properties: [SchemaProperty]
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    let create: ([String: FrontmatterValue]) -> Void
    @State private var targeted = false

    /// About to receive a card with a grey accent, whose soft fill alone is
    /// close to the lane's own tone.
    private var marked: Bool { targeted && MacTokens.isNeutral }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                if let option = column.option {
                    Circle().fill(MacTokens.optionDot(OptionColor.of(option, colors: field.shownColors))).frame(width: 7, height: 7)
                }
                Text(column.label).font(MacTokens.row).foregroundStyle(marked ? MacTokens.text : MacTokens.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(column.rows.count)").font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                Button {
                    create(TypeLens.laneValue(column, property: field).map { [field.key: $0] } ?? [:])
                } label: {
                    KoreIcon(name: "Plus", size: 14).foregroundStyle(MacTokens.textMuted)
                }
                .buttonStyle(.korePlain)
                .iconHelp("New note in \(column.label)")
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 28)
            PageScroll {
                VStack(spacing: MacTokens.space2) {
                    ForEach(column.rows) { row in
                        CollectionCard(row: row, properties: properties)
                            .draggable(row.note.path)
                    }
                }
                .padding(.bottom, MacTokens.space2)
            }
            .scrollIndicators(.never)
        }
        .padding(MacTokens.space2)
        // Lanes run to the page's foot and scroll their own cards; they never grow the window.
        .frame(width: 240, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
            .fill(targeted ? MacTokens.accentSoft : MacTokens.surfaceApp))
        .decoration {
            RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous)
                .strokeBorder(marked ? MacTokens.accentMark : .clear, lineWidth: 1.5)
        }
        .dropDestination(for: String.self) { paths, _ in
            for path in paths {
                guard let from = lanes.first(where: { $0.rows.contains { $0.note.path == path } }),
                      let row = from.rows.first(where: { $0.note.path == path }),
                      let change = TypeLens.move(row, from: from, to: column, property: field) else { continue }
                write(row.note, field.key, change)
            }
            return true
        } isTargeted: { targeted = $0 }
    }
}

private struct CollectionCard: View {
    let row: TypeRow
    let properties: [SchemaProperty]
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        let shown = properties.filter { $0.type == "checkbox" ? row.values[$0.key] != nil : !TypeLens.words(TypeLens.value(row, $0), $0.type).isEmpty }
        VStack(alignment: .leading, spacing: 6) {
            Text(row.note.displayTitle)
                .font(MacTokens.row)
                .foregroundStyle(MacTokens.text)
                .lineLimit(2)
            ForEach(shown.prefix(3), id: \.key) { property in
                CollectionCell(value: TypeLens.value(row, property), property: property)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, MacTokens.space2)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : MacTokens.surface))
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1)
        .contentShape(Rectangle())
        .onTapGesture { session.open(.note(row.note.path)) }
        .onPointer { hovering = $0 }
        .contextMenu { NoteMenu(note: row.note) }
    }
}

// MARK: Grid

/// The Grid layout (all-notes-grid.tsx with a type): the note cards of
/// All notes, dealt into columns on the sunken ground, each with up to four
/// property chips under its title that wrap inside the card.
struct CollectionGrid: View {
    let rows: [TypeRow]
    let properties: [SchemaProperty]

    var body: some View {
        ScrollView {
            CardColumns(items: rows, content: { .note($0.note) }) { row in
                NoteCard(note: row.note) { CardPropertyChips(row: row, properties: properties) }
            }
            .padding(.leading, NotesTable.inset)
            .padding(.trailing, MacTokens.space6)
            .padding(.top, MacTokens.space2)
            .padding(.bottom, MacTokens.space10)
        }
        .accessibilityIdentifier("type.grid")
    }
}

/// A typed note's values on its card (card-property-chips.tsx): schema
/// order, empty values skipped, at most four fields; a select's options in
/// their badge hue, a checked checkbox as its field's name, the rest as a
/// neutral chip.
struct CardPropertyChips: View {
    static let maxFields = 4
    let row: TypeRow
    let properties: [SchemaProperty]

    private struct Chip: Identifiable {
        let id: String
        let text: String
        let colors: [String: String]?
    }

    static func shown(_ row: TypeRow, _ properties: [SchemaProperty]) -> [(SchemaProperty, [String])] {
        var out: [(SchemaProperty, [String])] = []
        for property in properties where out.count < maxFields {
            let value = TypeLens.value(row, property)
            if property.type == "checkbox" {
                let on: Bool = { if case let .bool(b) = value { return b }; return value?.text.lowercased() == "true" }()
                if on { out.append((property, [property.name])) }
                continue
            }
            let items: [String]
            switch property.type {
            case "select", "status", "multiselect": items = value?.items.filter { !$0.isEmpty } ?? []
            case "relation", "relations", "reverse", "person": items = (value?.items ?? []).filter { !$0.isEmpty }.map(TypeLens.linkLabel)
            default:
                let text = TypeLens.words(value, property.type)
                items = text.isEmpty ? [] : [text]
            }
            if !items.isEmpty { out.append((property, items)) }
        }
        return out
    }

    var body: some View {
        let chips = Self.shown(row, properties).flatMap { property, items in
            items.enumerated().map { i, item in
                Chip(id: "\(property.key)#\(i)", text: item,
                     colors: ["select", "status", "multiselect"].contains(property.type) ? property.shownColors : nil)
            }
        }
        if !chips.isEmpty {
            ChipFlow(spacing: 6) {
                ForEach(chips) { chip in
                    if let colors = chip.colors {
                        OptionBadge(option: chip.text, colors: colors, fits: true)
                    } else {
                        Text(chip.text)
                            .font(MacTokens.secondary)
                            .foregroundStyle(MacTokens.textSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.surfaceHover))
                    }
                }
            }
            .padding(.top, 10)
        }
    }
}
