import AppKit
import SwiftUI

/// A block drawn as a live card, as the styler hands it over: a
/// ` ```collection ` (its notes), a ` ```mermaid ` diagram or a ` ```math `
/// formula (web cards), an ` ```embed ` of raw HTML (a row until Show, then
/// its sandboxed frame), any ` ```embed ` of a private note (a lock row), or
/// a line that is one embed: a note, a video or audio file, a PDF, a YouTube
/// Preview, a pasted iframe (a row until Show too); the body it holds and
/// the room it takes.
final class MacEmbedBlock: NSObject {
    enum Kind { case collection(CollectionFence), diagram, math, html, locked, note(EmbedSyntax.NoteEmbed), media(URL, VaultMedia.Kind, name: String), pdf(URL, EmbedSyntax.FileEmbed), video(MacVideoPreview), page(EmbedSyntax.Iframe) }

    let body: String
    let kind: Kind
    /// A collection's room is its rows; a web card's is what it measured,
    /// so it grows in place when the drawing reports its height.
    var height: CGFloat
    /// How far in its line starts: a list item's or a quote's card sits under its words.
    var indent: CGFloat = 0
    /// An HTML embed or an iframe whose Show was pressed: its frame stands for the row.
    private(set) var shown = false
    /// Its card's way back to the row when the note turns private.
    var onWithdraw: (() -> Void)?
    func show() { shown = true }
    func withdraw() {
        guard shown else { return }
        shown = false
        onWithdraw?()
    }
    init(body: String, kind: Kind, height: CGFloat) { self.body = body; self.kind = kind; self.height = height }

    /// The cache key of a card: its kind and its body.
    static func key(_ kind: Kind, _ body: String) -> String {
        switch kind {
        case .collection: "c:" + body
        case .diagram: "m:" + body
        case .math: "x:" + body
        case .html: "h:" + body
        case .locked: "l:" + body
        case .note: "n:" + body
        case .media: "f:" + body
        case .pdf: "p:" + body
        case .video: "v:" + body
        case .page: "i:" + body
        }
    }
    var key: String { Self.key(kind, body) }

    /// What each measured card took last, by `key`, kept for every note:
    /// a card drawn again opens at its own height, not a guess.
    static var measured: [String: CGFloat] = [:]

    /// The card stands for one line, not a fence.
    var isLine: Bool {
        switch kind {
        case .note, .media, .pdf, .video, .page: true
        case .collection, .diagram, .math, .html, .locked: false
        }
    }

    /// An iframe past Show: as wide as the column, and as tall as that makes it.
    var isShownPage: Bool { if case .page = kind { shown } else { false } }

    /// The YouTube Preview the card plays.
    var video: MacVideoPreview? { if case .video(let preview) = kind { preview } else { nil } }

    /// Rows the card shows before "Open".
    static let preview = 8
    static let headerHeight: CGFloat = 44
    static let rowHeight: CGFloat = 32
    /// The line of column names over a table's rows.
    static let columnsHeight: CGFloat = 28
    static let footHeight: CGFloat = 36

    /// The room a board, calendar or gallery takes under the header
    /// (Tauri: max-h min(28rem, 70vh)).
    static let layoutHeight: CGFloat = 380

    /// An embed's row (a lock, or HTML or an iframe before Show): Tauri's size-8 tile in py-2.5.
    static let noticeHeight: CGFloat = 52

    /// The room a table card with `rows` rows takes.
    static func height(rows: Int) -> CGFloat {
        headerHeight + (rows > 0 ? columnsHeight : 0) + CGFloat(max(1, min(rows, preview))) * rowHeight + footHeight
    }

    /// The room `fence` takes drawn as `lens` says: a table by its rows, the other layouts a fixed
    /// box, and so is a reusable collection's table past the preview: it has
    /// no page that lists the rest.
    @MainActor static func height(_ fence: CollectionFence, _ lens: SavedView, rows: Int) -> CGFloat {
        lens.noteLayout == .table && lens.tableGroup == nil && !scrolls(fence, rows: rows) ? height(rows: rows) : headerHeight + layoutHeight
    }

    static func scrolls(_ fence: CollectionFence, rows: Int) -> Bool {
        if case .definition = fence.selection { rows > preview } else { false }
    }
}

