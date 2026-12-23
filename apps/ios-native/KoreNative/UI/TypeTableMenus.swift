import SwiftUI
import UIKit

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
    var share: (NoteSummary) -> Void = { _ in }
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

// MARK: A row's menus

/// One line of a menu on a row, said once for the table, whose menus are
/// UIKit's, and for the list, whose menus are SwiftUI's.
struct TypeMenuItem: Identifiable {
    let title: String
    var icon: String?
    /// Whether a choice is the one on; nil for what is no choice.
    var ticked: Bool?
    var destructive = false
    /// The menu this line opens, when it opens one.
    var sections: [[TypeMenuItem]] = []
    var run: @MainActor () -> Void = {}
    var id: String { title }
}

@MainActor
enum TypeRowMenu {
    /// A row's long press.
    static func note(_ row: TypeRow, properties: [SchemaProperty], actions: TypeRowActions) -> [[TypeMenuItem]] {
        let note = row.note
        var items = [TypeMenuItem(title: "Peek", icon: "Eye") { actions.peek(note) }]
        if let status = properties.first(where: { $0.type == "status" }), !actions.isReadOnly(status) {
            items.append(TypeMenuItem(title: "Change \(status.name.lowercased())", icon: "Check", sections: options(row, status, actions: actions)))
        }
        items += [
            TypeMenuItem(title: "Copy Link", icon: "Link") { NoteShare.copyLink(note) },
            TypeMenuItem(title: "Share", icon: "Share") { actions.share(note) },
            TypeMenuItem(title: "Move to folder", icon: "FolderMove") { actions.move(note) },
        ]
        return [items, [TypeMenuItem(title: "Delete", icon: "Trash", destructive: true) { actions.delete(note) }]]
    }

    /// The options of a select field, the current one ticked; picking it
    /// again clears the value.
    static func options(_ row: TypeRow, _ property: SchemaProperty, actions: TypeRowActions) -> [[TypeMenuItem]] {
        let current = TypeLens.cell(row, property).text
        let options = property.options + (current.isEmpty || property.options.contains(current) ? [] : [current])
        let choices = options.map { option in
            TypeMenuItem(title: option, ticked: option == current) {
                Haptics.selection()
                actions.set(row.note, property, option == current ? nil : .string(option))
            }
        }
        return [choices, [TypeMenuItem(title: "Other value", icon: "Pencil") { actions.edit(row.note, property) }]]
    }
}

/// Those lines in a SwiftUI menu.
private struct TypeMenu: View {
    let sections: [[TypeMenuItem]]

    var body: some View {
        ForEach(sections.indices, id: \.self) { index in
            Section { ForEach(sections[index]) { TypeMenuLine(item: $0) } }
        }
    }
}

private struct TypeMenuLine: View {
    let item: TypeMenuItem

    var body: some View {
        if !item.sections.isEmpty {
            Menu { TypeMenu(sections: item.sections) } label: { label }
        } else if let ticked = item.ticked {
            Toggle(item.title, isOn: Binding(get: { ticked }, set: { _ in item.run() }))
        } else {
            Button(role: item.destructive ? .destructive : nil) { item.run() } label: { label }
        }
    }

    @ViewBuilder private var label: some View {
        if let icon = item.icon { Label(item.title, image: icon) } else { Text(item.title) }
    }
}

extension UIMenu {
    /// Those lines in a UIKit menu.
    static func lines(_ sections: [[TypeMenuItem]]) -> UIMenu {
        UIMenu(children: sections.map { items in UIMenu(options: .displayInline, children: items.map(element)) })
    }

    private static func element(_ item: TypeMenuItem) -> UIMenuElement {
        let image = item.icon.flatMap { UIImage.kore($0, size: 20) }
        if !item.sections.isEmpty { return UIMenu(title: item.title, image: image, children: lines(item.sections).children) }
        return UIAction(title: item.title, image: image, attributes: item.destructive ? .destructive : [], state: item.ticked == true ? .on : .off) { _ in item.run() }
    }
}

/// The note a long press lifts, drawn as the list draws it.
struct TypeRowPreview: View {
    let row: TypeRow
    let plot: TypeTablePlot
    /// A preview is hosted outside the page's environment.
    let store: VaultStore

    static let width: CGFloat = 344

    var body: some View {
        TypeListRow(row: row, columns: plot.columns.map(\.property), finished: plot.finished.contains(row.id))
            .padding(Tokens.space2)
            .frame(width: Self.width)
            .background(Color(token: Tokens.surface))
            .environment(store)
    }
}

extension View {
    /// The long press on a note of a list: the note, lifted, with its menu.
    func typeRowMenu(_ row: TypeRow, plot: TypeTablePlot, actions: TypeRowActions, store: VaultStore) -> some View {
        contextMenu {
            TypeMenu(sections: TypeRowMenu.note(row, properties: plot.properties, actions: actions))
        } preview: {
            TypeRowPreview(row: row, plot: plot, store: store)
        }
    }
}
