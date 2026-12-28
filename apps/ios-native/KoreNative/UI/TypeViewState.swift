import Foundation
import Observation

/// A type page's views and the one it shows (Tauri's
/// use-collection-view-settings on the phone). A type with saved views shows
/// one of them, and every change to its layout, filters, sorts or grouping
/// is written back into the type's note, so the Mac sees it too. A type
/// without saved views shows one live view whose layout, sorts and grouping
/// stay on this device and whose filters last while the page is open. The
/// page opens on the first view. Frozen columns are this device's, per type,
/// and so are the hidden fields until a saved view has its own.
@MainActor @Observable
final class TypeViewState {
    let typeKey: String
    private(set) var saved: [SavedView]
    private(set) var live: SavedView
    private(set) var activeID: String
    /// The fields this device leaves out, for a view that has none of its own.
    private var keptHidden: [String]
    /// The columns that stay put: "" none, `$title` the title, or a field
    /// key (everything up to it).
    private(set) var frozen: String
    /// Column widths a header-edge drag set on this device, in points, by
    /// field key or `$title` (Tauri's collection columns `widths`).
    private(set) var widths: [String: Double]
    /// "Only #tag" (tag-children-filter.tsx): leaves out the notes of the
    /// types that build on this one, while the page is open.
    var ownOnly = false
    @ObservationIgnored private let defaults: UserDefaults
    /// Applies a change to the views where they are kept, as they stand
    /// there now, and returns them.
    typealias Write = ((inout [SavedView]) throws -> Void) throws -> [SavedView]
    @ObservationIgnored private let write: Write

    static let frozenTitle = "$title"

    /// Set for a base: its file's columns keep the hidden fields.
    @ObservationIgnored var onHidden: (([String]) -> Void)?

    /// Told which view the person chose, for a page that remembers it.
    @ObservationIgnored var onShow: ((String) -> Void)?

    /// The id each type's settings saved its live view under, while Kore runs.
    private static var savedLive: [String: String] = [:]

    /// The page shows `opening`, or the first view.
    init(type: NoteType, saved: [SavedView], opening: String? = nil, defaults: UserDefaults = .standard, write: @escaping Write) {
        typeKey = type.key
        self.defaults = defaults
        self.write = write
        self.saved = saved
        let k = { TypePageMemory.key($0, of: type.key) }
        live = Self.live(of: type.key, defaults: defaults)
        activeID = opening ?? saved.first?.id ?? SavedView.liveID
        keptHidden = TypePageMemory.hidden(of: type.key, in: defaults)
        frozen = defaults.string(forKey: k("freeze")) ?? Self.frozenTitle
        widths = (defaults.dictionary(forKey: k("widths")) as? [String: Double]) ?? [:]
    }