/// What a card can do to the fence it stands for.
struct EmbedActions {
    /// Shows the fence as typed.
    let edit: () -> Void
    /// Writes the fence anew (its whole ```collection block).
    let change: (String) -> Void
    /// Takes the fence out of the note.
    let remove: () -> Void
}

/// The fence drawn as a live view of its notes (notes/embedded-collection.tsx):
/// the type and its count, then Tauri's controls: the layout (table, board,
/// calendar, grid, where the type has the fields for it), group by, the
/// columns shown, open in the type's page, edit as typed, remove from the
/// note. A change goes to the fence's lines, or to the saved view it names.
struct CollectionEmbedCard: View {
    /// The fence as the note has it.
    let written: CollectionFence
    let actions: EmbedActions
    /// The room the card needs, when its notes change under it.
    let onHeight: (CGFloat) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    @State private var room: CGFloat = 600
    @State private var addsNotes = false
    /// The rows picked in a reusable collection's table.
    @State private var selection = RowSelection()
    @State private var settingProperty = false

    /// The settings it draws with: the fence's own, or its saved view's.
    private var lens: SavedView { store.lens(of: written) }
    private var isDeleted: Bool { store.view(of: written) == .deleted }

    var body: some View {
        let source = store.selection(of: written)
        let properties = source.properties
        let lens = lens
        let typed = source.notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let rows = TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        let visible = properties.filter { lens.hidden?.contains($0.key) != true }
        let layout = Self.layout(lens, properties)
        VStack(alignment: .leading, spacing: 0) {
            header(source: source, properties: properties, layout: layout, count: rows.count)
            switch layout {
            case _ where source.isLost:
                message("Saved view “\(source.title)” could not be found.")
            case _ where isDeleted:
                message("This view was deleted.")
            case .board:
                if let lane = Self.lane(lens, properties) {
                    CollectionBoard(rows: rows, lane: lane, properties: visible, write: write, create: { create(in: source, values: $0) })
                        .frame(height: MacEmbedBlock.layoutHeight)
                }
            case .grid:
                CollectionGrid(rows: rows, properties: visible).frame(height: MacEmbedBlock.layoutHeight)
            case .calendar:
                if let field = TypeLens.dateField(properties) {
                    ScrollView { CollectionCalendar(rows: rows, field: field) }.frame(height: MacEmbedBlock.layoutHeight)
                }
            case .timeline:
                if let fields = TypeTimelineLayout.fields(properties, start: lens.start, end: lens.end) {
                    ScrollView {
                        CollectionTimeline(rows: rows, fields: fields, zoom: lens.zoom ?? .month) { level in change { $0.zoom = level } }
                    }
                    .frame(height: MacEmbedBlock.layoutHeight)
                }
            default:
                if let key = lens.tableGroup, let property = properties.first(where: { $0.key == key }) {
                    groupedTable(rows: rows, by: property, properties: properties, visible: visible, source: source)
                } else {
                    table(rows: rows, properties: properties, visible: visible, source: source)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surfaceApp))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("embed.collection")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .koreDialog(isPresented: $settingProperty) {
            let notes = selected(rows)
            LoosePropertySheet(count: notes.count, properties: properties) { property, value in
                settingProperty = false
                CollectionBulkBar.set(property, value, on: notes, write: write, session: session)
                selection.clear()
            } cancel: { settingProperty = false }
        }
        .onChange(of: MacEmbedBlock.height(written, lens, rows: source.notes.count)) { onHeight($1) }
        .task(id: source.notes.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = source.notes.map(\.path)
            values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
        }
    }

    /// The view's layout, or the table when the type lacks its field.
    static func layout(_ lens: SavedView, _ properties: [SchemaProperty]) -> SavedView.Layout {
        CollectionPage.fits(lens.noteLayout, properties) ? lens.noteLayout : .table
    }

    /// The board's lanes: the view's own, else the first field that can hold lanes.
    static func lane(_ lens: SavedView, _ properties: [SchemaProperty]) -> SchemaProperty? {
        if let key = lens.group, let property = properties.first(where: { $0.key == key && CollectionPage.laneKinds.contains($0.type) }) { return property }
        return properties.first { CollectionPage.laneKinds.contains($0.type) }
    }

    private func header(source: CollectionSelection, properties: [SchemaProperty], layout: SavedView.Layout, count: Int) -> some View {
        HStack(spacing: MacTokens.space2) {
            if source.definition == nil, let type = source.types.first { TypeGlyph(type: type, size: 16) } else { KoreIcon(name: "Sym-database", size: 16).foregroundStyle(MacTokens.textSecondary) }
            Text(source.title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
            Text("\(count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).monospacedDigit()
            if !source.missing.isEmpty {
                Text(source.missing.count == 1 ? "1 unresolved source" : "\(source.missing.count) unresolved sources")
                    .font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    .help(source.missing.joined(separator: "\n"))
            }
            Spacer(minLength: 0)
            if !isDeleted, source.definition != nil || !source.types.isEmpty {
                Menu {
                    ForEach(CollectionFence.layouts.filter { CollectionPage.fits($0, properties) }, id: \.self) { option in
                        Toggle(option.label, isOn: Binding(get: { option == layout }, set: { chosen in
                            guard chosen else { return }
                            change { $0.view = option; if option == .board, $0.group == nil { $0.group = Self.lane($0, properties)?.key } }
                        }))
                    }
                } label: {
                    HStack(spacing: 4) {
                        KoreIcon(name: layout.icon, size: 13)
                        Text(layout.label).font(MacTokens.control)
                    }
                    .foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(Capsule().fill(MacTokens.surfaceHover))
                }
                .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Layout")
                let groupable = properties.filter { CollectionPage.laneKinds.contains($0.type) }
                if layout == .table || layout == .board, !groupable.isEmpty {
                    let current = layout == .board ? Self.lane(lens, properties)?.key : lens.tableGroup
                    Menu {
                        if layout == .table {
                            Toggle("None", isOn: Binding(get: { current == nil }, set: { _ in change { $0.tableGroup = nil } }))
                        }
                        ForEach(groupable, id: \.key) { property in
                            Toggle(property.name, isOn: Binding(get: { current == property.key }, set: { _ in change { if layout == .board { $0.group = property.key } else { $0.tableGroup = property.key } } }))
                        }
                    } label: { iconButton("Layers", help: "Group by") }
                    .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Group by")
                }
                if !properties.isEmpty {
                    Menu {
                        Section("Columns") {
                            ForEach(properties, id: \.key) { property in
                                Toggle(property.name, isOn: Binding(get: { lens.hidden?.contains(property.key) != true }, set: { shown in
                                    let others = (lens.hidden ?? []).filter { $0 != property.key }
                                    change { $0.hidden = shown ? others : others + [property.key] }
                                }))
                            }
                        }
                    } label: { iconButton("Sliders", help: "Columns") }
                    .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Columns")
                }
                if let definition = source.definition {
                    roundButton("Settings", help: "Configure view") { session.configuringCollection = definition.note }
                } else if let type = source.types.first {
                    roundButton("ExternalLink", help: "Open \(source.title) in its page") { open(type) }
                }
            }
            roundButton("Code", help: "Edit the embed as typed", action: actions.edit)
            roundButton("Trash", help: "Remove view from note", action: actions.remove)
        }
        .frame(height: MacEmbedBlock.headerHeight)
        .padding(.horizontal, MacTokens.space3)
    }

    /// The first fields, as many as leave the titles room to be read.
    private func columns(_ rows: [TypeRow], _ fields: [SchemaProperty]) -> [CollectionColumn] {
        var left = room - 2 * MacTokens.space3 - 180
        return fields.prefix(3).map { CollectionColumn($0, rows: rows) }.filter { column in
            left -= column.width
            return left >= 0
        }
    }

    private func finished(_ rows: [TypeRow], _ properties: [SchemaProperty]) -> Set<String> {
        Set(rows.lazy.filter { TypeTableModel.finished($0, properties) }.map(\.id))
    }

    @ViewBuilder private func table(rows: [TypeRow], properties: [SchemaProperty], visible: [SchemaProperty], source: CollectionSelection) -> some View {
        let scrolls = MacEmbedBlock.scrolls(written, rows: source.notes.count)
        let shown = scrolls ? rows : Array(rows.prefix(MacEmbedBlock.preview)), columns = self.columns(shown, visible), over = finished(shown, properties)
        if rows.isEmpty {
            message("No notes yet")
        } else {
            EmbedColumns(columns: columns)
        }
        let lines = ForEach(shown) { row in
            line(row, columns: columns, finished: over.contains(row.id), source: source, order: shown)
        }
        if scrolls { ScrollView { LazyVStack(alignment: .leading, spacing: 0) { lines } } } else { lines }
        if let definition = source.definition {
            foot(definition.note, rows: rows, source: source)
        } else {
            HStack(spacing: 0) {
                Button {
                    if let type = source.types.first { open(type) }
                } label: {
                    footLabel(rows.count > MacEmbedBlock.preview ? "Open all \(rows.count)" : "Open")
                }
                .buttonStyle(.korePlain)
                .disabled(source.types.isEmpty)
                Spacer(minLength: 0)
            }
            .frame(height: MacEmbedBlock.footHeight)
            .padding(.horizontal, MacTokens.space3)
        }
    }

    private func line(_ row: TypeRow, columns: [CollectionColumn], finished: Bool, source: CollectionSelection, order: [TypeRow]) -> some View {
        EmbedRow(row: row, columns: columns, finished: finished, selected: selection.contains(row.id), leave: leave(source, row.note)) {
            // Only a reusable collection's rows are picked: a type's are in its page.
            if source.definition != nil, selection.click(row.id, order: order.map(\.id), flags: NSEvent.modifierFlags) { return }
            session.go(.note(row.note.path))
        }
    }

    /// `group:` on a table: a group's label over its rows (Plan 29 V1b).
    private func groupedTable(rows: [TypeRow], by property: SchemaProperty, properties: [SchemaProperty], visible: [SchemaProperty], source: CollectionSelection) -> some View {
        let columns = self.columns(rows, visible.filter { $0.key != property.key }), over = finished(rows, properties)
        let lanes = TypeBoardLayout.lanes(rows, by: property).filter { !$0.rows.isEmpty }, order = lanes.flatMap(\.rows)
        let list = ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(lanes) { lane in
                        CollectionGroupLabel(lane: lane)
                            .padding(.horizontal, MacTokens.space3)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .overlay(alignment: .bottom) { GridLine() }
                        ForEach(lane.rows) { row in line(row, columns: columns, finished: over.contains(row.id), source: source, order: order) }
                    }
                } header: {
                    EmbedColumns(columns: columns)
                }
            }
            .padding(.bottom, MacTokens.space3)
        }
        return VStack(alignment: .leading, spacing: 0) {
            list
            if let definition = source.definition { foot(definition.note, rows: rows, source: source) }
        }
        .frame(height: MacEmbedBlock.layoutHeight)
    }

