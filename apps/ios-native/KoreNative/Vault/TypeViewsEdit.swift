import Foundation

/// The Views of a type's settings: what can be done to them before Save.
/// The views live in the draft (`TypeDefinition.views`); a type without any
/// lists the live one its page shows, saved once something is changed. A
/// view that needs a property the type lacks brings it, and takes it away
/// again while nobody touched it.
struct TypeViewsEdit {
    /// The layouts this app draws, in the order it offers them.
    let layouts: [SavedView.Layout]
    /// The view taken out last, for Undo.
    private(set) var removed: Removed?
    /// The vault's types: a view can use a property of a type this one builds on.
    var types: [NoteType] = []
    /// The type's one view while it has none saved, with the id it would be saved under.
    private var live: SavedView
    private let startedLive: Bool
    /// The properties that came with a view.
    private var brought: [TypeProperty] = []

    struct Removed {
        let view: SavedView
        let index: Int
        /// The properties that left with it, each with its place.
        let properties: [(property: TypeProperty, index: Int)]
    }

    init(of definition: TypeDefinition, live: SavedView, layouts: [SavedView.Layout]) {
        var live = live
        live.id = UUID().uuidString.lowercased()
        self.live = live
        self.layouts = layouts
        startedLive = definition.views.isEmpty
    }

    /// A new type's name can change its live view (Image: a grid), as long as
    /// nothing in the rows has been changed.
    mutating func follow(_ live: SavedView, in draft: TypeDefinition) {
        guard draft.views.isEmpty else { return }
        let id = self.live.id
        self.live = live
        self.live.id = id
    }

    // MARK: Reading

    /// The rows, in tab order.
    func views(in draft: TypeDefinition) -> [SavedView] { draft.views.isEmpty ? [live] : draft.views }

    /// The id the live view is saved under; nil when it isn't being saved.
    func savedLive(in draft: TypeDefinition) -> SavedView.ID? {
        startedLive && draft.views.contains { $0.id == live.id } ? live.id : nil
    }

    /// The layouts no view has yet.
    func missing(in draft: TypeDefinition) -> [SavedView.Layout] {
        let views = views(in: draft)
        return layouts.filter { layout in !views.contains { $0.view == layout } }
    }

    /// The layouts to add another view of.
    func present(in draft: TypeDefinition) -> [SavedView.Layout] {
        let views = views(in: draft)
        return layouts.filter { layout in views.contains { $0.view == layout } }
    }

    /// The layouts `view` can take: the ones offered, and its own.
    func choices(for view: SavedView) -> [SavedView.Layout] {
        layouts.contains(view.view) ? layouts : [view.view] + layouts
    }

    /// What the view does with the type's properties, or what it still needs.
    func detail(of view: SavedView, in draft: TypeDefinition) -> String {
        func by(_ verb: String, needs: String) -> String {
            guard let property = Self.field(of: view, in: properties(of: draft)) else { return needs }
            let name = property.name.trimmingCharacters(in: .whitespaces)
            let new = brought.contains { $0.id == property.id } ? ", a new property" : ""
            return "\(verb) \(name.isEmpty ? "a property without a name" : name)\(new)"
        }
        switch view.view {
        case .table: return "A column for each property"
        case .list: return layouts.contains(.list) ? "Whole titles, one under the other" : "A list on iPhone, a table on Mac"
        case .board: return by("Grouped by", needs: "Needs a Select or Status property")
        case .calendar: return by("Placed by", needs: "Needs a Date property")
        case .timeline: return by("Bars placed by", needs: "Needs a Date property")
        case .grid: return "Cards with covers"
        }
    }

    /// What the type's page draws with: its own properties, then the ones of
    /// the types it builds on.
    private func properties(of draft: TypeDefinition) -> [TypeProperty] {
        var all = draft.properties
        for parent in draft.parents {
            for property in types.first(where: { $0.key == NoteType.fold(parent) })?.properties ?? [] where !all.contains(where: { $0.key == property.key }) {
                all.append(TypeProperty(name: property.name, key: property.key, type: property.type))
            }
        }
        return all
    }

    /// The property a board lanes by, a calendar or a timeline places by.
    private static func field(of view: SavedView, in properties: [TypeProperty]) -> TypeProperty? {
        switch view.view {
        case .table, .list, .grid: return nil
        case .board:
            return properties.first { $0.key == view.group } ?? properties.first { TypeLens.boardGroupable.contains($0.type) }
        case .calendar: return properties.first { $0.type == "date" }
        case .timeline:
            let schema = properties.map { SchemaProperty(name: $0.name, key: $0.key, type: $0.type, options: [], target: nil) }
            let start = TypeTimelineLayout.fields(schema, start: view.start, end: view.end)?.start
            return properties.first { $0.key == start?.key }
        }
    }

    // MARK: Changing