    /// The one view a type without saved views shows on this device.
    static func live(of typeKey: String, defaults: UserDefaults = .standard) -> SavedView {
        let k = { TypePageMemory.key($0, of: typeKey) }
        let layout = defaults.string(forKey: k("view")).flatMap(SavedView.Layout.init(rawValue:)) ?? (typeKey == "image" ? .grid : .table)
        let sorts = (defaults.stringArray(forKey: k("sorts")) ?? []).compactMap { item -> ViewSort? in
            let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0] == "asc" || parts[0] == "desc" else { return nil }
            return ViewSort(key: parts[1], ascending: parts[0] == "asc")
        }
        return SavedView(id: SavedView.liveID, name: layout.label, view: layout, sorts: sorts,
                         group: defaults.string(forKey: k("group")).flatMap { $0.isEmpty ? nil : $0 },
                         tableGroup: defaults.string(forKey: k("tableGroup")),
                         zoom: defaults.string(forKey: k("zoom")).flatMap(SavedView.Zoom.init(rawValue:)))
    }

    private func key(_ name: String) -> String { TypePageMemory.key(name, of: typeKey) }

    /// The views the sheet lists: the saved ones, or the live one alone.
    var views: [SavedView] { saved.isEmpty ? [live] : saved }

    /// The view on screen.
    var current: SavedView { saved.first { $0.id == activeID } ?? saved.first ?? live }

    /// The type's note changed on disk (a sync, the Mac, its settings): its
    /// views follow, and so does the one on screen when the settings saved
    /// the live view (`liveSaved`).
    func reload(_ views: [SavedView]) {
        guard views != saved else { return }
        let wasLive = saved.isEmpty
        saved = views
        if wasLive, let id = Self.savedLive[typeKey] { show(id) }
    }

    /// The settings saved the live view under `id`: the page stays on it,
    /// wherever it now stands among the tabs.
    static func liveSaved(as id: String, of typeKey: String) { savedLive[typeKey] = id }

    /// The page is opened again: on `view`, or on the first one.
    func open(on view: String?) { activeID = view ?? saved.first?.id ?? SavedView.liveID }

    /// A change to the saved views, as they stand where they are kept.
    private func changeSaved(_ edit: (inout [SavedView]) throws -> Void) throws { saved = try write(edit) }

    // MARK: The view on screen

    /// Changes the view on screen: a saved one is written back at once.
    func change(_ edit: (inout SavedView) -> Void) throws { try change(current.id, edit) }

    /// Changes the view `id`; the live one while none is saved.
    func change(_ id: String, _ edit: (inout SavedView) -> Void) throws {
        if !saved.isEmpty {
            try changeSaved { try $0.change(id, edit) }
        } else {
            edit(&live)
            live.name = live.view.label
            defaults.set(live.view.rawValue, forKey: key("view"))
            defaults.set(live.sorts.map { "\($0.ascending ? "asc" : "desc"):\($0.key)" }, forKey: key("sorts"))
            defaults.set(live.group ?? "", forKey: key("group"))
            if let zoom = live.zoom { defaults.set(zoom.rawValue, forKey: key("zoom")) }
            if let group = live.tableGroup { defaults.set(group, forKey: key("tableGroup")) } else { defaults.removeObject(forKey: key("tableGroup")) }
        }
    }

    /// Fields the view on screen leaves out.
    var hidden: [String] { onHidden == nil ? current.hidden ?? keptHidden : keptHidden }

    /// Hidden fields read from where they are kept (a base's columns), not a change to write.
    func adoptHidden(_ keys: [String]) {
        keptHidden = keys
    }

    /// A saved view keeps its own, on every device; a live one this device's.
    func setHidden(_ keys: [String]) throws {
        if let onHidden {
            keptHidden = keys
            onHidden(keys)
        } else if saved.isEmpty {
            keptHidden = keys
            defaults.set(keys, forKey: key("hidden"))
        } else {
            try change { $0.hidden = keys }
        }
    }

    /// A note's block: the one view it shows, changed where the block keeps it.
    static func fence(type: NoteType, lens: SavedView, change: @escaping ((inout SavedView) throws -> Void) throws -> SavedView) -> TypeViewState {
        TypeViewState(type: type, saved: [lens], defaults: UserDefaults(suiteName: "kore.fence") ?? .standard) { edit in
            [try change { view in
                var views = [view]
                try edit(&views)
                if let next = views.first { view = next }
            }]
        }
    }

    /// Sets one column's width (nil: back to its default, a double-click on the edge).
    func setWidth(_ column: String, _ points: Double?) {
        if let points { widths[column] = points } else { widths.removeValue(forKey: column) }
        defaults.set(widths, forKey: key("widths"))
    }

    func setFrozen(_ value: String) {
        frozen = value
        defaults.set(value, forKey: key("freeze"))
    }

    // MARK: Saved views

    func show(_ id: String) {
        activeID = id
        onShow?(id)
    }

    /// A new view with this layout, keeping what the current one filters,
    /// sorts and groups by. The first one also saves the live view, so it
    /// stays a view to come back to.
    @discardableResult
    func add(_ layout: SavedView.Layout, named name: String? = nil) throws -> SavedView {
        var view = current
        view.name = name ?? layout.label
        view.view = layout
        let live = live
        try changeSaved { view = $0.add(view, live: live) }
        show(view.id)
        return view
    }

    func rename(_ id: String, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, saved.contains(where: { $0.id == id }) else { return }
        try changeSaved { try $0.change(id) { $0.name = name } }
    }

    func setLayout(_ id: String, _ layout: SavedView.Layout) throws {
        if saved.isEmpty { try change { $0.view = layout }; return }
        guard saved.contains(where: { $0.id == id }) else { return }
        try changeSaved { try $0.change(id) { $0.view = layout } }
    }

    /// Deletes a saved view and returns it with its place, for `restore`; the
    /// last one stays. Deleting the one on screen shows the first left.
    @discardableResult
    func delete(_ id: String) throws -> (view: SavedView, place: Int)? {
        guard saved.count > 1, let place = saved.firstIndex(where: { $0.id == id }) else { return nil }
        let view = saved[place]
        let wasShown = current.id == id
        try changeSaved { views in
            guard views.count > 1 else { return }
            views.removeAll { $0.id == id }
        }
        if wasShown, let first = saved.first { show(first.id) }
        return (view, place)
    }

    /// Undoes `delete`, the view on screen again.
    func restore(_ view: SavedView, at place: Int) throws {
        try changeSaved { $0.restore(view, at: place) }
        show(view.id)
    }

    /// A base's views are its file's: no other order, and no note shows them.
    var isBase: Bool { onHidden != nil }

    /// Whether the views can take another order.
    var canReorder: Bool { !isBase && saved.count > 1 }

    /// Puts a view at `place` among the tabs. The first is the one the type
    /// opens on; the one on screen stays on screen.
    func move(_ id: String, to place: Int) throws {
        guard canReorder, let from = saved.firstIndex(where: { $0.id == id }), saved.indices.contains(place), from != place else { return }
        let shown = current.id
        try changeSaved { views in
            guard let from = views.firstIndex(where: { $0.id == id }) else { throw TypeViewsError.gone }
            views.insert(views.remove(at: from), at: min(place, views.count))
        }
        show(shown)
    }

    /// A list's own drag: `destination` counts the places before the move.
    func move(fromOffsets source: IndexSet, toOffset destination: Int) throws {
        guard let from = source.first, saved.indices.contains(from) else { return }
        try move(saved[from].id, to: destination > from ? destination - 1 : destination)
    }
}

