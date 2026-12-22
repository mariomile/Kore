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
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @State private var loaded: [String]?
    @State private var state: TypeViewState?
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    @State private var query = ""
    @State private var searching = false
    /// When the type's definition was last read for its views.
    @State private var viewsStamp: Date?

    /// The base's rows for the view on screen.
    private var source: TypeSource? { base.flatMap { page in page.database.map(page.source) } }
    private var viewState: TypeViewState? { base?.state ?? state }
    private var title: String { base.map { BaseFile.displayName($0.path) } ?? type.name }

    var body: some View {
        // One source and membership per draw, for rendering and reading:
        // each builds the rows again and a store lookup walks the vault.
        let source = self.source
        let notes = source?.notes ?? store.notes(ofType: type.key)
        let paths = notes.map(\.path)
        let key = paths + [String(store.revision), String(base?.revision ?? 0)]
        VStack(alignment: .leading, spacing: 0) {
            if let state = viewState {
                header(state)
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
            let vault = store.vault, type = type
            state = TypeViewState(type: type, saved: vault.savedViews(of: type)) { try vault.saveViews($0, of: type) }
        }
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
            loaded = key
            Perf.shared.end("collectionMetadata")
        }
    }

    // MARK: Header

    private func header(_ state: TypeViewState) -> some View {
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
            }
            // Tabs and tools on one line when they fit, the tools below the
            // tabs when the page is narrow (as Kore wraps them).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: MacTokens.space2) {
                    tabs(state)
                    Spacer(minLength: MacTokens.space4)
                    tools(state)
                }
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    // Too narrow for every view: they scroll under a soft edge.
                    ViewTabs(state: state, type: type)
                    AdaptiveToolbar(title: "View options", dismissOnSearch: searching, besideCorner: false) { tools(state) }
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

    private func tools(_ state: TypeViewState) -> some View {
        CollectionTools(state: state, type: type, query: $query, searching: $searching,
                        csv: base == nil ? CSVActions(export: { exportCSV(state) }, importFile: { CollectionCSV.importFile(type: type, store: store, session: session) }) : nil) {
            create(state, values: [:])
        }.fixedSize()
    }

    /// Export CSV: the view's rows as the table shows them, filters and sorts applied.
    private func exportCSV(_ state: TypeViewState) {
        let view = state.current
        let source = self.source
        let rows = viewRows(view, notes: source?.notes ?? store.notes(ofType: type.key), based: source != nil)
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
            EmptyState(icon: "Sym-database", title: "No notes in this view", detail: "Notes that match the base's filters show up here.")
        } else if notes.isEmpty {
            EmptyState(icon: type.symbol ?? "Notes", title: "No \(type.name.lowercased()) yet", detail: "Notes tagged #\(type.tag) show up here.")
        } else if rows.isEmpty && loading {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rows.isEmpty {
            EmptyState(icon: "Sliders", title: "No matches", detail: "No notes match this view.")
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
                if let fields = TypeLens.timelineFields(type.properties, start: view.start, end: view.end) {
                    ScrollView {
                        CollectionTimeline(rows: rows, fields: fields, zoom: view.zoom ?? .month) { level in
                            try? state.change { $0.zoom = level }
                        }
                    }
                } else {
                    EmptyState(icon: "TimelineView", title: "No dates to draw", detail: "Add a date field to the type first.")
                }
            default:
                CollectionTable(rows: rows, properties: properties, loading: loading,
                                group: view.tableGroup.flatMap { key in type.properties.first { $0.key == key } },
                                write: write, create: { create(state, values: [:], titled: $0) },
                                columns: ColumnActions(state: state, tag: type.tag),
                                frozen: state.frozen, widths: state.widths, resize: state.setWidth)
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
        }
    }

    static let laneKinds: Set<String> = ["select", "status", "multiselect", "relation", "person", "checkbox"]

    /// Shows the change at once, then writes it; a failed write puts the old values back.
    private func write(_ note: NoteSummary, _ key: String, _ value: FrontmatterValue?) {
        // A formula column is computed: never written into the note.
        if source?.readOnly.contains(key) == true { return }
        let vault = store.vault
        guard let text = try? vault.read(note.path) else { return }
        let next = NoteText.settingProperty(text, key: key, value: value)
        guard next != text else { return }
        let before = values[note.path]
        values[note.path, default: [:]][key] = value
        if value == nil { values[note.path]?.removeValue(forKey: key) }
        do {
            _ = try vault.save(next, to: note.path, base: text)
            store.noteChangedOnDisk(note.path)
        } catch {
            values[note.path] = before
        }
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
        guard let note else { session.notify("Could not create the note", failed: true); return }
        if title == nil { session.go(.note(note.path)) }
    }
}

