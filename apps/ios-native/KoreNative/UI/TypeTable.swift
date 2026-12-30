import SwiftUI

/// A type's notes (or a base's) as rows, drawn as a table or as a list. This
/// view reads the notes' fields, keeps which groups are folded and does what
/// a row or a cell asks: open, edit a value, peek, move, delete. A picked
/// value shows at once (Tauri #935) and goes back, with a note saying so,
/// only if the write fails.
struct TypeTable: View {
    let type: NoteType
    var layout = SavedView.Layout.table
    var query = ""
    /// What the view filters, sorts and groups by.
    var lens = SavedView(id: SavedView.liveID, name: "Table", view: .table)
    /// Fields left out.
    var hidden: Set<String> = []
    /// The columns that stay put (TypeViewState.frozen).
    var frozen = TypeViewState.frozenTitle
    /// Rows from elsewhere (a base) in place of the type's notes.
    var source: TypeSource?
    /// Leaves out the types that build on this one (TypeViewState.ownOnly).
    var ownOnly = false
    /// What a column's menu changes in the view.
    let commands: TypeViewCommands
    let open: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.writeFailed) private var writeFailed
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var loaded = false
    @State private var pathsOnce = Once<TypeRowsKey, [String]>()
    @State private var keptOnce = Once<TypeRowsKey, TypeRows>()
    @State private var widthsOnce = Once<TypeTablePlot.WidthsKey, [String: CGFloat]>()
    @State private var plotOnce = Once<TypeTablePlot.Key, TypeTablePlot>()
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    /// Groups shut to their head, by lane.
    @State private var folded: Set<String> = []
    /// The cell whose editor is open.
    @State private var editing: CellTarget?
    @State private var peeking: NoteSummary?
    @State private var moving: NoteSummary?
    @State private var trashing: TrashAsk?
    @State private var actions = TypeRowActions()

    struct CellTarget: Identifiable {
        let note: NoteSummary
        let property: SchemaProperty
        var id: String { note.path + "\u{0}" + property.key }
    }

    var body: some View {
        let paths = pathsOnce(TypeRowsKey(type: type, lens: lens, values: [:], source: source, ownOnly: ownOnly, store: store)) {
            (source?.notes ?? store.notes(ofType: type.key, ownOnly: ownOnly)).map(\.path)
        }
        Group {
            // Nothing before the fields are read: the table would be sorted,
            // measured and built twice while the page opens, once for no values.
            // A screen tall meanwhile: titles on their way from another layout are drawn over it.
            if loaded { rows } else { Color.clear.containerRelativeFrame(.vertical) }
        }
        .task(id: paths + [String(store.revision), String(source?.revision ?? 0)]) {
            guard let read = await TypeSource.values(of: paths, in: store, source: source) else { return }
            values = read
            loaded = true
        }
        .sheet(item: $editing) { target in
            CellEditor(field: field(target), model: cellModel(target.note)) { editing = nil }
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $peeking) { note in
            ScrollView { NotePreview(note: note).frame(maxWidth: .infinity, alignment: .leading) }
                .background(Color(token: Tokens.surface))
                .presentationDetents([.medium, .large])
                .environment(store)
        }
        .movesNote($moving)
        .asksTrash($trashing)
    }

    @ViewBuilder private var rows: some View {
        let properties = type.properties
        let rowsKey = TypeRowsKey(type: type, lens: lens, values: values, source: source, ownOnly: ownOnly, store: store)
        let typeRows = keptOnce(rowsKey) { TypeLens.kept(type: type, lens: lens, values: values, source: source, ownOnly: ownOnly, store: store) }
        // From every row, so the columns hold still while a search narrows them.
        let widths = layout == .list ? nil : widthsOnce(TypeTablePlot.WidthsKey(rows: rowsKey, textSize: textSize)) { TypeTablePlot.widths(properties, typeRows.kept) }
        // A search looks inside the folded groups too.
        let folded = TypeSearch.words(query).isEmpty ? folded : []
        let plot = plotOnce(TypeTablePlot.Key(rows: rowsKey, query: query, hidden: hidden, folded: folded, frozen: frozen, widths: widths)) {
            TypeTablePlot(rows: TypeLens.search(typeRows.kept, query, properties: properties), properties: properties, lens: lens, hidden: hidden, folded: folded, frozen: frozen, widths: widths)
        }
        if plot.lines.isEmpty {
            empty
        } else if layout == .list {
            TypeList(plot: plot, actions: wired())
        } else {
            TypeTableGrid(plot: plot, lens: lens, commands: commands, actions: wired())
        }
    }

    @ViewBuilder private var empty: some View {
        let words = TypeSearch.words(query)
        Group {
            if source != nil, words.isEmpty {
                EmptyState(title: "No notes", icon: "TableView", message: "No notes in this view.")
            } else if !words.isEmpty || !lens.filters.isEmpty {
                EmptyState(title: "No matches", icon: "SearchOff", message: TypeLens.noMatch(in: type.name, query: query))
            } else {
                EmptyState(title: "No \(type.name.lowercased()) yet", icon: type.symbol ?? "Sym-widget", message: "Tap + to write the first one.")
            }
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity)
    }

    // MARK: What a row asks

    /// The one object every row holds, pointed at this version of the view.
    private func wired() -> TypeRowActions {
        actions.open = open
        actions.tap = tapped
        actions.set = { note, property, value in write(note) { NoteText.settingProperty($0, key: property.key, value: value) } }
        actions.edit = { editing = CellTarget(note: $0, property: $1) }
        actions.toggle = { lane in withAnimation(.koreSnappy) { if folded.remove(lane.id) == nil { folded.insert(lane.id) } } }
        actions.add = add
        actions.addTitled = addTitled
        actions.peek = { peeking = $0 }
        actions.move = { moving = $0 }
        actions.delete = { trashing = .note($0, in: store) }
        actions.share = { [vault = store.vault] in NoteShare.show($0, in: vault) }
        actions.isReadOnly = { source?.readOnly.contains($0.key) == true }
        return actions
    }

    /// A new note already in `lane`, opened to write in.
    private func add(to lane: BoardLane, of property: SchemaProperty) {
        Haptics.impact(.light)
        // A base's formula is computed: a note never starts with one.
        let fields = source?.readOnly.contains(property.key) == true ? [:] : TypeBoardLayout.starting(lane, property: property)
        if let note = source.map({ $0.create(nil, fields) }) ?? store.newNote(of: type, values: TypeLens.starting(lens, type.properties).merging(fields) { _, lane in lane }) {
            open(note)
        } else {
            writeFailed("Couldn’t create the note.")
        }
    }

    /// The last row's note: it stays in the table, ready for the next one.
    private func addTitled(_ title: String) {
        let note = source.map { $0.create(title, [:]) } ?? store.newNote(of: type, titled: title, values: TypeLens.starting(lens, type.properties))
        if note != nil {
            Haptics.notify(.success)
        } else {
            writeFailed("Couldn’t add \(title).")
        }
    }

    // MARK: Editing

    /// Kinds a cell edits; the computed ones open the note instead.
    private func field(_ target: CellTarget) -> NoteField {
        let values = (self.values[target.note.path] ?? [:]).map { (key: $0.key, value: $0.value) }
        let schema = TagSchema(tag: type.tag, icon: type.icon, properties: type.properties)
        return NoteField.fields(values: values, schemas: [schema]).first { $0.key == target.property.key }
            ?? NoteField(key: target.property.key, name: target.property.name, kind: .text, options: [], target: nil, value: nil)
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
        guard let text = try? vault.read(note.path) else {
            writeFailed("Couldn’t read \(note.displayTitle).")
            return
        }
        guard let next = change(text), next != text else { return }
        let before = values[note.path]
        values[note.path] = Self.values(of: next)
        do {
            _ = try vault.save(next, to: note.path, base: text)
            store.noteChangedOnDisk(note.path)
        } catch {
            values[note.path] = before
            writeFailed("Couldn’t save \(note.displayTitle). The value is back as it was.")
            Haptics.notify(.error)
        }
    }

    static func values(of text: String) -> [String: FrontmatterValue] {
        Dictionary(NoteText.frontmatterValues(text).map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
    }
}

/// A cell's value in its sheet. Done writes it before the sheet goes, so the
/// table behind already shows it.
private struct CellEditor: View {
    let field: NoteField
    /// One for as long as the sheet is up, while the table behind draws again.
    @State var model: NoteChromeModel
    let close: () -> Void

    var body: some View {
        NavigationStack {
            PropertyEditor(field: field, model: model)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            model.writeTyped()
                            close()
                        } label: { Label("Done", image: "Check") }
                            .accessibilityIdentifier("cell-done")
                    }
                }
        }
    }
}

extension EnvironmentValues {
    /// Shows a note that a write failed (the screen around the view owns it).
    @Entry var writeFailed: (String) -> Void = { _ in }
}
