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

    /// The most room a board, calendar or gallery takes under the header
    /// (Tauri: max-h min(28rem, 70vh)); past it they scroll.
    static let layoutHeight: CGFloat = 380

    /// An embed's row (a lock, or HTML or an iframe before Show): Tauri's size-8 tile in py-2.5.
    static let noticeHeight: CGFloat = 52

    /// The room a card with `rows` lines takes, under their column names or alone.
    static func height(rows: Int, columns: Bool = true) -> CGFloat {
        headerHeight + (columns && rows > 0 ? columnsHeight : 0) + CGFloat(max(1, min(rows, preview))) * rowHeight + footHeight
    }

    /// The room `fence` takes: a table by its rows, the other layouts what they
    /// asked for when last drawn (`fit`), up to a fixed box. A reusable collection's
    /// table past the preview takes that box too: it has no page that lists the
    /// rest. `rows` are the ones its filters keep; all of them until the notes'
    /// fields are read.
    @MainActor static func height(_ fence: CollectionFence, in store: VaultStore) -> CGFloat {
        let source = store.selection(of: fence), lens = store.lens(of: fence)
        return height(fence, of: source, lens: lens, isDeleted: store.view(of: fence) == .deleted,
                      fit: BlockFit.last(of: fence, as: CollectionEmbedCard.layout(lens, source.properties)))
    }

    @MainActor static func height(_ fence: CollectionFence, of source: CollectionSelection, lens: SavedView, isDeleted: Bool, rows: Int? = nil, fit: CGFloat? = nil) -> CGFloat {
        let all = source.notes.count
        if source.isLost { return headerHeight + rowHeight }
        if isDeleted { return headerHeight }
        if source.definition == nil, source.types.isEmpty { return height(rows: all, columns: false) }
        let isList = CollectionEmbedCard.layout(lens, source.properties) == .table && lens.tableGroup == nil && !scrolls(fence, rows: all)
        // Under any of them a type's block leads to its page; a collection's foot is part of its table.
        return isList ? height(rows: rows ?? all) : headerHeight + min(layoutHeight, fit ?? layoutHeight) + (source.definition == nil ? footHeight : 0)
    }

    static func scrolls(_ fence: CollectionFence, rows: Int) -> Bool {
        if case .definition = fence.selection { rows > preview } else { false }
    }
}

/// What a card can do to the fence it stands for.
struct EmbedActions {
    /// Shows the fence as typed.
    let edit: () -> Void
    /// Writes the fence anew (its whole block), or takes it out of the note
    /// with nil. Returns the way back, nil when nothing was written.
    let write: (String?) -> (() -> Void)?

    func remove() { _ = write(nil) }
}

/// The fence drawn as a live view of its notes (notes/embedded-collection.tsx):
/// one of a type's views, or a reusable collection's notes. A change goes to
/// the fence's lines, or to the saved view it names, which then changes
/// wherever it shows.
struct CollectionEmbedCard: View {
    /// The fence as the note has it.
    let written: CollectionFence
    let actions: EmbedActions
    /// The room the card needs, when its notes change under it.
    let onHeight: (CGFloat) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var values: [String: [String: FrontmatterValue]]?
    @State private var room: CGFloat = 600
    /// The room each layout drawn here asked for; a grid and a grouped table can't say.
    @State private var fits: [SavedView.Layout: CGFloat] = [:]
    @State private var addsNotes = false
    /// The rows picked in a reusable collection's table.
    @State private var selection = RowSelection()
    @State private var settingProperty = false
    @State private var showsOptions = false
    /// The view was just made: its options ask for its name.
    @State private var naming = false
    @State private var newName = ""
    /// The block's own settings while its options are open: the note takes
    /// them once, as they close, and its card is then a new one.
    @State private var draft: CollectionFence?

    private var fence: CollectionFence { draft ?? written }