    private func iconButton(_ icon: String, help: String) -> some View {
        KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textMuted)
            .frame(width: 28, height: 28).contentShape(Rectangle())
            .iconHelp(help)
    }

    private func roundButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { iconButton(icon, help: help) }
            .buttonStyle(.korePlain)
            .accessibilityLabel(help)
    }

    /// The type's page, on the view the block shows.
    private func open(_ type: NoteType) {
        if case .saved(let view) = store.view(of: written) { session.go(.type(type.key), on: view.id) } else { session.go(.type(type.key)) }
    }

    /// One change to the settings, kept where the block has them.
    private func change(_ edit: (inout SavedView) -> Void) {
        do {
            if let own = try store.change(written, edit), own != written { actions.change(own.block) }
        } catch {
            session.notify("Couldn’t save the view", failed: true)
        }
    }

    /// A board card moved or a cell picked: the note's field, written.
    private func write(_ note: NoteSummary, _ key: String, _ value: FrontmatterValue?) {
        CollectionWriter(store: store, session: session, values: $values).set(note, key, value)
    }

    /// A new note where the card's notes are: of its type, or with what its
    /// collection's notes start with.
    private func create(in source: CollectionSelection, values: [String: FrontmatterValue]) {
        let made = if let definition = source.definition {
            try? store.newNote(inCollection: definition.note, values: values)
        } else {
            source.types.first.flatMap { store.newNote(of: $0, values: values) }
        }
        guard let made else { session.notify("Could not create the note", failed: true); return }
        session.go(.note(made.path))
    }

    // MARK: A reusable collection's notes

    private func message(_ words: String) -> some View {
        Text(words).font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
            .frame(height: MacEmbedBlock.rowHeight).padding(.horizontal, MacTokens.space3)
    }

    private func footLabel(_ words: String) -> some View {
        Text(words).font(MacTokens.control).foregroundStyle(MacTokens.textSecondary).contentShape(Rectangle())
    }

    /// The selected notes the card still shows.
    private func selected(_ rows: [TypeRow]) -> [NoteSummary] { rows.filter { selection.contains($0.id) }.map(\.note) }

    private func foot(_ definition: NoteSummary, rows: [TypeRow], source: CollectionSelection) -> some View {
        let notes = selected(rows)
        return CollectionEmbedFoot(notes: notes, clear: { selection.clear() }, setProperty: { settingProperty = true }) {
            if remove(notes, from: definition) { selection.clear() }
        } add: {
            Button { addsNotes = true } label: { footLabel("Add notes") }
                .buttonStyle(.korePlain)
                .popover(isPresented: $addsNotes, arrowEdge: .bottom) { adder(to: definition, holding: source.notes) }
            Button { create(in: source, values: [:]) } label: { footLabel("New") }.buttonStyle(.korePlain)
        }
    }

    /// Add notes: any note of the vault that is not in it yet.
    private func adder(to definition: NoteSummary, holding notes: [NoteSummary]) -> some View {
        let held = Set(notes.map(\.path) + [definition.path])
        return ChoicePicker(prompt: "Search notes…", empty: "No notes to add.", rows: { words in
            PickerChoice.newest(50, of: store.notes) { !held.contains($0.path) && (words.isEmpty || $0.matches(words)) }.map { note in
                PickerChoice(id: note.path, title: note.displayTitle, face: .icon("Note"), trailing: note.folder.isEmpty ? nil : note.folder) {
                    do { try store.add(note.path, toCollection: definition) } catch { session.notify("Couldn’t add the note", failed: true) }
                }
            }
        }, close: { addsNotes = false })
            .cardKeys { addsNotes = false }
    }

    /// Takes `note` out of the collection it is shown in; nil for a type's.
    private func leave(_ source: CollectionSelection, _ note: NoteSummary) -> (() -> Void)? {
        guard let definition = source.definition else { return nil }
        return { _ = remove([note], from: definition.note) }
    }

    /// Whether all of `notes` left the collection.
    private func remove(_ notes: [NoteSummary], from definition: NoteSummary) -> Bool {
        do {
            for note in notes { try store.remove(note.path, fromCollection: definition) }
            return true
        } catch {
            session.notify("Couldn’t remove the notes", failed: true)
            return false
        }
    }
}

