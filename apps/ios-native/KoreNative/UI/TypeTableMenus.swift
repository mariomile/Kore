import SwiftUI

/// What a row and its cells can ask of the table that owns them. One object
/// for every row, so a row compares by its note alone and redraws only when
/// that note changes.
@MainActor
final class TypeRowActions {
    var open: (NoteSummary) -> Void = { _ in }
    /// A tap on a cell: a tick flips, another value opens its editor.
    var tap: (NoteSummary, SchemaProperty) -> Void = { _, _ in }
    var set: (NoteSummary, SchemaProperty, FrontmatterValue?) -> Void = { _, _, _ in }
    var edit: (NoteSummary, SchemaProperty) -> Void = { _, _ in }
    var toggle: (BoardLane) -> Void = { _ in }
    var add: (BoardLane, SchemaProperty) -> Void = { _, _ in }
    var addTitled: (String) -> Void = { _ in }
    var peek: (NoteSummary) -> Void = { _ in }
    var move: (NoteSummary) -> Void = { _ in }
    var delete: (NoteSummary) -> Void = { _ in }
    var isReadOnly: (SchemaProperty) -> Bool = { _ in false }
}

/// What a column's menu changes in the view on screen.
struct TypeViewCommands {
    let change: ((inout SavedView) -> Void) -> Void
    let filter: (SchemaProperty) -> Void
    let hide: (SchemaProperty) -> Void

    @MainActor init(_ state: TypeViewState, filter: @escaping (SchemaProperty) -> Void, failed: @escaping (String) -> Void) {
        change = { edit in
            Haptics.selection()
            do {
                try withAnimation(.koreSnappy) { try state.change(edit) }
            } catch {
                failed("Couldn't save the view.")
            }
        }
        self.filter = filter
        hide = { property in withAnimation(.koreSnappy) { state.setHidden(state.hidden + [property.key]) } }
    }

    /// Sorts by `key` that way; the sort already on goes away.
    func sort(_ key: String, ascending: Bool) {
        let next = ViewSort(key: key, ascending: ascending)
        change { $0.sorts = $0.sorts.first == next ? [] : [next] }
    }
}

/// A sort's two directions, in the words of the field's kind, the one on ticked.
struct TypeSortMenu: View {
    let key: String
    let kind: String
    let sort: ViewSort?
    let commands: TypeViewCommands

    var body: some View {
        let words = TypeLens.sortWords(kind)
        choice(words.ascending, "ArrowUp", ascending: true)
        choice(words.descending, "ArrowDown", ascending: false)
    }

    private func choice(_ title: String, _ icon: String, ascending: Bool) -> some View {
        Toggle(isOn: Binding(get: { sort == ViewSort(key: key, ascending: ascending) },
                             set: { _ in commands.sort(key, ascending: ascending) })) {
            Label(title, image: icon)
        }
    }
}

/// A column header's menu: sort, then filter, group by and hide the field.
struct TypeColumnMenu: View {
    let property: SchemaProperty
    let sort: ViewSort?
    let commands: TypeViewCommands

    var body: some View {
        Section { TypeSortMenu(key: property.key, kind: property.type, sort: sort, commands: commands) }
        Section {
            Button { commands.filter(property) } label: { Label("Filter by \(property.name)", image: "Sym-filter") }
            if TypeLens.tableGroupable.contains(property.type) {
                Button { commands.change { $0.tableGroup = property.key } } label: { Label("Group by \(property.name)", image: "Layers") }
            }
            Button { commands.hide(property) } label: { Label("Hide", image: "EyeClosed") }
        }
    }
}

/// The options of a select cell, the current one ticked; tapping it again
/// clears the value.
struct TypeOptionMenu: View {
    let row: TypeRow
    let property: SchemaProperty
    let actions: TypeRowActions

    var body: some View {
        let current = TypeLens.cell(row, property).text
        let options = property.options + (current.isEmpty || property.options.contains(current) ? [] : [current])
        ForEach(options, id: \.self) { option in
            Toggle(option, isOn: Binding(get: { option == current }, set: { _ in
                Haptics.selection()
                actions.set(row.note, property, option == current ? nil : .string(option))
            }))
        }
        Divider()
        Button { actions.edit(row.note, property) } label: { Label("Other value", image: "Pencil") }
    }
}

/// A row's long-press menu.
struct TypeRowMenu: View {
    let row: TypeRow
    let properties: [SchemaProperty]
    let actions: TypeRowActions

    var body: some View {
        Button { actions.peek(row.note) } label: { Label("Peek", image: "Eye") }
        if let status = properties.first(where: { $0.type == "status" }), !actions.isReadOnly(status) {
            Menu {
                TypeOptionMenu(row: row, property: status, actions: actions)
            } label: { Label("Change \(status.name.lowercased())", image: "Check") }
        }
        NoteActions(note: row.note)
        Button { actions.move(row.note) } label: { Label("Move to folder", image: "FolderMove") }
        Divider()
        Button(role: .destructive) { actions.delete(row.note) } label: { Label("Delete", image: "Trash") }
    }
}

extension View {
    /// The long press on a note's row: the note as the list draws it, lifted,
    /// with its menu.
    func typeRowMenu(_ row: TypeRow, plot: TypeTablePlot, actions: TypeRowActions, store: VaultStore) -> some View {
        contextMenu {
            TypeRowMenu(row: row, properties: plot.properties, actions: actions).environment(store)
        } preview: {
            // Hosted outside this view's environment.
            TypeListRow(row: row, columns: plot.columns.map(\.property), finished: plot.finished.contains(row.id))
                .padding(Tokens.space2)
                .frame(width: 344)
                .background(Color(token: Tokens.surface))
                .environment(store)
        }
    }
}