/// A type's icon: its emoji, its Kore symbol, or the note glyph.
struct TypeGlyph: View {
    let type: NoteType
    var size: CGFloat = 16

    var body: some View {
        if let glyph = type.glyph {
            Text(glyph).font(.system(size: size * 0.95))
        } else {
            KoreIcon(name: type.symbol ?? "Note", size: size).foregroundStyle(MacTokens.textSecondary)
        }
    }
}

// MARK: Tabs

/// The saved views as pills (collection-view-tabs.tsx): the one on screen
/// tinted with its close button, `+` adds a layout.
private struct ViewTabs: View {
    let state: TypeViewState
    let type: NoteType

    var body: some View {
        HStack(spacing: 2) {
            // More views than room: they scroll under a soft edge, the + stays put.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(state.views) { view in
                        ViewTab(view: view, selected: view.id == state.current.id, closable: state.views.count > 1) {
                            state.show(view.id)
                        } close: {
                            try? state.delete(view.id)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollEdgeEffectStyle(.soft, for: .horizontal)
            .fixedSize(horizontal: false, vertical: true)
            Menu {
                ForEach(SavedView.Layout.allCases, id: \.self) { layout in
                    Button {
                        try? state.add(layout)
                    } label: {
                        Label(layout.label, image: layout.icon)
                    }
                    .disabled(!CollectionPage.fits(layout, type.properties))
                }
            } label: {
                KoreIcon(name: "Plus", size: 14).foregroundStyle(MacTokens.textMuted)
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
    let closable: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: view.view.icon, size: 14)
            Text(view.name).font(MacTokens.control).lineLimit(1).fixedSize()
            if selected && closable {
                Button(action: close) {
                    KoreIcon(name: "Close", size: 12).foregroundStyle(MacTokens.textMuted)
                }
                .buttonStyle(.korePlain)
                .iconHelp("Delete view")
            }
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

// MARK: Tools

/// The view's tools (collection-options-menu.tsx and friends): search,
/// grouping, filter, sort, the type's settings, more, new note.
private struct CollectionTools: View {
    let state: TypeViewState
    let type: NoteType
    @Binding var query: String
    @Binding var searching: Bool
    /// Import and Export CSV (a type's page; a base has none).
    var csv: CSVActions? = nil
    let create: () -> Void
    @Environment(MacSession.self) private var session

    var body: some View {
        let view = state.current
        HStack(spacing: 2) {
            StripButton(icon: "Search", help: "Search this view") {
                searching.toggle()
                if !searching { query = "" }
            }
            groupMenu(view)
            filterMenu(view)
            sortMenu(view)
            StripButton(icon: "Settings", help: "Edit the type") { session.editingType = EditingType(tag: type.tag) }
            moreMenu(view)
            StripButton(icon: "Plus", help: "New \(type.name.lowercased())", action: create)
        }
    }

    private var groupable: [SchemaProperty] { type.properties.filter { CollectionPage.laneKinds.contains($0.type) } }

    private func groupMenu(_ view: SavedView) -> some View {
        let key = view.view == .board ? view.group ?? groupable.first?.key : view.tableGroup
        let name = key.flatMap { k in type.properties.first { $0.key == k }?.name }
        return Menu {
            if view.view != .board {
                Toggle("None", isOn: Binding(get: { key == nil }, set: { _ in try? state.change { $0.tableGroup = nil } }))
            }
            ForEach(groupable, id: \.key) { property in
                Toggle(property.name, isOn: Binding(get: { key == property.key }, set: { _ in
                    try? state.change { if $0.view == .board { $0.group = property.key } else { $0.tableGroup = property.key } }
                }))
            }
        } label: {
            ToolLabel(icon: "Layers", text: name, active: name != nil)
        }
        .toolMenu()
        .iconHelp("Group")
        .disabled(groupable.isEmpty)
    }

    private func filterMenu(_ view: SavedView) -> some View {
        Menu {
            ForEach(Array(view.filters.enumerated()), id: \.offset) { index, filter in
                Button {
                    try? state.change { $0.filters.remove(at: index) }
                } label: {
                    Label(TypeLens.label(filter, properties: type.properties), image: "Close")
                }
            }
            if !view.filters.isEmpty { Divider() }
            ForEach(type.properties.filter { ["select", "status", "multiselect", "checkbox"].contains($0.type) }, id: \.key) { property in
                Menu(property.name) {
                    if property.type == "checkbox" {
                        Button("Checked") { add(.init(key: property.key, op: .notEmpty, text: "")) }
                        Button("Not checked") { add(.init(key: property.key, op: .empty, text: "")) }
                    } else {
                        ForEach(property.options, id: \.self) { option in
                            Button(option) { add(.init(key: property.key, op: .is, text: option)) }
                        }
                        Divider()
                        Button("Is empty") { add(.init(key: property.key, op: .empty, text: "")) }
                        Button("Is not empty") { add(.init(key: property.key, op: .notEmpty, text: "")) }
                    }
                }
            }
            if view.filters.count > 1 {
                Divider()
                Toggle("Match any", isOn: Binding(get: { view.match == .any }, set: { any in try? state.change { $0.match = any ? .any : .all } }))
            }
        } label: {
            ToolLabel(icon: "Sliders", text: view.filters.isEmpty ? nil : "\(view.filters.count)", active: !view.filters.isEmpty)
        }
        .toolMenu()
        .iconHelp("Filter")
    }

    private func add(_ filter: ViewFilter) {
        try? state.change { if !$0.filters.contains(filter) { $0.filters.append(filter) } }
    }

    private func sortMenu(_ view: SavedView) -> some View {
        Menu {
            ForEach(TypeLens.sortFields(type.properties), id: \.key) { field in
                let current = view.sorts.first { $0.key == field.key }
                Button {
                    try? state.change { $0.sorts = TypeLens.cycle($0.sorts, key: field.key) }
                } label: {
                    if let current {
                        Label(field.name, image: current.ascending ? "ArrowUp" : "ArrowDown")
                    } else {
                        Text(field.name)
                    }
                }
            }
            if !view.sorts.isEmpty {
                Divider()
                Button("Clear sorting") { try? state.change { $0.sorts = [] } }
            }
        } label: {
            ToolLabel(icon: "SortVertical", text: nil, active: !view.sorts.isEmpty)
        }
        .toolMenu()
        .iconHelp(view.sorts.isEmpty ? "Sort" : "Sorted by " + TypeLens.sortSummary(view.sorts, properties: type.properties))
    }

    private func moreMenu(_ view: SavedView) -> some View {
        Menu {
            Menu("Layout") {
                ForEach(SavedView.Layout.allCases.filter { CollectionPage.fits($0, type.properties) }, id: \.self) { layout in
                    Toggle(layout.label, isOn: Binding(get: { view.view == layout }, set: { _ in try? state.setLayout(view.id, layout) }))
                }
            }
            Menu("Fields") {
                ForEach(type.properties, id: \.key) { property in
                    Toggle(property.name, isOn: Binding(get: { !state.hidden.contains(property.key) }, set: { shown in
                        state.setHidden(shown ? state.hidden.filter { $0 != property.key } : state.hidden + [property.key])
                    }))
                }
            }
            if let csv {
                Divider()
                Button { csv.importFile() } label: { Label("Import CSV", image: "Inbox") }
                Button { csv.export() } label: { Label("Export CSV", image: "Share") }
            }
            if view.id != SavedView.liveID && state.views.count > 1 {
                Divider()
                Button("Delete view", role: .destructive) { try? state.delete(view.id) }
            }
        } label: {
            ToolLabel(icon: "MoreHorizontal", text: nil, active: false)
        }
        .toolMenu()
        .iconHelp("More")
    }
}

/// The ••• menu's CSV gestures (collection-options-menu.tsx).
struct CSVActions {
    let export: () -> Void
    let importFile: () -> Void
}

/// A tool's round icon, or a pill with its value when the tool is set.
private struct ToolLabel: View {
    let icon: String
    let text: String?
    let active: Bool

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            KoreIcon(name: icon, size: 16)
            if let text { Text(text).font(MacTokens.secondary).lineLimit(1) }
        }
        .foregroundStyle(active ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, text == nil ? 0 : MacTokens.space2)
        .frame(minWidth: 28, minHeight: 28)
        .background(Capsule().fill(active ? MacTokens.surfaceHover : .clear))
        .contentShape(Capsule())
    }
}

private extension View {
    func toolMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

// MARK: Cells

/// One field's value as its kind reads (collection-cell.tsx).
struct CollectionCell: View {
    let value: FrontmatterValue?
    let property: SchemaProperty

    var body: some View {
        let items = value?.items.filter { !$0.isEmpty } ?? []
        switch property.type {
        case "checkbox":
            KoreIcon(name: checked ? "CheckCircle" : "Circle", size: 16)
                .foregroundStyle(checked ? MacTokens.accent : MacTokens.textMuted)
        case "select", "status", "multiselect":
            HStack(spacing: MacTokens.space1) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in OptionBadge(option: item, colors: property.colors) }
            }
        case "relation", "relations", "reverse", "person":
            HStack(spacing: MacTokens.space1) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: MacTokens.space1) {
                        KoreIcon(name: "Note", size: 12).foregroundStyle(MacTokens.textMuted)
                        Text(TypeLens.linkLabel(item)).lineLimit(1)
                    }
                    .font(MacTokens.secondary)
                    .foregroundStyle(MacTokens.text)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.surfaceHover))
                }
            }
        default:
            Text(Self.text(value, property.type))
                .font(MacTokens.secondary)
                .foregroundStyle(MacTokens.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private var checked: Bool {
        if case let .bool(b) = value { return b }
        return value?.text.lowercased() == "true"
    }

    private static let isoDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// A day as Kore writes it in a cell: `Nov 28` this year, `Feb 2, 2027` otherwise.
    static func text(_ value: FrontmatterValue?, _ kind: String) -> String {
        guard let value else { return "" }
        switch kind {
        case "date", "created", "updated":
            let raw = value.text
            guard raw.count >= 10, let day = isoDay.date(from: String(raw.prefix(10))) else { return raw }
            let sameYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
            return sameYear ? day.formatted(.dateTime.month(.abbreviated).day()) : day.formatted(.dateTime.month(.abbreviated).day().year())
        case "rating":
            guard case let .number(n) = value, n >= 1, n <= 5 else { return value.text }
            return String(repeating: "★", count: Int(n)) + String(repeating: "☆", count: 5 - Int(n))
        default:
            return value.items.map(TypeLens.linkLabel).joined(separator: ", ")
        }
    }

    /// A column's width (collection-grid.ts).
    static func width(_ kind: String) -> CGFloat {
        switch kind {
        case "checkbox": 96
        case "number", "rating": 112
        case "select", "status": 144
        case "date", "created", "updated": 152
        default: 184
        }
    }
}

