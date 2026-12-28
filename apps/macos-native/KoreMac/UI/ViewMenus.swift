import SwiftUI

/// What a view does with a type's notes, as menus: the same choices in the
/// tools of the type's page and in the options of a block in a note.
struct ViewGrouping {
    let view: SavedView
    let properties: [SchemaProperty]

    private var isBoard: Bool { view.view == .board }
    /// The fields that can be a board's lanes, or a table's groups.
    var fields: [SchemaProperty] {
        let kinds = isBoard ? CollectionPage.laneKinds : TypeLens.tableGroupable
        return properties.filter { kinds.contains($0.type) }
    }
    var key: String? { isBoard ? view.group ?? fields.first?.key : view.tableGroup }
    var name: String? { fields.first { $0.key == key }?.name }
}

typealias ViewChange = ((inout SavedView) -> Void) -> Void

struct GroupChoices: View {
    let view: SavedView
    let properties: [SchemaProperty]
    let change: ViewChange

    var body: some View {
        let grouping = ViewGrouping(view: view, properties: properties), isBoard = view.view == .board
        if !isBoard {
            Toggle("None", isOn: Binding(get: { grouping.key == nil }, set: { _ in change { $0.tableGroup = nil } }))
        }
        ForEach(grouping.fields, id: \.key) { property in
            Toggle(property.name, isOn: Binding(get: { grouping.key == property.key }, set: { _ in
                change { if isBoard { $0.group = property.key } else { $0.tableGroup = property.key } }
            }))
        }
    }
}

struct SortChoices: View {
    let view: SavedView
    let properties: [SchemaProperty]
    let change: ViewChange

    var body: some View {
        ForEach(TypeLens.sortFields(properties), id: \.key) { field in
            Button {
                change { $0.sorts = TypeLens.cycle($0.sorts, key: field.key) }
            } label: {
                if let current = view.sorts.first(where: { $0.key == field.key }) {
                    Label(field.name, image: current.ascending ? "ArrowUp" : "ArrowDown").menuIcon()
                } else {
                    Text(field.name)
                }
            }
        }
        if !view.sorts.isEmpty {
            Divider()
            Button("Clear sorting") { change { $0.sorts = [] } }
        }
    }
}

/// The filters in force, each a click away from gone, then what every field offers.
struct FilterFields: View {
    let view: SavedView
    let properties: [SchemaProperty]
    /// The values each field's filter offers, by field key.
    let choices: [String: [String]]
    let change: ViewChange

    var body: some View {
        ForEach(Array(view.filters.enumerated()), id: \.offset) { index, filter in
            Button {
                change { $0.filters.remove(at: index) }
            } label: {
                Label(TypeLens.label(filter, properties: properties), image: "Close").menuIcon()
            }
        }
        if !view.filters.isEmpty { Divider() }
        ForEach(properties, id: \.key) { property in
            Menu(property.name) {
                FilterChoices(property: property, values: choices[property.key] ?? property.options) { filter in change { if !$0.filters.contains(filter) { $0.filters.append(filter) } } }
            }
        }
        if view.filters.count > 1 {
            Divider()
            Toggle("Match any", isOn: Binding(get: { view.match == .any }, set: { any in change { $0.match = any ? .any : .all } }))
        }
    }

    /// The filters in a few words: the one there is, or how many.
    static func summary(_ words: [String]) -> String? {
        guard let first = words.first else { return nil }
        let all = words.count == 1 ? first : "\(words.count) filters"
        return all.count > 32 ? all.prefix(31) + "…" : all
    }
}

struct FieldChoices: View {
    let properties: [SchemaProperty]
    let hidden: [String]
    let hide: ([String]) -> Void

    var body: some View {
        ForEach(properties, id: \.key) { property in
            Toggle(property.name, isOn: Binding(get: { !hidden.contains(property.key) }, set: { shown in
                let others = hidden.filter { $0 != property.key }
                hide(shown ? others : others + [property.key])
            }))
        }
    }
}