/// The column names over an embedded table's rows.
private struct EmbedColumns: View {
    let columns: [CollectionColumn]

    var body: some View {
        EmbedLine(columns: columns, height: MacEmbedBlock.columnsHeight) {
            Text("Title")
        } cell: { column in
            Text(column.name)
        }
        .font(MacTokens.font(MacTokens.text2xs, .medium))
        .foregroundStyle(MacTokens.textSecondary)
        .lineLimit(1)
        .background(MacTokens.surfaceApp)
    }
}

/// One line of an embedded table: the title takes the room the columns leave.
private struct EmbedLine<Lead: View, Cell: View>: View {
    let columns: [CollectionColumn]
    let height: CGFloat
    @ViewBuilder let lead: () -> Lead
    @ViewBuilder let cell: (CollectionColumn) -> Cell

    var body: some View {
        HStack(spacing: 0) {
            lead()
                .padding(.leading, MacTokens.space3)
                .padding(.trailing, MacTokens.space2)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            ForEach(columns) { column in
                cell(column)
                    .padding(.leading, CollectionTablePlot.lead)
                    .padding(.trailing, MacTokens.space2)
                    .frame(width: column.width, alignment: .leading)
                    .frame(maxHeight: .infinity)
                    .clipped()
                    .overlay(alignment: .leading) { GridLine(vertical: true) }
            }
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { GridLine() }
    }
}

private struct EmbedRow: View {
    let row: TypeRow
    let columns: [CollectionColumn]
    let finished: Bool
    let selected: Bool
    /// Takes the note out of a reusable collection.
    let leave: (() -> Void)?
    let click: () -> Void
    @State private var hovering = false

    var body: some View {
        EmbedLine(columns: columns, height: MacEmbedBlock.rowHeight) {
            Text(row.note.displayTitle).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
        } cell: { column in
            if let property = column.property {
                CollectionCell(value: TypeLens.value(row, property), property: property, colors: column.colors,
                               late: !finished && TypeTableModel.isDeadline(property))
            }
        }
        .background(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear)
        .contentShape(Rectangle())
        .onPointer { hovering = $0 }
        .onTapGesture(perform: click)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            NoteMenu(note: row.note)
            if let leave {
                Divider()
                Button("Remove from collection", action: leave)
            }
        }
    }
}