/// A select cell: a click opens the option picker under it.
private struct OptionCell<Face: View>: View {
    let property: SchemaProperty
    let picked: [String]
    @ViewBuilder let face: () -> Face
    let set: ([String]) -> Void
    @State private var picking = false

    var body: some View {
        let multi = property.type == "multiselect"
        Button { picking = true } label: { face() }
            .buttonStyle(.korePlain)
            .accessibilityLabel(property.name)
            .popover(isPresented: $picking, arrowEdge: .bottom) {
                ChoicePicker(prompt: multi ? "Pick options…" : "Pick an option…", empty: "No options yet. Type one.",
                             rows: { PickerChoice.options($0, all: property.options, picked: picked, colors: property.colors, multi: multi, set: set) },
                             close: { picking = false }, width: ChoicePicker.width(showing: property.options))
            }
    }
}

/// A select option in its colour: a tinted label, radius 4.
struct OptionBadge: View {
    let option: String
    var colors: [String: String] = [:]
    /// Truncates to the width it is offered (a card's chip) instead of
    /// keeping its whole text.
    var fits = false
    private static let inset: CGFloat = 6

    /// The width `option`'s badge takes when nothing holds it back.
    static func width(_ option: String) -> CGFloat {
        ceil((option as NSString).size(withAttributes: [.font: MacTokens.scaledInter(MacTokens.text2xs)]).width) + 2 * inset
    }

