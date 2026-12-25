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
    /// An HTML embed once shown (Tauri's frame, h-96).
    static let htmlFrameHeight: CGFloat = 384

    /// The room a table card with `rows` rows takes.
    static func height(rows: Int) -> CGFloat {
        headerHeight + (rows > 0 ? columnsHeight : 0) + CGFloat(max(1, min(rows, preview))) * rowHeight + footHeight
    }

    /// The room `fence` takes: a table by its rows, the other layouts a fixed box.
    @MainActor static func height(_ fence: CollectionFence, rows: Int) -> CGFloat {
        fence.view == .table && fence.group == nil ? height(rows: rows) : headerHeight + layoutHeight
    }
}

/// What a collection fence picks: its type, and its notes (the tag's, or a
/// definition note's sources, as the iPhone card reads them).
@MainActor enum CollectionEmbedSource {
    static func resolve(_ fence: CollectionFence, in store: VaultStore, session: MacSession) -> (type: NoteType?, title: String, notes: [NoteSummary]) {
        func type(_ tag: String) -> NoteType? {
            let key = NoteType.fold(tag)
            return store.types.first { $0.key == key }
        }
        func bare(_ link: String) -> String { link.replacingOccurrences(of: #"^\[\[|\]\]$"#, with: "", options: .regularExpression) }
        var tags: [String] = [], include: [String] = [], exclude: [String] = []
        var title = ""
        switch fence.selection {
        case .tag(let tag):
            tags = [tag]
            title = type(tag)?.name ?? "#" + tag
        case .definition(let reference):
            title = bare(reference).components(separatedBy: "|")[0]
            if let note = session.linkedNote(bare(reference)), let text = try? store.vault.read(note.path),
               let head = NoteText.splitFrontmatter(text).0,
               let kore = TypeYAML.parse(head)["kore"] as? [String: Any],
               let sources = kore["sources"] as? [String: Any] {
                func list(_ key: String) -> [String] { (sources[key] as? [Any] ?? []).map { "\($0)" } }
                tags = list("tags").map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
                include = list("include"); exclude = list("exclude")
            }
        }
        var seen = Set<String>()
        var notes: [NoteSummary] = []
        for tag in tags {
            for note in store.notes(ofType: NoteType.fold(tag)) where seen.insert(note.path).inserted { notes.append(note) }
        }
        for link in include {
            if let note = session.linkedNote(bare(link)), seen.insert(note.path).inserted { notes.append(note) }
        }
        let out = Set(exclude.compactMap { session.linkedNote(bare($0))?.path })
        return (tags.lazy.compactMap(type).first, title, notes.filter { !out.contains($0.path) })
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
/// note. Every change is a line of the fence, so the note stays the truth.
struct CollectionEmbedCard: View {
    let fence: CollectionFence
    let actions: EmbedActions
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    @State private var room: CGFloat = 600

    var body: some View {
        let source = CollectionEmbedSource.resolve(fence, in: store, session: session)
        let properties = source.type?.properties ?? []
        let lens = fence.lens
        let typed = source.notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let rows = TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        let visible = properties.filter { !fence.hidden.contains($0.key) }
        let layout = Self.layout(fence, properties)
        VStack(alignment: .leading, spacing: 0) {
            header(source: source, properties: properties, layout: layout, count: rows.count)
            switch layout {
            case .board:
                if let lane = Self.lane(fence, properties) {
                    CollectionBoard(rows: rows, lane: lane, properties: visible, write: write, create: { create(source.type, values: $0) })
                        .frame(height: MacEmbedBlock.layoutHeight)
                }
            case .grid:
                CollectionGrid(rows: rows, properties: visible).frame(height: MacEmbedBlock.layoutHeight)
            case .calendar:
                if let field = TypeLens.dateField(properties) {
                    ScrollView { CollectionCalendar(rows: rows, field: field) }.frame(height: MacEmbedBlock.layoutHeight)
                }
            default:
                if let key = fence.group, let property = properties.first(where: { $0.key == key }) {
                    groupedTable(rows: rows, by: property, properties: properties, visible: visible)
                } else {
                    table(rows: rows, properties: properties, visible: visible, type: source.type)
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surfaceApp))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("embed.collection")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .task(id: source.notes.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = source.notes.map(\.path)
            values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
        }
    }

    /// The fence's layout, or the table when the type lacks its field.
    static func layout(_ fence: CollectionFence, _ properties: [SchemaProperty]) -> SavedView.Layout {
        CollectionPage.fits(fence.view, properties) ? fence.view : .table
    }

    /// The board's lanes: the fence's `group:`, else the first field that can hold lanes.
    static func lane(_ fence: CollectionFence, _ properties: [SchemaProperty]) -> SchemaProperty? {
        if let key = fence.group, let property = properties.first(where: { $0.key == key && CollectionPage.laneKinds.contains($0.type) }) { return property }
        return properties.first { CollectionPage.laneKinds.contains($0.type) }
    }

    private func header(source: (type: NoteType?, title: String, notes: [NoteSummary]), properties: [SchemaProperty], layout: SavedView.Layout, count: Int) -> some View {
        HStack(spacing: MacTokens.space2) {
            if let type = source.type { TypeGlyph(type: type, size: 16) } else { KoreIcon(name: "Sym-database", size: 16).foregroundStyle(MacTokens.textSecondary) }
            Text(source.title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
            Text("\(count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).monospacedDigit()
            Spacer(minLength: 0)
            if source.type != nil {
                Menu {
                    ForEach(CollectionFence.layouts.filter { CollectionPage.fits($0, properties) }, id: \.self) { option in
                        Toggle(option.label, isOn: Binding(get: { option == layout }, set: { _ in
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
                    let current = layout == .board ? Self.lane(fence, properties)?.key : fence.group
                    Menu {
                        if layout == .table {
                            Toggle("None", isOn: Binding(get: { current == nil }, set: { _ in change { $0.group = nil } }))
                        }
                        ForEach(groupable, id: \.key) { property in
                            Toggle(property.name, isOn: Binding(get: { current == property.key }, set: { _ in change { $0.group = property.key } }))
                        }
                    } label: { iconButton("Layers", help: "Group by") }
                    .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Group by")
                }
                if !properties.isEmpty {
                    Menu {
                        Section("Columns") {
                            ForEach(properties, id: \.key) { property in
                                Toggle(property.name, isOn: Binding(get: { !fence.hidden.contains(property.key) }, set: { shown in
                                    change { next in
                                        next.hidden.removeAll { $0 == property.key }
                                        if !shown { next.hidden.append(property.key) }
                                    }
                                }))
                            }
                        }
                    } label: { iconButton("Sliders", help: "Columns") }
                    .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Columns")
                }
                roundButton("ExternalLink", help: "Open \(source.title) in its page") { if let type = source.type { session.go(.type(type.key)) } }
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

    @ViewBuilder private func table(rows: [TypeRow], properties: [SchemaProperty], visible: [SchemaProperty], type: NoteType?) -> some View {
        let shown = Array(rows.prefix(MacEmbedBlock.preview)), columns = self.columns(shown, visible), over = finished(shown, properties)
        if rows.isEmpty {
            Text("No notes yet").font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                .frame(height: MacEmbedBlock.rowHeight).padding(.horizontal, MacTokens.space3)
        } else {
            EmbedColumns(columns: columns)
        }
        ForEach(shown) { row in
            EmbedRow(row: row, columns: columns, finished: over.contains(row.id))
        }
        HStack {
            Button {
                if let type { session.go(.type(type.key)) }
            } label: {
                Text(rows.count > MacEmbedBlock.preview ? "Open all \(rows.count)" : "Open")
                    .font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
            }
            .buttonStyle(.korePlain)
            .disabled(type == nil)
            Spacer(minLength: 0)
        }
        .frame(height: MacEmbedBlock.footHeight)
        .padding(.horizontal, MacTokens.space3)
    }

    /// `group:` on a table: a group's label over its rows (Plan 29 V1b).
    private func groupedTable(rows: [TypeRow], by property: SchemaProperty, properties: [SchemaProperty], visible: [SchemaProperty]) -> some View {
        let columns = self.columns(rows, visible.filter { $0.key != property.key }), over = finished(rows, properties)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(TypeBoardLayout.lanes(rows, by: property).filter { !$0.rows.isEmpty }) { lane in
                        CollectionGroupLabel(lane: lane)
                            .padding(.horizontal, MacTokens.space3)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .overlay(alignment: .bottom) { GridLine() }
                        ForEach(lane.rows) { row in EmbedRow(row: row, columns: columns, finished: over.contains(row.id)) }
                    }
                } header: {
                    EmbedColumns(columns: columns)
                }
            }
            .padding(.bottom, MacTokens.space3)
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

    /// One change to the fence, written back as its block.
    private func change(_ edit: (inout CollectionFence) -> Void) {
        var next = fence
        edit(&next)
        guard next != fence else { return }
        actions.change(next.block)
    }

    /// A board card moved or a cell picked: the note's field, written.
    private func write(_ note: NoteSummary, _ key: String, _ value: FrontmatterValue?) {
        CollectionWriter(store: store, session: session, values: $values).set(note, key, value)
    }

    private func create(_ type: NoteType?, values: [String: FrontmatterValue]) {
        guard let type else { return }
        guard let note = store.newNote(of: type, values: values) else { session.notify("Could not create the note", failed: true); return }
        session.go(.note(note.path))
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
    @Environment(MacSession.self) private var session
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
        .background(hovering ? MacTokens.surfaceHover : .clear)
        .contentShape(Rectangle())
        .onPointer { hovering = $0 }
        .onTapGesture { session.go(.note(row.note.path)) }
    }
}