extension SavedView {
    /// Lights the options button: a filter, a sort, or a table's grouping.
    var narrowed: Bool {
        !filters.isEmpty || !sorts.isEmpty || (tableGroup != nil && [.table, .list, .timeline].contains(view))
    }
}

/// Rows a type page's table and cards show in place of a type's notes: a
/// base's view, already filtered and sorted by the base engine, with its
/// formula columns computed and kept read-only.
struct TypeSource {
    /// The rows, in the order to show them.
    let notes: [NoteSummary]
    /// Formula values per note path, laid over the notes' own fields.
    let computed: [String: [String: FrontmatterValue]]
    /// Fields a cell never edits (formulas): tapping one opens the note.
    let readOnly: Set<String>
    /// Bumped each time the rows are recomputed, so the views reload values.
    let revision: Int
    /// A new note for the view (title, then fields a board lane or the view implies).
    let create: (String?, [String: FrontmatterValue]) -> NoteSummary?
    /// The rows' own fields as the base read them for this run, by path,
    /// and the store's revision then: while it stands, the views show these
    /// instead of opening the notes again.
    var stored: (fields: [String: [String: FrontmatterValue]], revision: Int)? = nil

    /// The field values of the rows at `paths`, formulas laid over: what
    /// the base read when it holds every row and nothing changed since, else the notes' frontmatter
    /// read off the main thread in batches. Nil when the caller was
    /// cancelled meanwhile: a load a newer one replaced must not land.
    @MainActor static func values(of paths: [String], in store: VaultStore, source: TypeSource?) async -> [String: [String: FrontmatterValue]]? {
        let vault = store.vault
        if let read = source?.stored, read.revision == store.revision, paths.allSatisfy({ read.fields[$0] != nil }) {
            let stored = read.fields
            var own: [String: [String: FrontmatterValue]] = [:]
            for path in paths { if let fields = stored[path], !fields.isEmpty { own[path] = fields } }
            return merged(own, source)
        }
        let read = await cancellableDetached {
            var result: [String: [String: FrontmatterValue]] = [:]
            for start in stride(from: 0, to: paths.count, by: 128) {
                if Task.isCancelled { break }
                result.merge(vault.frontmatter(of: Array(paths[start..<min(start + 128, paths.count)]))) { _, new in new }
            }
            return result
        }
        guard !Task.isCancelled else { return nil }
        return merged(read, source)
    }

    static func merged(_ values: [String: [String: FrontmatterValue]], _ source: TypeSource?) -> [String: [String: FrontmatterValue]] {
        guard let source, !source.computed.isEmpty else { return values }
        var out = values
        for (path, extra) in source.computed { out[path, default: [:]].merge(extra) { _, new in new } }
        return out
    }
}