    var body: some View {
        let color = OptionColor.of(option, colors: colors)
        Text(option)
            .font(MacTokens.secondary)
            .foregroundStyle(MacTokens.optionInk(color))
            .lineLimit(1)
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MacTokens.optionWash(color)))
            .fixedSize(horizontal: !fits, vertical: true)
    }
}

// MARK: Table

/// The table (collection-table.tsx): a header of field names with their
/// glyphs, a row per note (no gridlines: rows separate by tone), `+ New`, then the
/// counts. A select or a checkbox changes in place; any other cell opens the
/// note.
private struct CollectionTable: View {
    let rows: [TypeRow]
    let properties: [SchemaProperty]
    /// The rows' values are still being read.
    let loading: Bool
    let group: SchemaProperty?
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    /// Makes a row titled so, from the table's last line.
    let create: (String) -> Void
    let columns: ColumnActions
    /// TypeViewState.frozen: "" none, `$title` the title, or a field key (everything up to it).
    let frozen: String
    /// TypeViewState.widths, and how to set one (nil resets it).
    var widths: [String: Double] = [:]
    var resize: (String, Double?) -> Void = { _, _ in }
    @Environment(MacSession.self) private var session
    /// The column being resized and its width under the pointer: only the
    /// drag's end writes it (Tauri: one settings write per resize).
    @State private var dragging: ColumnDrag?
    /// How far the table has scrolled sideways: frozen columns move back by as much.
    @State private var scrollX: CGFloat = 0
    /// The last line's title while it is typed; nil shows "New".
    @State private var draftTitle: String?
    /// ⌘- and ⇧-clicked rows: the bulk bar acts on them.
    @State private var selection = RowSelection()
    /// The notes the Set property dialog writes to, snapshotted when it opens.
    @State private var settingProperty: BulkTarget?
    @State private var fill = RowFill()

