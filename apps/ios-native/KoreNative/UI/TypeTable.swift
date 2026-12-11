import SwiftUI

/// A type's notes under its view row (Tauri's `MobileViewBar`): the view
/// pill on the left (its layout's glyph and name) opens the views, the
/// options on the right filter, sort, group and lay out the one on screen.
struct TypeCollection: View {
    let type: NoteType
    let zoom: Namespace.ID
    var query = ""
    let open: (NoteSummary) -> Void
    let openFolder: (String) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.writeFailed) private var writeFailed
    @State private var state: TypeViewState?
    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable {
        case views, options
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if let state {
                content(state)
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .onAppear {
            guard state == nil else { return }
            let vault = store.vault, type = type
            state = TypeViewState(type: type, saved: vault.savedViews(of: type)) { try vault.saveViews($0, of: type) }
        }
        .onChange(of: store.revision) {
            state?.reload(store.vault.savedViews(of: type))
        }
    }

    private func content(_ state: TypeViewState) -> some View {
        let view = state.current
        let shown = available.contains(view.view) ? view.view : .table
        let hidden = Set(state.hidden)
        return VStack(alignment: .leading, spacing: 0) {
            viewBar(state, view: view, shown: shown)
                .padding(.horizontal, Tokens.space4)
                .padding(.top, Tokens.space2)
                .padding(.bottom, Tokens.space2)
            switch shown {
            case .table:
                TypeTable(type: type, query: query, lens: view, hidden: hidden, frozen: state.frozen, open: open)
            default:
                TypeArranged(type: type, layout: shown, query: query, lens: view, hidden: hidden, open: open)
            }
        }
        .animation(.snappy, value: view)
        .sheet(item: $sheet) { which in
            switch which {
            case .views: TypeViewsSheet(state: state, available: available, failed: writeFailed)
            case .options: TypeViewOptionsSheet(type: type, state: state, layout: shown, failed: writeFailed)
            }
        }
    }

    /// The layouts the type's fields allow (Tauri's availableTypeViews): a
    /// board needs a field to lane by, a calendar and a timeline a date.
    private var available: [SavedView.Layout] {
        SavedView.Layout.allCases.filter { layout in
            switch layout {
            case .board: !TypeBoardLayout.groupable(type.properties).isEmpty
            case .calendar, .timeline: TypeCalendarLayout.dateProperty(type.properties) != nil
            default: true
            }
        }
    }

    private func viewBar(_ state: TypeViewState, view: SavedView, shown: SavedView.Layout) -> some View {
        HStack(spacing: Tokens.space2) {
            Button {
                Haptics.selection()
                sheet = .views
            } label: {
                HStack(spacing: 6) {
                    KoreIcon(name: shown.icon, size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    Text(view.name)
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                }
                .padding(.leading, Tokens.space3)
                .padding(.trailing, 10)
                .frame(height: 36)
                .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("View: \(view.name)")
            .accessibilityIdentifier("type-views")
            Spacer(minLength: 0)
            Button {
                Haptics.selection()
                sheet = .options
            } label: {
                let lit = view.narrowed
                HStack(spacing: 4) {
                    KoreIcon(name: "Sliders", size: 18)
                    if !view.filters.isEmpty {
                        Text("\(view.filters.count)").font(.inter(13, .semibold)).monospacedDigit()
                    }
                }
                .foregroundStyle(Color(token: lit ? Tokens.accentSoftText : Tokens.textMuted))
                .padding(.horizontal, view.filters.isEmpty ? 0 : 10)
                .frame(minWidth: 36, minHeight: 36)
                .background(Capsule().fill(Color(token: lit ? Tokens.accentSoft : Tokens.surfaceActive)))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel(view.filters.isEmpty ? "View options" : "View options, \(view.filters.count) \(view.filters.count == 1 ? "filter" : "filters")")
            .accessibilityIdentifier("type-options")
        }
    }
}

extension NoteListScreen.Sort {
    /// A type's notes in this order: by title, by when they last changed,
    /// or by when this device last opened them (never opened ones follow,
    /// newest edit first).
    func ordered(_ notes: [NoteSummary], opened: [String: Date] = [:]) -> [NoteSummary] {
        switch field {
        case .opened:
            notes.sorted {
                let a = opened[$0.path] ?? .distantPast, b = opened[$1.path] ?? .distantPast
                if a != b { return a > b }
                if $0.modified != $1.modified { return $0.modified > $1.modified }
                return $0.path < $1.path
            }
        case .title:
            notes.sorted {
                let order = $0.displayTitle.localizedStandardCompare($1.displayTitle)
                return ascending ? order == .orderedAscending : order == .orderedDescending
            }
        case .updated:
            notes.sorted { ascending ? $0.modified < $1.modified : $0.modified > $1.modified }
        }
    }
}

/// A type's notes as a table (Tauri's `CollectionTable` on the phone): a
/// sticky header with `#`, Title and one column per field of the type, each
/// with its kind's glyph; one 44pt row per note, single-line cells cut with
/// an ellipsis, gridlines between rows and columns. `#` and Title stay put
/// while the fields scroll sideways under them. The title opens its note; a
/// cell opens its value's editor in a sheet (Tauri's MobileCellEditorDrawer),
/// a checkbox flips in place. A picked value shows at once (Tauri #935) and
/// goes back, with a note saying so, only if the write fails.
struct TypeTable: View {
    let type: NoteType
    var query = ""
    /// What the view filters, sorts and groups by.
    var lens = SavedView(id: SavedView.liveID, name: "Table", view: .table)
    /// Fields left out.
    var hidden: Set<String> = []
    /// The columns that stay put (TypeViewState.frozen).
    var frozen = TypeViewState.frozenTitle
    /// Rows from elsewhere (a base) in place of the type's notes.
    var source: TypeSource?
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var loaded = false
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    /// How far the fields have scrolled sideways: the header follows it.
    @State private var scrollX: CGFloat = 0
    /// The width the fields have beside Title.
    @State private var paneWidth: CGFloat = 0
    /// The cell whose editor is open.
    @State private var editing: CellTarget?
    /// Says that a write failed, at the screen's bottom.
    @Environment(\.writeFailed) private var writeFailed
    /// The last row's title while a note is being added from it.
    @State private var newTitle: String?
    @FocusState private var newFocused: Bool

    struct CellTarget: Identifiable {
        let note: NoteSummary
        let property: SchemaProperty
        var id: String { note.path + "\u{0}" + property.key }
    }

    /// Tauri's `MOBILE_TABLE_ROW_HEIGHT`, `HEADER_HEIGHT`, `NUMBER_WIDTH`, `TITLE_WIDTH`.
    static let rowHeight: CGFloat = 44
    static let headerHeight: CGFloat = 36
    static let numberWidth: CGFloat = 32
    static let titleWidth: CGFloat = 166
    private static let cellPadding: CGFloat = 10

    /// One group of rows under its pill, numbered across the table.
    private struct RowGroup: Identifiable {
        let id: String
        let label: String?
        let color: OptionColor?
        let rows: [(number: Int, note: NoteSummary)]
    }

    var body: some View {
        let properties = type.properties
        let notes = source?.notes ?? store.notes(ofType: type.key)
        let typed = notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let kept = source != nil ? typed : TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        let found = TypeLens.search(kept, query, properties: properties)
        let words = TypeSearch.words(query)
        Group {
            if found.isEmpty && !loaded && !lens.filters.isEmpty {
                Color.clear.frame(height: 1)
            } else if found.isEmpty && !words.isEmpty {
                EmptyState(title: "No matches", icon: "Search", message: "No \(type.name.lowercased()) has every word of \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}.")
                    .padding(.top, 40)
                    .frame(maxWidth: .infinity)
            } else if found.isEmpty && source != nil {
                EmptyState(title: "No notes", icon: "TableView", message: "No notes in this view.")
                    .padding(.top, 60)
                    .frame(maxWidth: .infinity)
            } else if found.isEmpty && !lens.filters.isEmpty {
                EmptyState(title: "No matches", icon: "Sliders", message: "No notes match this view.")
                    .padding(.top, 40)
                    .frame(maxWidth: .infinity)
            } else if found.isEmpty {
                EmptyState(title: "No \(type.name.lowercased()) yet", icon: type.symbol ?? "Sym-widget", message: "Tap + to write the first one.")
                    .padding(.top, 60)
                    .frame(maxWidth: .infinity)
            } else {
                table(groups(found), notes: found.map(\.note))
            }
        }
        .task(id: notes.map(\.path) + [String(store.revision), String(source?.revision ?? 0)]) {
            let vault = store.vault, paths = notes.map(\.path)
            values = TypeSource.merged(await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value, source)
            loaded = true
        }
        .sheet(item: $editing) { target in
            NavigationStack {
                PropertyEditor(field: field(target), model: cellModel(target.note))
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Done") { editing = nil }.fontWeight(.semibold).accessibilityIdentifier("cell-done")
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    /// The rows by the view's grouping field, or one group of them all.
    private func groups(_ rows: [TypeRow]) -> [RowGroup] {
        var n = 0
        func numbered(_ rows: [TypeRow]) -> [(number: Int, note: NoteSummary)] {
            rows.map { row in n += 1; return (n, row.note) }
        }
        if let key = lens.tableGroup, let property = TypeBoardLayout.tableGroupable(type.properties).first(where: { $0.key == key }) {
            return TypeBoardLayout.lanes(rows, by: property).filter { !$0.rows.isEmpty }.map {
                RowGroup(id: $0.id, label: $0.label, color: $0.color, rows: numbered($0.rows))
            }
        }
        return [RowGroup(id: "", label: nil, color: nil, rows: numbered(rows))]
    }

    private func table(_ groups: [RowGroup], notes: [NoteSummary]) -> some View {
        let columns = type.properties.filter { !hidden.contains($0.key) }
        let titlePinned = !frozen.isEmpty
        let cut = columns.firstIndex { $0.key == frozen }.map { $0 + 1 } ?? 0
        let pinned = titlePinned ? Array(columns.prefix(cut)) : []
        let sliding = Array(columns.dropFirst(pinned.count))
        return LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            Section {
                HStack(alignment: .top, spacing: 0) {
                    if titlePinned {
                        VStack(spacing: 0) {
                            ForEach(groups) { group in
                                if group.label != nil { groupHead(group) }
                                ForEach(group.rows, id: \.note.id) { row in
                                    HStack(spacing: 0) {
                                        leadCells(row.number, row.note)
                                        fieldCells(row.note, pinned)
                                    }
                                    .gridLine(.bottom)
                                }
                            }
                            HStack(spacing: 0) {
                                newRow
                                Color.clear.frame(width: Self.widths(pinned), height: Self.rowHeight)
                            }
                            .gridLine(.bottom)
                            HStack(spacing: 0) {
                                countCell(notes.count)
                                footerCells(pinned, notes)
                            }
                            .gridLine(.bottom)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .gridLine(.trailing, strong: true)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(groups) { group in
                                if group.label != nil {
                                    if titlePinned {
                                        Color.clear.frame(height: Self.headerHeight).frame(maxWidth: .infinity).gridLine(.bottom)
                                    } else {
                                        groupHead(group)
                                    }
                                }
                                ForEach(group.rows, id: \.note.id) { row in
                                    HStack(spacing: 0) {
                                        if !titlePinned { leadCells(row.number, row.note) }
                                        fieldCells(row.note, sliding)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .gridLine(.bottom)
                                }
                            }
                            // Beside "New": the row's line runs across.
                            HStack(spacing: 0) {
                                if !titlePinned { newRow }
                                Color.clear.frame(height: Self.rowHeight)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .gridLine(.bottom)
                            HStack(spacing: 0) {
                                if !titlePinned { countCell(notes.count) }
                                footerCells(sliding, notes)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .gridLine(.bottom)
                        }
                        .frame(minWidth: paneWidth, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { _, x in
                        scrollX = max(0, x)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
                    .overlay(alignment: .leading) { if titlePinned { frozenShadow } }
                }
            } header: {
                header(pinned: pinned, sliding: sliding, titlePinned: titlePinned, columns: columns)
            }
        }
    }

    /// A group's pill and how many notes it holds, across the frozen side.
    private func groupHead(_ group: RowGroup) -> some View {
        HStack(spacing: Tokens.space2) {
            GroupPill(label: group.label ?? "", color: group.color)
            Text("\(group.rows.count)")
                .font(.inter(12))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.cellPadding)
        .frame(maxWidth: .infinity, minHeight: Self.headerHeight, maxHeight: Self.headerHeight, alignment: .leading)
        .background(Color(token: Tokens.surfaceHover).opacity(0.4))
        .gridLine(.bottom)
        .accessibilityElement(children: .combine)
    }

    private func countCell(_ count: Int) -> some View {
        Text("\(count) \(count == 1 ? "note" : "notes")")
            .font(.inter(12))
            .monospacedDigit()
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.horizontal, 12)
            .frame(width: Self.numberWidth + Self.titleWidth, height: Self.headerHeight, alignment: .leading)
            .gridLine(.trailing)
            .accessibilityIdentifier("table-count")
    }

    static func widths(_ properties: [SchemaProperty]) -> CGFloat {
        properties.reduce(0) { $0 + width($1.type) }
    }

    // MARK: Header

    private func header(pinned: [SchemaProperty], sliding: [SchemaProperty], titlePinned: Bool, columns: [SchemaProperty]) -> some View {
        HStack(spacing: 0) {
            if titlePinned {
                HStack(spacing: 0) {
                    leadHeader
                    headerCells(pinned)
                }
                .gridLine(.trailing, strong: true)
            }
            HStack(spacing: 0) {
                if !titlePinned { leadHeader }
                headerCells(sliding)
            }
            .fixedSize()
            .offset(x: -scrollX)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            .overlay(alignment: .leading) { if titlePinned { frozenShadow } }
        }
        .frame(height: Self.headerHeight)
        .background {
            ZStack {
                Color(token: Tokens.surfaceApp)
                Color(token: Tokens.surfaceHover).opacity(0.4)
            }
        }
        .gridLine(.top)
        .gridLine(.bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((["Title"] + columns.map(\.name)).joined(separator: ", "))
    }

    private var leadHeader: some View {
        HStack(spacing: 0) {
            headerCell("#", icon: nil, width: Self.numberWidth, alignment: .center)
                .gridLine(.trailing)
            headerCell("Title", icon: "Note", width: Self.titleWidth)
                .gridLine(.trailing)
        }
    }

    private func headerCells(_ properties: [SchemaProperty]) -> some View {
        HStack(spacing: 0) {
            ForEach(properties, id: \.key) { property in
                headerCell(property.name, icon: Self.icon(property.type), width: Self.width(property.type),
                           alignment: Self.numeric(property.type) ? .trailing : .leading)
                    .gridLine(.trailing)
            }
        }
    }

    private func headerCell(_ name: String, icon: String?, width: CGFloat, alignment: Alignment = .leading) -> some View {
        HStack(spacing: 6) {
            if let icon {
                KoreIcon(name: icon, size: 14).foregroundStyle(Color(token: Tokens.textMuted))
            }
            Text(name)
                .font(.inter(12, .medium))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(1)
        }
        .padding(.horizontal, Self.cellPadding)
        .frame(width: width, height: Self.headerHeight, alignment: alignment)
    }

    /// The soft depth under Title once the fields slide beneath it.
    private var frozenShadow: some View {
        LinearGradient(colors: [Color(token: Tokens.scrim).opacity(scheme == .dark ? 0.36 : 0.1), .clear],
                       startPoint: .leading, endPoint: .trailing)
            .frame(width: 10)
            .opacity(scrollX > 0.5 ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: scrollX > 0.5)
            .allowsHitTesting(false)
    }

    // MARK: New row and footer

    /// Tauri's NewRow: "New" until tapped, then a title field that creates
    /// the note on Return (and when it loses focus with something typed).
    private var newRow: some View {
        HStack(spacing: 0) {
            KoreIcon(name: "Plus", size: 14)
                .foregroundStyle(Color(token: newTitle == nil ? Tokens.textMuted : Tokens.accent))
                .frame(width: Self.numberWidth, height: Self.rowHeight)
                .gridLine(.trailing)
            if newTitle != nil {
                TextField("Title", text: Binding(get: { newTitle ?? "" }, set: { newTitle = $0 }))
                    .font(.inter(16, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .focused($newFocused)
                    .submitLabel(.done)
                    .onSubmit(createFromRow)
                    .padding(.horizontal, Self.cellPadding)
                    .frame(width: Self.titleWidth, height: Self.rowHeight, alignment: .leading)
                    .accessibilityLabel("New note title")
                    .onChange(of: newFocused) { _, focused in if !focused { createFromRow() } }
            } else {
                Button {
                    newTitle = ""
                    newFocused = true
                } label: {
                    Text("New")
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .padding(.horizontal, Self.cellPadding)
                        .frame(width: Self.titleWidth, height: Self.rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CellPressStyle())
                .accessibilityIdentifier("table-new")
            }
        }
        .gridLine(.trailing)
    }

    private func createFromRow() {
        guard let draft = newTitle else { return }
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        newTitle = nil
        newFocused = false
        guard !title.isEmpty else { return }
        if let source {
            if source.create(title, [:]) != nil { Haptics.notify(.success) } else { writeFailed("Couldn't add \(title).") }
        } else if store.newNote(of: type, titled: title) != nil {
            Haptics.notify(.success)
        } else {
            writeFailed("Couldn't add \(title).")
        }
    }

    /// Each field's summary under its column (Tauri's columnAggregate).
    private func footerCells(_ properties: [SchemaProperty], _ rows: [NoteSummary]) -> some View {
        HStack(spacing: 0) {
            ForEach(properties, id: \.key) { property in
                Text(Self.aggregate(property, rows.map { values[$0.path] ?? [:] }))
                    .font(.inter(12))
                    .monospacedDigit()
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                    .padding(.horizontal, Self.cellPadding)
                    .frame(width: Self.width(property.type), height: Self.headerHeight,
                           alignment: Self.numeric(property.type) ? .trailing : .leading)
                    .gridLine(.trailing)
            }
        }
    }

    /// "Σ 12" for numbers and ratings, "3 filled" for the rest, empty when
    /// no note has a value.
    static func aggregate(_ property: SchemaProperty, _ rows: [[String: FrontmatterValue]]) -> String {
        if numeric(property.type) {
            let numbers = rows.compactMap { row -> Double? in row[property.key].flatMap { Double($0.text) } }
            guard !numbers.isEmpty else { return "" }
            let sum = numbers.reduce(0, +)
            return sum == sum.rounded() && abs(sum) < 9e15 ? "\u{03A3} \(Int(sum))" : "\u{03A3} \((sum * 100).rounded() / 100)"
        }
        let filled = rows.filter { row in row[property.key].map { !$0.text.isEmpty || !$0.items.filter { !$0.isEmpty }.isEmpty } ?? false }.count
        return filled == 0 ? "" : "\(filled) filled"
    }

    // MARK: Rows

    private func leadCells(_ number: Int, _ note: NoteSummary) -> some View {
        HStack(spacing: 0) {
            Text("\(number)")
                .font(.inter(11))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted).opacity(0.8))
                .frame(width: Self.numberWidth, height: Self.rowHeight)
                .gridLine(.trailing)
                .accessibilityHidden(true)
            Button { open(note) } label: {
                Text(note.displayTitle)
                    .font(.inter(14, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, Self.cellPadding)
                    .frame(width: Self.titleWidth, height: Self.rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CellPressStyle())
            .gridLine(.trailing)
            .accessibilityLabel(note.displayTitle)
        }
    }

    private func fieldCells(_ note: NoteSummary, _ properties: [SchemaProperty]) -> some View {
        let stored = values[note.path] ?? [:]
        return HStack(spacing: 0) {
            ForEach(properties, id: \.key) { property in
                Button { tapped(note, property) } label: {
                    cell(stored[property.key], property)
                        .padding(.horizontal, Self.cellPadding)
                        .frame(width: Self.width(property.type), height: Self.rowHeight,
                               alignment: Self.numeric(property.type) ? .trailing : property.type == "checkbox" ? .center : .leading)
                        .clipped()
                        .contentShape(Rectangle())
                }
                .buttonStyle(CellPressStyle())
                .gridLine(.trailing)
                .accessibilityLabel("\(note.displayTitle), \(property.name)")
                .accessibilityValue(stored[property.key].map { $0.items.map(NoteField.linkLabel).joined(separator: ", ") } ?? "")
                .accessibilityIdentifier("cell-\(note.displayTitle)-\(property.key)")
            }
        }
    }

    // MARK: Editing

    /// Kinds a cell edits; the computed ones open the note instead.
    private func field(_ target: CellTarget) -> NoteField {
        let values = (self.values[target.note.path] ?? [:]).map { (key: $0.key, value: $0.value) }
        let schema = TagSchema(tag: type.tag, icon: type.icon, properties: type.properties)
        return NoteField.fields(values: values, schemas: [schema]).first { $0.key == target.property.key }
            ?? NoteField(key: target.property.key, name: target.property.name, kind: .text, options: [], target: nil, value: nil, typed: false)
    }

    private func tapped(_ note: NoteSummary, _ property: SchemaProperty) {
        let target = CellTarget(note: note, property: property)
        let field = field(target)
        guard field.typed, source?.readOnly.contains(property.key) != true else { open(note); return }
        Haptics.selection()
        if field.kind == .checkbox {
            let on = field.value.map { $0 == .bool(true) || $0.text.lowercased() == "true" } ?? false
            write(note) { NoteText.settingProperty($0, key: property.key, value: .bool(!on)) }
        } else {
            editing = target
        }
    }

    /// A model for the value editors, whose edits go to the note's file.
    private func cellModel(_ note: NoteSummary) -> NoteChromeModel {
        let model = NoteChromeModel()
        model.path = note.path
        model.vault = store.vault
        model.store = store
        model.fileTypes = store.types
        model.head = (try? store.vault.read(note.path)).map { NoteText.splitFrontmatter($0).0.map { "---\n\($0)\n---\n" } ?? "" } ?? ""
        model.edit = { [weak model] change in
            write(note, change)
            if let text = try? store.vault.read(note.path) { model?.head = NoteText.splitFrontmatter(text).0.map { "---\n\($0)\n---\n" } ?? "" }
        }
        return model
    }

    /// Shows the change in the table at once, then writes it; a failed
    /// write puts the old values back and says so.
    private func write(_ note: NoteSummary, _ change: (String) -> String?) {
        let vault = store.vault
        guard let text = try? vault.read(note.path), let next = change(text), next != text else { return }
        let before = values[note.path]
        values[note.path] = Self.values(of: next)
        do {
            _ = try vault.save(next, to: note.path, base: text)
            store.noteChangedOnDisk(note.path)
        } catch {
            values[note.path] = before
            writeFailed("Couldn't save \(note.displayTitle). The value is back as it was.")
            Haptics.notify(.error)
        }
    }

    static func values(of text: String) -> [String: FrontmatterValue] {
        Dictionary(NoteText.frontmatterValues(text).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    /// One field's value as its kind reads (Tauri's `CollectionCell`).
    @ViewBuilder private func cell(_ value: FrontmatterValue?, _ property: SchemaProperty) -> some View {
        let items = value?.items.filter { !$0.isEmpty } ?? []
        let kind = property.type
        if kind == "checkbox" {
            let on: Bool = { if case let .bool(b) = value { b } else { value?.text.lowercased() == "true" } }()
            KoreIcon(name: on ? "CheckCircle" : "Circle", size: 16)
                .foregroundStyle(Color(token: on ? Tokens.accent : Tokens.textMuted))
        } else if ["relation", "relations", "reverse", "person"].contains(kind), items.contains(where: { $0.hasPrefix("[[") }) {
            HStack(spacing: Tokens.space1) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: Tokens.space1) {
                        KoreIcon(name: "Note", size: 12).foregroundStyle(Color(token: Tokens.textMuted))
                        Text(NoteField.linkLabel(item)).lineLimit(1)
                    }
                    .font(.inter(12, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(token: Tokens.surfaceActive)))
                    .fixedSize(horizontal: items.count > 1, vertical: false)
                }
            }
        } else if kind == "select" || kind == "status", let first = items.first {
            OptionBadge(option: first, colors: property.colors)
        } else if kind == "multiselect", !items.isEmpty {
            HStack(spacing: Tokens.space1) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    OptionBadge(option: item, colors: property.colors).fixedSize()
                }
            }
        } else {
            Text(Self.text(value, kind))
                .font(.inter(13))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    // MARK: Columns

    private static let isoDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// A plain cell's words: a day as a short date, a rating as stars, a
    /// link as its title.
    static func text(_ value: FrontmatterValue?, _ kind: String) -> String {
        guard let value else { return "" }
        switch kind {
        case "date", "created", "updated":
            let raw = value.text
            guard raw.count >= 10, let day = isoDay.date(from: String(raw.prefix(10))) else { return raw }
            return day.formatted(.dateTime.month(.abbreviated).day().year())
        case "rating":
            guard case let .number(n) = value, n >= 1, n <= 5 else { return value.text }
            return String(repeating: "★", count: Int(n)) + String(repeating: "☆", count: 5 - Int(n))
        default:
            return value.items.map(NoteField.linkLabel).joined(separator: ", ")
        }
    }

    static func numeric(_ kind: String) -> Bool { kind == "number" || kind == "rating" }

    /// Tauri's `mobileColumnWidth`: tight enough to show a peek of the next column.
    static func width(_ kind: String) -> CGFloat {
        switch kind {
        case "checkbox": 68
        case "number", "rating": 92
        case "select", "status": 120
        case "date", "created", "updated": 124
        case "text", "multiselect", "relations", "reverse", "files": 172
        default: 144
        }
    }

    /// Tauri's `PROPERTY_TYPE_ICONS`: one glyph per kind.
    static func icon(_ kind: String) -> String {
        switch kind {
        case "text": "Pencil"
        case "number": "Hash"
        case "checkbox": "CheckCircle"
        case "date": "Calendar"
        case "created": "CalendarClock"
        case "updated", "reverse": "History"
        case "select": "SortVertical"
        case "multiselect": "List"
        case "url": "Link"
        case "relation": "WikiLink"
        case "relations": "Graph"
        case "person": "User"
        case "status": "Flag"
        case "files": "Paperclip"
        case "email": "Inbox"
        case "phone": "Phone"
        case "rating": "Star"
        default: "Pencil"
        }
    }
}

/// A table cell pressed: the surface steps up a tone, nothing moves.
private struct CellPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color(token: configuration.isPressed ? Tokens.surfaceHover : .clear))
    }
}

private extension View {
    /// A table's gridline on one edge: the hairline, or the stronger rule
    /// that frames the columns that stay put.
    func gridLine(_ edge: Edge, strong: Bool = false) -> some View {
        overlay(alignment: edge.alignment) {
            Rectangle()
                .fill(Color(token: strong ? Tokens.rule : Tokens.border))
                .frame(width: edge == .leading || edge == .trailing ? 1 : nil,
                       height: edge == .top || edge == .bottom ? 1 : nil)
                .allowsHitTesting(false)
        }
    }
}

private extension Edge {
    var alignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

extension EnvironmentValues {
    /// Shows a note that a write failed (the screen around the view owns it).
    @Entry var writeFailed: (String) -> Void = { _ in }
}

/// A select option as Kore's table badge: the option's colour as a wash
/// with its readable ink (select-colors.ts).
struct OptionBadge: View {
    let option: String
    var colors: [String: String] = [:]

    var body: some View {
        let color = OptionColor.of(option, colors: colors)
        Text(option)
            .font(.inter(12, .medium))
            .foregroundStyle(Color(token: Tokens.optionInk(color)))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(token: Tokens.optionWash(color))))
    }
}