    var body: some View {
        let fence = fence
        let source = store.selection(of: fence)
        let properties = source.properties
        let lens = store.lens(of: fence)
        let typed = source.notes.map { TypeRow(note: $0, values: values?[$0.path] ?? [:]) }
        let rows = TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        VStack(alignment: .leading, spacing: 0) {
            if source.isLost {
                reusableHeader(source, lens: lens, count: 0)
                message("Saved view “\(source.title)” could not be found.")
            } else if source.definition != nil {
                reusableHeader(source, lens: lens, count: rows.count)
                content(rows, lens: lens, source: source)
            } else if let type = source.types.first {
                typeBlock(type, lens: lens, typed: typed, rows: rows, source: source)
            } else {
                untyped(source)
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
        // Its room is known once the fields its filters ask about are.
        .onChange(of: values == nil ? nil : MacEmbedBlock.height(fence, of: source, lens: lens, isDeleted: store.view(of: fence) == .deleted, rows: rows.count, fit: fit(Self.layout(lens, properties))), initial: true) { if let height = $1 { onHeight(height) } }
        .onChange(of: showsOptions) { if !$1 { closeOptions() } }
        .onDisappear(perform: closeOptions)
        .task(id: source.notes.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = source.notes.map(\.path)
            values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
        }
        .task { await nameNewView() }
    }

    @ViewBuilder private func content(_ rows: [TypeRow], lens: SavedView, source: CollectionSelection) -> some View {
        let properties = source.properties, visible = properties.filter { lens.hidden?.contains($0.key) != true }
        let layout = Self.layout(lens, properties)
        switch layout {
        // Without the fields every note would stand in one lane, or have no day.
        case .board where values == nil, .calendar where values == nil, .timeline where values == nil:
            Color.clear.frame(height: box(layout))
        case .board:
            if let lane = Self.lane(lens, properties) {
                CollectionBoard(rows: rows, lane: lane, properties: visible, onFit: { keep($0, as: .board) }, write: write, create: { create(in: source, lens: lens, values: $0) })
                    .frame(height: box(.board))
            }
        case .grid:
            CollectionGrid(rows: rows, properties: visible).frame(height: MacEmbedBlock.layoutHeight)
        case .calendar:
            if let field = TypeLens.dateField(properties) {
                ScrollView { measured(CollectionCalendar(rows: rows, field: field), as: .calendar) }.frame(height: box(.calendar))
            }
        case .timeline:
            if let fields = TypeTimelineLayout.fields(properties, start: lens.start, end: lens.end) {
                ScrollView {
                    measured(CollectionTimeline(rows: rows, fields: fields, zoom: lens.zoom ?? .month) { level in change(quietly: true) { $0.zoom = level } }, as: .timeline)
                }
                .frame(height: box(.timeline))
            }
        default:
            if let key = lens.tableGroup, let property = properties.first(where: { $0.key == key }) {
                groupedTable(rows: rows, by: property, properties: properties, visible: visible, source: source)
            } else {
                table(rows: rows, properties: properties, visible: visible, source: source)
            }
        }
    }

    /// The box a layout is drawn in: as tall as it asks, up to the most it may take.
    private func box(_ layout: SavedView.Layout) -> CGFloat { min(MacEmbedBlock.layoutHeight, fit(layout) ?? MacEmbedBlock.layoutHeight) }

    private func fit(_ layout: SavedView.Layout) -> CGFloat? { fits[layout] ?? BlockFit.last(of: fence, as: layout) }

    private func keep(_ fit: CGFloat, as layout: SavedView.Layout) {
        fits[layout] = fit
        BlockFit.keep(fit, of: fence, as: layout)
    }

    private func measured(_ layout: some View, as kind: SavedView.Layout) -> some View {
        layout.onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { keep($0, as: kind) }
    }

    // MARK: A type's view

    @ViewBuilder private func typeBlock(_ type: NoteType, lens: SavedView, typed: [TypeRow], rows: [TypeRow], source: CollectionSelection) -> some View {
        let kept = store.view(of: fence)
        if kept == .deleted {
            LostBlockHeader(words: "This view was deleted", remove: remove) {
                BlockTypeName(type: type)
            } choice: {
                ChooseViewMenu(type: type) { show($0) }
            }
        } else {
            let saved: SavedView? = if case .saved(let view) = kept { view } else { nil }
            ViewBlockHeader(type: type, fence: fence, title: store.title(of: fence), saved: saved, count: rows.count,
                            menu: menu(type, saved: saved, lens: lens), showsOptions: $showsOptions, show: show, open: { open(type) }) {
                ViewOptions(type: type, view: lens, isSaved: saved != nil, choices: FilterChoices.values(typed, type.properties), naming: $naming, name: $newName,
                            rename: rename, change: { change($0) })
                    .cardKeys { showsOptions = false }
            }
            content(rows, lens: lens, source: source)
            openFoot(rows.count) { open(type) }
        }
    }

    private func menu(_ type: NoteType, saved: SavedView?, lens: SavedView) -> [MenuAction] {
        let keep: MenuAction = if saved == nil {
            .button("Save as a view", icon: "Layers") { save(in: type) }
        } else {
            .button("Change only here", icon: "PopOut") { detach(lens) }
        }
        return MenuAction.groups(
            [keep, .button("Edit as typed", icon: "Code") { actions.edit() }],
            [.button("Remove from note", icon: "Trash", destructive: true, remove)])
    }

    /// The same block on another of the type's views, or on all its notes.
    /// The settings it had of its own go with the choice, so that has a way back.
    private func show(_ view: SavedView?) {
        let had = fence.isOnlyHere
        guard let undo = actions.write(fence.showing(view).block), had else { return }
        session.notify("Now it shows “\(view?.name ?? CollectionFence.allNotes)”", undo: undo)
    }

    private func rename(_ name: String) {
        guard case .saved(let view) = store.view(of: fence), let type = store.type(of: fence) else { return }
        attempt { try store.renameView(view.id, to: name, of: type) }
    }

    /// The block's own settings become a view of the type, which asks for its name.
    private func save(in type: NoteType) {
        attempt {
            let made = try store.saveView(of: fence, in: type)
            session.namingView = made.view.id
            _ = actions.write(made.fence.block)
        }
    }

    /// From now on the block keeps the view's settings itself.
    private func detach(_ lens: SavedView) {
        guard let undo = actions.write(fence.detached(as: lens).block) else { return }
        session.notify("Now it changes only here", undo: undo)
    }

    private func remove() {
        guard let undo = actions.write(nil) else { return }
        session.notify("Removed from note", undo: undo)
    }

    /// A view this block has just made opens its options on its name.
    private func nameNewView() async {
        guard case .saved(let view) = store.view(of: written), session.namingView == view.id else { return }
        session.namingView = nil
        // The popover hangs from the header, which has to be in its place first.
        try? await Task.sleep(for: .milliseconds(120))
        naming = true
        showsOptions = true
    }

    private func closeOptions() {
        if naming {
            // A click away keeps the name typed; Esc has already given it up.
            naming = false
            rename(newName)
        }
        guard let next = draft else { return }
        draft = nil
        if next != written { _ = actions.write(next.block) }
    }

    // MARK: A removed type

    /// The notes that keep the tag of a type that is gone, by title.
    @ViewBuilder private func untyped(_ source: CollectionSelection) -> some View {
        LostBlockHeader(words: store.knowsTypes ? "No longer a type" : "", remove: remove) {
            KoreIcon(name: "Hash", size: 16).foregroundStyle(MacTokens.textSecondary)
            Text(tag).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
            BlockCount(count: source.notes.count)
        } choice: { EmptyView() }
        if source.notes.isEmpty { message("No notes yet") }
        ForEach(source.notes.prefix(MacEmbedBlock.preview).map { TypeRow(note: $0, values: [:]) }) { row in
            line(row, columns: [], finished: false, source: source, order: [])
        }
        openFoot(source.notes.count) { session.go(.tag(tag)) }
    }

    private var tag: String { if case .tag(let tag) = fence.selection { tag } else { "" } }

    /// The view's layout, or the table when the type lacks its field.
    static func layout(_ lens: SavedView, _ properties: [SchemaProperty]) -> SavedView.Layout {
        CollectionPage.fits(lens.noteLayout, properties) ? lens.noteLayout : .table
    }

    /// The board's lanes: the view's own, else the first field that can hold lanes.
    static func lane(_ lens: SavedView, _ properties: [SchemaProperty]) -> SchemaProperty? {
        if let key = lens.group, let property = properties.first(where: { $0.key == key && CollectionPage.laneKinds.contains($0.type) }) { return property }
        return properties.first { CollectionPage.laneKinds.contains($0.type) }
    }

    // MARK: A reusable collection

    private func reusableHeader(_ source: CollectionSelection, lens: SavedView, count: Int) -> some View {
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: "Sym-database", size: 16).foregroundStyle(MacTokens.textSecondary)
            Text(source.title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
            BlockCount(count: count)
            if !source.missing.isEmpty {
                Text(source.missing.count == 1 ? "1 unresolved source" : "\(source.missing.count) unresolved sources")
                    .font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).lineLimit(1)
                    .help(source.missing.joined(separator: "\n"))
            }
            Spacer(minLength: 0)
            if let definition = source.definition {
                reusableTools(lens, source.properties)
                StripButton(icon: "Settings", size: 14, muted: true, help: "Configure view") { session.configuringCollection = definition.note }
            }
            StripButton(icon: "Code", size: 14, muted: true, help: "Edit the embed as typed", action: actions.edit)
            StripButton(icon: "Trash", size: 14, muted: true, help: "Remove view from note", action: remove)
        }
        .blockHeader()
    }