    static let titleWidth: CGFloat = 272

    /// How many columns stay put, Title included (0: none).
    private var pinned: Int {
        if frozen.isEmpty { return 0 }
        if frozen == TypeViewState.frozenTitle { return 1 }
        return (properties.firstIndex { $0.key == frozen }).map { $0 + 2 } ?? 1
    }
    /// A table row: the single row plus a little air (§3).
    static let rowHeight: CGFloat = MacTokens.rowSingle + MacTokens.space1

    /// Enter or leaving the field makes the row (an empty title makes none);
    /// Escape drops it.
    private func commitDraft() {
        guard let draft = draftTitle else { return }
        draftTitle = nil
        let title = draft.trimmingCharacters(in: .whitespaces)
        if !title.isEmpty { create(title) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        GeometryReader { frame in
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                line {
                    head("Title", icon: "Note", key: ViewSort.title, lead: true)
                        .frozenColumn(pinned > 0, at: scrollX)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("type.column.title")
                    ForEach(Array(properties.enumerated()), id: \.element.key) { index, property in
                        head(property.name, icon: PropertyKindIcons.of(property.type), key: property.key, property: property, base: CollectionCell.width(property.type))
                            .frozenColumn(index + 1 < pinned, at: scrollX)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("type.column.\(property.key)")
                    }
                }
                if let group {
                    ForEach(TypeLens.groups(rows, by: group)) { lane in
                        HStack(spacing: MacTokens.space2) {
                            if let option = lane.option { OptionBadge(option: option, colors: group.colors) } else {
                                Text(lane.label).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                            }
                            Text("\(lane.rows.count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted)
                        }
                        .padding(.leading, NotesTable.inset)
                        .frame(height: 44, alignment: .bottom)
                        .padding(.bottom, MacTokens.space2)
                        ForEach(lane.rows) { row($0) }
                    }
                } else {
                    ForEach(rows) { row($0) }
                }
                // collection-table.tsx: the last line is always the next row.
                if let draft = draftTitle {
                    KeyField(text: Binding(get: { draft }, set: { draftTitle = $0 }), placeholder: "Title, then Enter",
                             accessibilityLabel: "New row title",
                             submit: commitDraft, cancel: { draftTitle = nil }, leave: commitDraft)
                        .padding(.leading, NotesTable.inset)
                        .frame(width: totalWidth, height: Self.rowHeight, alignment: .leading)
                } else {
                    Button { draftTitle = "" } label: {
                        HStack(spacing: MacTokens.space2) {
                            KoreIcon(name: "Plus", size: 14)
                            Text("New").font(MacTokens.row)
                        }
                        .foregroundStyle(MacTokens.textMuted)
                        .padding(.leading, NotesTable.inset)
                        .frame(width: totalWidth, height: Self.rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.korePlain)
                    .accessibilityLabel("New row")
                }
                line {
                    Text("\(rows.count) note\(rows.count == 1 ? "" : "s")")
                        .padding(.leading, NotesTable.inset)
                        .frame(width: layout.title, alignment: .leading)
                    ForEach(properties, id: \.key) { property in
                        let filled = rows.reduce(0) { $0 + ($1.values[property.key]?.items.contains { !$0.isEmpty } == true ? 1 : 0) }
                        Text("\(filled) filled")
                            .padding(.horizontal, 10)
                            .frame(width: layout.width(property), alignment: .leading)
                    }
                }
                .font(MacTokens.row)
                .foregroundStyle(MacTokens.textMuted)
                .frame(height: Self.rowHeight)
            }
            .padding(.bottom, MacTokens.space6)
            // The scroll view proposes no width. Give the lazy stack its full
            // column width even when only a group heading is visible.
            .frame(width: totalWidth, alignment: .leading)
            // A 2-D scroll view centres what is smaller than it: pin the table top-left.
            .frame(minWidth: frame.size.width, minHeight: frame.size.height, alignment: .topLeading)
        }
        .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentOffset.x) } action: { _, x in
            if pinned > 0 { scrollX = x }
        }
        }
        }
        .onChange(of: loading, initial: true) { _, loading in
            if !loading { fill.start() }
        }
        .koreDialog(item: $settingProperty) { target in
            BulkPropertySheet(count: target.notes.count, properties: CollectionBulkBar.settable(properties)) { property, value in
                settingProperty = nil
                CollectionBulkBar.set(property, value, on: target.notes, write: write, session: session)
                selection.clear()
            } cancel: { settingProperty = nil }
        }
        // The selection's actions float over the foot of the window, where
        // Reopen and the notices are: drawn inside the page (its foot, then
        // above the table) its buttons never fired on a click (CI hit log).
        .koreActionBar(key: chosenKey) {
            let notes = chosenNotes
            CollectionBulkBar(notes: notes, properties: properties, write: write,
                              clear: { selection.clear() },
                              setProperty: { settingProperty = BulkTarget(notes: notes) })
        }
    }

    /// The selected notes, in the table's order.
    private var chosenNotes: [NoteSummary] {
        let byPath = Dictionary(rows.map { ($0.note.path, $0.note) }, uniquingKeysWith: { a, _ in a })
        return selection.kept(in: order).compactMap { byPath[$0] }
    }

    /// What the bar shows depends on: nil while nothing is selected.
    private var chosenKey: [String]? {
        let chosen = selection.kept(in: order)
        return chosen.isEmpty ? nil : chosen + properties.map(\.key)
    }

    /// The columns' widths now: a drag's draft, else the stored width, else the type's default.
    private var layout: ColumnLayout {
        var set = widths.mapValues { CGFloat($0) }
        if let dragging { set[dragging.key] = dragging.width }
        return ColumnLayout(widths: set)
    }

    private var totalWidth: CGFloat { layout.title + properties.reduce(0) { $0 + layout.width($1) } }

    private func line<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 0, content: content)
    }

    private func head(_ name: String, icon: String, key: String, property: SchemaProperty? = nil, base: CGFloat = CollectionTable.titleWidth, lead: Bool = false) -> some View {
        let width = layout.width(key, base: base)
        return HStack(spacing: 6) {
            KoreIcon(name: icon, size: 14)
            Text(name).lineLimit(1)
        }
        .font(MacTokens.secondary)
        .foregroundStyle(MacTokens.textSecondary)
        .padding(.leading, lead ? NotesTable.inset : 10)
        .frame(width: width, height: 36, alignment: .leading)
        .contentShape(Rectangle())
        // The menu is the header's words; its edge only resizes.
        .contextMenu { columns.menu(key: key, property: property, frozen: pinned > 0, session: session) }
        .accessibilityElement(children: .combine)
        .overlay(alignment: .trailing) { edge(key, width: width, base: base, minimum: lead ? 128 : 56) }
    }

    /// The header's right edge (collection-table.tsx resize handle): drag to
    /// resize, double-click for the default width; an accent hairline while it moves.
    private func edge(_ key: String, width: CGFloat, base: CGFloat, minimum: CGFloat) -> some View {
        let active = dragging?.key == key
        return Rectangle()
            .fill(Color.clear)
            .frame(width: 7)
            .overlay(Capsule().fill(MacTokens.accent).frame(width: 2).opacity(active ? 1 : 0))
            .contentShape(Rectangle())
            // Inside the column's own end, so the next header's words never take its clicks.
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { drag in
                    let start = dragging?.key == key ? dragging!.start : width
                    // Tauri snaps to a quarter rem: 4 pt on the Mac.
                    let next = max(minimum, ((start + drag.translation.width) / 4).rounded() * 4)
                    dragging = ColumnDrag(key: key, start: start, width: next)
                }
                .onEnded { _ in
                    if let dragging, dragging.key == key { resize(key, Double(dragging.width)) }
                    dragging = nil
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded { resize(key, nil) })
            .accessibilityElement()
            .accessibilityLabel("Resize column")
            .accessibilityIdentifier("type.resize.\(key)")
    }

    private func row(_ row: TypeRow) -> some View {
        CollectionRow(row: row, properties: properties, write: write, layout: layout, pinned: pinned, scrollX: scrollX,
                      selected: selection.contains(row.note.path), fill: fill, whole: fill.done) {
            if !selection.click(row.note.path, order: order, flags: NSEvent.modifierFlags) {
                session.open(.note(row.note.path))
            }
        }
        .frame(height: Self.rowHeight)
    }

    /// The rows top to bottom as shown (lanes in order), for ⇧-click runs.
    private var order: [String] {
        if let group { return TypeLens.groups(rows, by: group).flatMap { $0.rows.map(\.note.path) } }
        return rows.map(\.note.path)
    }
}

