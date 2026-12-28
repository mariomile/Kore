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
                failed("Couldn’t save the view.")
            }
        }
        self.filter = filter
        hide = { property in
            do {
                try withAnimation(.koreSnappy) { try state.setHidden(state.hidden + [property.key]) }
            } catch {
                failed("Couldn’t save the view.")
            }
        }
    }

    /// Sorts by `key` that way; the sort already on goes away.
    func sort(_ key: String, ascending: Bool) {
        let next = ViewSort(key: key, ascending: ascending)
        change { $0.sorts = $0.sorts.first == next ? [] : [next] }
    }
}

/// The menus that change the view.
@MainActor
enum TypeViewMenu {
    /// A sort's two directions, in the words of the field's kind, the one on ticked.
    static func sort(_ key: String, kind: String, sort: ViewSort?, commands: TypeViewCommands) -> [TypeMenuItem] {
        let words = TypeLens.sortWords(kind)
        return [(words.ascending, "ArrowUp", true), (words.descending, "ArrowDown", false)].map { title, icon, ascending in
            TypeMenuItem(title: title, icon: icon, ticked: sort == ViewSort(key: key, ascending: ascending)) { commands.sort(key, ascending: ascending) }
        }
    }

    /// A column header's: sort, then filter, group by and hide the field.
    static func column(_ property: SchemaProperty, sort: ViewSort?, commands: TypeViewCommands) -> [[TypeMenuItem]] {
        var items = [TypeMenuItem(title: "Filter by \(property.name)", icon: "Sym-filter") { commands.filter(property) }]
        if TypeLens.tableGroupable.contains(property.type) {
            items.append(TypeMenuItem(title: "Group by \(property.name)", icon: "Layers") { commands.change { $0.tableGroup = property.key } })
        }
        items.append(TypeMenuItem(title: "Hide", icon: "EyeClosed") { commands.hide(property) })
        return [Self.sort(property.key, kind: property.type, sort: sort, commands: commands), items]
    }
}

// MARK: A row's menus

/// One line of a menu, said once for the table, whose menus are UIKit's, and
/// for the list and the view's row, whose menus are SwiftUI's.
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
            TypeMenuItem(title: "Move to…", icon: "FolderMove") { actions.move(note) },
            TypeMenuItem(title: "Copy link", icon: "Link") { NoteShare.copyLink(note) },
            TypeMenuItem(title: "Send a copy…", icon: "Share") { actions.share(note) },
        ]
        return [items, [TypeMenuItem(title: "Move to Trash", icon: "Trash", destructive: true) { actions.delete(note) }]]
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
struct TypeMenu: View {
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
            Toggle(isOn: Binding(get: { ticked }, set: { _ in item.run() })) { label }
        } else {
            Button(role: item.destructive ? .destructive : nil) { item.run() } label: { label }
        }
    }

    @ViewBuilder private var label: some View {
        if let icon = item.icon { MenuLabel(item.title, icon: icon, destructive: item.destructive) } else { Text(item.title) }
    }
}

extension UIMenu {
    /// Those lines in a UIKit menu.
    static func lines(_ sections: [[TypeMenuItem]]) -> UIMenu {
        UIMenu(children: sections.map { items in UIMenu(options: .displayInline, children: items.map(element)) })
    }

    private static func element(_ item: TypeMenuItem) -> UIMenuElement {
        // UIKit reads an image's own colour, light and dark included.
        let image = item.icon.flatMap { UIImage.kore($0, size: 20) }.map { item.destructive ? $0 : $0.withTintColor(Tokens.textSecondary, renderingMode: .alwaysOriginal) }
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
            .panelWidth(Self.width)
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