    /// A new view with this layout, last; the layout of the view taken out
    /// last brings that one back as it was.
    @discardableResult mutating func add(_ layout: SavedView.Layout, to draft: inout TypeDefinition) -> SavedView.ID {
        var view = SavedView(id: UUID().uuidString.lowercased(), name: layout.label, view: layout)
        if let removed, removed.view.view == layout {
            view = removed.view
            putBack(removed.properties, in: &draft)
            self.removed = nil
        }
        view.name = TypeViews.uniqueName(view.name, among: views(in: draft).map(\.name))
        change(&draft) { $0.append(view) }
        bringField(for: view, to: &draft)
        return view.id
    }

    /// Takes a view out, with the property it brought if nothing else uses
    /// it. The last view stays.
    mutating func remove(_ id: SavedView.ID, from draft: inout TypeDefinition) {
        let views = views(in: draft)
        guard views.count > 1, let index = views.firstIndex(where: { $0.id == id }) else { return }
        change(&draft) { $0.remove(at: index) }
        removed = Removed(view: views[index], index: index, properties: takeUnusedFields(from: &draft))
    }

    mutating func undoRemove(in draft: inout TypeDefinition) {
        guard let removed else { return }
        putBack(removed.properties, in: &draft)
        var view = removed.view
        view.name = TypeViews.uniqueName(view.name, among: views(in: draft).map(\.name))
        change(&draft) { $0.insert(view, at: min(removed.index, $0.count)) }
        bringField(for: view, to: &draft)
        self.removed = nil
    }

    func move(_ id: SavedView.ID, by step: Int, in draft: inout TypeDefinition) {
        change(&draft) { views in
            guard let from = views.firstIndex(where: { $0.id == id }), views.indices.contains(from + step) else { return }
            views.swapAt(from, from + step)
        }
    }

    /// A list's own drag: `destination` counts the places before the move.
    func move(fromOffsets source: IndexSet, toOffset destination: Int, in draft: inout TypeDefinition) {
        change(&draft) { $0.relocate(fromOffsets: source, toOffset: destination) }
    }

    /// Names a view, never the same as another; an empty name changes nothing.
    func rename(_ id: SavedView.ID, to name: String, in draft: inout TypeDefinition) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change(&draft) { views in
            guard let index = views.firstIndex(where: { $0.id == id }) else { return }
            views[index].name = TypeViews.uniqueName(name, among: views.filter { $0.id != id }.map(\.name))
        }
    }

    /// Another layout for a view; its name follows while it is the layout's own.
    mutating func setLayout(_ id: SavedView.ID, _ layout: SavedView.Layout, in draft: inout TypeDefinition) {
        guard var view = views(in: draft).first(where: { $0.id == id }), view.view != layout else { return }
        let named = Self.hasDefaultName(view)
        view.view = layout
        change(&draft) { views in
            guard let index = views.firstIndex(where: { $0.id == id }) else { return }
            if named { view.name = TypeViews.uniqueName(layout.label, among: views.filter { $0.id != id }.map(\.name)) }
            views[index] = view
        }
        bringField(for: view, to: &draft)
        takeUnusedFields(from: &draft)
    }

    /// "Board", "Board 2".
    private static func hasDefaultName(_ view: SavedView) -> Bool {
        guard view.name.hasPrefix(view.view.label) else { return false }
        let rest = view.name.dropFirst(view.view.label.count)
        return rest.isEmpty || (rest.first == " " && Int(rest.dropFirst()) != nil)
    }

    /// Edits the rows; back at the untouched live view, nothing is left to save.
    private func change(_ draft: inout TypeDefinition, _ edit: (inout [SavedView]) -> Void) {
        var views = views(in: draft)
        edit(&views)
        draft.views = startedLive && views == [live] ? [] : views
    }

    // MARK: The property a view needs

    private mutating func bringField(for view: SavedView, to draft: inout TypeDefinition) {
        let starter: TypeProperty
        switch view.view {
        case .table, .list, .grid: return
        case .board: starter = TypeProperty(name: "Status", key: "status", type: "status", options: ["To do", "In progress", "Done"])
        case .calendar, .timeline: starter = TypeProperty(name: "Date", key: "date", type: "date")
        }
        let properties = properties(of: draft)
        guard Self.field(of: view, in: properties) == nil else { return }
        let property = TypeEditing.freeStarter(starter, among: properties)
        brought.append(property)
        draft.properties.append(property)
    }

    /// Takes out the properties views brought that no view uses and nobody edited.
    @discardableResult private func takeUnusedFields(from draft: inout TypeDefinition) -> [(property: TypeProperty, index: Int)] {
        let properties = properties(of: draft)
        let used = views(in: draft).compactMap { Self.field(of: $0, in: properties)?.id }
        var taken: [(property: TypeProperty, index: Int)] = []
        for property in brought where !used.contains(property.id) {
            guard let index = draft.properties.firstIndex(where: { $0.id == property.id }), draft.properties[index] == property else { continue }
            taken.append((draft.properties.remove(at: index), index))
        }
        return taken
    }

    private func putBack(_ properties: [(property: TypeProperty, index: Int)], in draft: inout TypeDefinition) {
        for (property, index) in properties.reversed() where !draft.properties.contains(where: { $0.key == property.key }) {
            draft.properties.insert(property, at: min(index, draft.properties.count))
        }
    }
}