/// A table's column widths: set ones (by field key or `$title`) over each
/// column's default.
struct ColumnLayout {
    var widths: [String: CGFloat] = [:]

    func width(_ key: String, base: CGFloat) -> CGFloat { widths[key] ?? base }
    func width(_ property: SchemaProperty) -> CGFloat { width(property.key, base: CollectionCell.width(property.type)) }
    var title: CGFloat { width(ViewSort.title, base: CollectionTable.titleWidth) }
}

/// One column resize in progress: the width it started at and the one under the pointer.
private struct ColumnDrag: Equatable {
    let key: String
    let start: CGFloat
    let width: CGFloat
}

/// A column header's menu (column-header-menu.tsx): sort by it, add it as a
/// further sort, hide it, or edit the type it belongs to.
@MainActor
struct ColumnActions {
    let state: TypeViewState
    let tag: String

    @ViewBuilder func menu(key: String, property: SchemaProperty?, frozen: Bool, session: MacSession) -> some View {
        let sorts = state.current.sorts
        Button("Sort ascending") { sort([ViewSort(key: key, ascending: true)]) }
        Button("Sort descending") { sort([ViewSort(key: key, ascending: false)]) }
        if !sorts.isEmpty, !sorts.contains(where: { $0.key == key }) {
            Button("Then by, ascending") { sort(sorts + [ViewSort(key: key, ascending: true)]) }
            Button("Then by, descending") { sort(sorts + [ViewSort(key: key, ascending: false)]) }
        }
        if sorts.contains(where: { $0.key == key }) {
            Button("Remove sort") { sort(sorts.filter { $0.key != key }) }
        }
        Divider()
        Button("Freeze up to column") { state.setFrozen(property?.key ?? TypeViewState.frozenTitle) }
        if frozen { Button("Unfreeze columns") { state.setFrozen("") } }
        if let property {
            Divider()
            Button("Hide column") { state.setHidden(state.hidden + [property.key]) }
            Button("Edit property…") { session.editingType = EditingType(tag: tag) }
        }
    }