    @ViewBuilder private func reusableTools(_ lens: SavedView, _ properties: [SchemaProperty]) -> some View {
        let layout = Self.layout(lens, properties)
        Menu {
            ForEach(CollectionFence.layouts.filter { CollectionPage.fits($0, properties) }) { option in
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
        .blockMenu()
        .accessibilityLabel("Layout")
        if layout == .table || layout == .board, !ViewGrouping(view: lens, properties: properties).fields.isEmpty {
            Menu { GroupChoices(view: lens, properties: properties) { change($0) } } label: { iconButton("Layers", help: "Group by") }
                .blockMenu()
                .accessibilityLabel("Group by")
        }
        if !properties.isEmpty {
            Menu {
                Section("Columns") { FieldChoices(properties: properties, hidden: lens.hidden ?? []) { keys in change { $0.hidden = keys } } }
            } label: { iconButton("Sliders", help: "Columns") }
                .blockMenu()
                .accessibilityLabel("Columns")
        }
    }

    private func iconButton(_ icon: String, help: String) -> some View {
        KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textMuted)
            .frame(width: 28, height: 28).contentShape(Rectangle())
            .iconHelp(help)
    }

    // MARK: The rows

    private func finished(_ rows: [TypeRow], _ properties: [SchemaProperty]) -> Set<String> {
        Set(rows.lazy.filter { TypeTableModel.finished($0, properties) }.map(\.id))
    }

    @ViewBuilder private func table(rows: [TypeRow], properties: [SchemaProperty], visible: [SchemaProperty], source: CollectionSelection) -> some View {
        let scrolls = MacEmbedBlock.scrolls(fence, rows: source.notes.count)
        let shown = scrolls ? rows : Array(rows.prefix(MacEmbedBlock.preview)), columns = EmbedColumns.fitting(visible, of: shown, in: room), over = finished(shown, properties)
        if rows.isEmpty {
            message(source.notes.isEmpty ? "No notes yet" : "No notes in this view")
        } else {
            EmbedColumns(columns: columns)
        }
        let lines = ForEach(shown) { row in
            line(row, columns: columns, finished: over.contains(row.id), source: source, order: shown)
        }
        if scrolls { ScrollView { LazyVStack(alignment: .leading, spacing: 0) { lines } } } else { lines }
        if let definition = source.definition {
            foot(definition.note, rows: rows, source: source)
        }
    }

    /// The way to the page that lists them all.
    private func openFoot(_ count: Int, _ open: @escaping () -> Void) -> some View {
        Button(action: open) { footLabel(count > MacEmbedBlock.preview ? "Open all \(count)" : "Open") }
            .buttonStyle(.korePlain)
            .frame(height: MacEmbedBlock.footHeight)
            .padding(.horizontal, MacTokens.space3)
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
        let columns = EmbedColumns.fitting(visible.filter { $0.key != property.key }, of: rows, in: room), over = finished(rows, properties)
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

    /// The type's page, on the view the block shows.
    private func open(_ type: NoteType) {
        if case .saved(let view) = store.view(of: fence) { session.go(.type(type.key), on: view.id) } else { session.go(.type(type.key)) }
    }

    /// One change to the settings, kept where the block has them: a view's
    /// shows wherever the view does, and says so unless it was a mere look
    /// around (`quietly`) or the view is still being made.
    private func change(quietly: Bool = false, _ edit: (inout SavedView) -> Void) {
        attempt {
            let kept = store.view(of: fence)
            if let own = try store.change(fence, edit) {
                if showsOptions { draft = own } else if own != written { _ = actions.write(own.block) }
            } else if case .saved(let before) = kept, let type = store.type(of: fence), !quietly, !naming {
                session.notify("Changed “\(before.name)” wherever it shows") { [store, session] in
                    do { try store.restoreSettings(of: before, in: type) } catch { session.notify("Couldn’t save the view", failed: true) }
                }
            }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { session.notify("Couldn’t save the view", failed: true) }
    }

    /// A board card moved or a cell picked: the note's field, written.
    private func write(_ note: NoteSummary, _ key: String, _ value: FrontmatterValue?) {
        CollectionWriter(store: store, session: session, values: Binding(get: { values ?? [:] }, set: { values = $0 })).set(note, key, value)
    }

    /// A new note where the card's notes are: of its type, or with what its
    /// collection's notes start with. Either way it fits the view it was made in.
    private func create(in source: CollectionSelection, lens: SavedView, values: [String: FrontmatterValue]) {
        guard let made = store.newNote(in: source, fitting: lens, values: values) else { session.notify("Could not create the note", failed: true); return }
        session.go(.note(made.path))
    }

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
            Button { create(in: source, lens: store.lens(of: fence), values: [:]) } label: { footLabel("New") }.buttonStyle(.korePlain)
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
struct EmbedColumns: View {
    let columns: [CollectionColumn]

    /// The first of `fields`, as many as leave the titles room to be read.
    static func fitting(_ fields: [SchemaProperty], of rows: [TypeRow], in room: CGFloat) -> [CollectionColumn] {
        var left = room - 2 * MacTokens.space3 - 180
        return fields.prefix(3).map { CollectionColumn($0, rows: rows) }.filter { column in
            left -= column.width
            return left >= 0
        }
    }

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

struct EmbedRow: View {
    let row: TypeRow
    let columns: [CollectionColumn]
    let finished: Bool
    var selected = false
    /// Takes the note out of a reusable collection.
    var leave: (() -> Void)? = nil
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