    private func sort(_ sorts: [ViewSort]) {
        try? state.change { $0.sorts = sorts }
    }
}

extension View {
    /// A frozen table column (collection-table.tsx sticky columns): it moves
    /// back by the sideways scroll so it stays put, over the columns passing
    /// under it, on the page's own surface.
    @ViewBuilder func frozenColumn(_ on: Bool, at scrollX: CGFloat, hovering: Bool = false) -> some View {
        if on {
            self.background(hovering ? MacTokens.surfaceHover : MacTokens.surface)
                .offset(x: scrollX)
                .zIndex(1)
        } else {
            self
        }
    }
}

/// A table opens with its titles, then its rows get their cells a few at a
/// time, one batch per frame: a screenful of cells at once held the main
/// thread for more than 100 ms. Once the first screenful is in, a row that
/// scrolls in comes whole.
@MainActor
private final class RowFill {
    private(set) var done = false
    private var waiting: [() -> Void] = []
    private var started = false
    private var running = false
    private static let batch = 6

    /// The values are read: cells filled before would be drawn twice.
    func start() {
        guard !started else { return }
        started = true
        next()
    }

    func add(_ row: @escaping () -> Void) {
        waiting.append(row)
        next()
    }

    private func next() {
        guard started, !running else { return }
        running = true
        ActionSignpost.afterCommit { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.step() }
        }
    }

    private func step() {
        running = false
        let rows = waiting.prefix(Self.batch)
        waiting.removeFirst(rows.count)
        rows.forEach { $0() }
        if waiting.isEmpty { done = true } else { next() }
    }
}

private struct CollectionRow: View {
    let row: TypeRow
    let properties: [SchemaProperty]
    let write: (NoteSummary, String, FrontmatterValue?) -> Void
    var layout = ColumnLayout()
    var pinned = 0
    var scrollX: CGFloat = 0
    var selected = false
    let fill: RowFill
    /// Its cells are in, not only its title.
    @State var whole: Bool
    var tap: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Text(row.note.displayTitle)
                .font(MacTokens.row)
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, 10)
                .frame(width: layout.title, alignment: .leading)
                .frame(maxHeight: .infinity)
                .frozenColumn(pinned > 0, at: scrollX, hovering: hovering)
            if whole {
                ForEach(Array(properties.enumerated()), id: \.element.key) { index, property in
                    cell(property)
                        .padding(.horizontal, 10)
                        .frame(width: layout.width(property), alignment: .leading)
                        .frame(maxHeight: .infinity)
                        .frozenColumn(index + 1 < pinned, at: scrollX, hovering: hovering)
                }
            } else {
                Color.clear
                    .frame(width: properties.reduce(0) { $0 + layout.width($1) })
                    .onAppear { fill.add { whole = true } }
            }
        }
        // Craft rows: no gridlines, state is a rounded tone reaching 8 past the title.
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
            .fill(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear)
            .padding(.leading, NotesTable.inset - MacTokens.space2))
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("type.row")
        .onPointer { hovering = $0 }
        .contextMenu { NoteMenu(note: row.note) }
    }

    @ViewBuilder private func cell(_ property: SchemaProperty) -> some View {
        let value = row.values[property.key]
        switch property.type {
        case "checkbox":
            let on: Bool = { if case let .bool(b) = value { b } else { value?.text.lowercased() == "true" } }()
            CollectionCell(value: value, property: property)
                .contentShape(Rectangle())
                .onTapGesture { write(row.note, property.key, .bool(!on)) }
        case "select", "status", "multiselect":
            let picked: [String] = { switch value { case .list(let items): items; case .string(let t) where !t.isEmpty: [t]; default: [] } }()
            OptionCell(property: property, picked: picked) {
                CollectionCell(value: value, property: property)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            } set: { next in
                write(row.note, property.key, next.isEmpty ? nil : property.type == "multiselect" ? .list(next) : .string(next[0]))
            }
        case "date":
            DateCell(value: value, property: property) { write(row.note, property.key, $0) }
        case "text", "number", "url", "email", "phone":
            InlineField(text: value?.text ?? "", numeric: property.type == "number", list: false) { typed in
                let words = typed.trimmingCharacters(in: .whitespaces)
                if words.isEmpty { write(row.note, property.key, nil); return }
                write(row.note, property.key, property.type == "number" ? Double(words).map { .number($0) } ?? .string(words) : .string(words))
            }
            .font(MacTokens.row)
            .lineLimit(1)
        default:
            CollectionCell(value: value, property: property)
        }
    }
}

/// A date cell: the day it holds, the calendar on a click.
private struct DateCell: View {
    let value: FrontmatterValue?
    let property: SchemaProperty
    let write: (FrontmatterValue?) -> Void
    @State private var picks = false

    var body: some View {
        CollectionCell(value: value, property: property)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { picks = true }
            .popover(isPresented: $picks, arrowEdge: .bottom) {
                DateField(day: NoteProperties.isoDay.date(from: value?.text ?? ""),
                          pick: { write(.string(NoteProperties.isoDay.string(from: $0))) },
                          clear: { write(nil); picks = false })
            }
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

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                if let option = column.option {
                    Circle().fill(MacTokens.optionDot(OptionColor.of(option, colors: field.colors))).frame(width: 7, height: 7)
                }
                Text(column.label).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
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
        let shown = properties.filter { row.values[$0.key] != nil && !(CollectionCell.text(row.values[$0.key], $0.type).isEmpty && $0.type != "checkbox") }
        VStack(alignment: .leading, spacing: 6) {
            Text(row.note.displayTitle)
                .font(MacTokens.row)
                .foregroundStyle(MacTokens.text)
                .lineLimit(2)
            ForEach(shown.prefix(3), id: \.key) { property in
                CollectionCell(value: row.values[property.key], property: property)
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
            let value = row.values[property.key]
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
                let text = CollectionCell.text(value, property.type)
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
                     colors: ["select", "status", "multiselect"].contains(property.type) ? property.colors : nil)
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

/// The rows a dialog over the table acts on.
private struct BulkTarget: Identifiable {
    let id = UUID()
    let notes: [NoteSummary]
}
