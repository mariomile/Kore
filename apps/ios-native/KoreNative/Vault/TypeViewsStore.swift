import Foundation

/// Where the settings a ` ```collection ` fence draws with are kept.
enum FenceView: Equatable, Sendable {
    /// In the fence: its own lines.
    case own
    /// In the type's note: one of its saved views, the same wherever it shows.
    case saved(SavedView)
    /// The fence names a view its type no longer has.
    case deleted
}

enum TypeViewsError: LocalizedError {
    case gone
    var errorDescription: String? { "The view is no longer there." }
}

extension [SavedView] {
    /// Changes the view `id`; throws when another device deleted it meanwhile.
    mutating func change(_ id: String, _ edit: (inout SavedView) throws -> Void) throws {
        guard let index = firstIndex(where: { $0.id == id }) else { throw TypeViewsError.gone }
        try edit(&self[index])
    }

    /// Names the view `id`; an empty name changes nothing.
    mutating func rename(_ id: String, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        try change(id) { $0.name = name }
    }

    /// Adds `view` with an id of its own and a name no other has, and returns
    /// it as added. On a type with no saved view, `live` is saved first, so
    /// it stays a view to come back to.
    mutating func add(_ view: SavedView, live: SavedView) -> SavedView {
        if isEmpty {
            var kept = live
            kept.id = SavedView.newID()
            append(kept)
        }
        var added = view
        added.id = SavedView.newID()
        added.name = TypeViews.uniqueName(view.name, among: map(\.name))
        append(added)
        return added
    }

    /// Puts back a view that was deleted from `place`.
    mutating func restore(_ view: SavedView, at place: Int) {
        guard !contains(where: { $0.id == view.id }) else { return }
        insert(view, at: Swift.min(place, count))
    }
}

extension SavedView {
    /// All of a type's notes, as a view to choose.
    static let allNotes = SavedView(id: "", name: CollectionFence.allNotes, view: .table)

    static func newID() -> String { UUID().uuidString.lowercased() }

    /// What a view starts out called where nobody has named it yet.
    static let newName = "New view"

    /// What it filters by, for a row that opens its filters.
    func filterWords(_ properties: [SchemaProperty]) -> String {
        TypeLens.summary(filters.map { TypeLens.label($0, properties: properties) }) ?? "None"
    }

    /// Where a change to it shows: `notes` hold a block of it, nil while they
    /// are counted.
    func reach(of type: NoteType, notes: Int?) -> String {
        let blocks = switch notes {
        case nil, 0: ""
        case 1: " and 1 note"
        case let count?: " and \(count) notes"
        }
        return "Saved in “\(name)”: \(type.name) page\(blocks)."
    }
}

/// What this device alone keeps of a type's page.
enum TypePageMemory {
    static func key(_ name: String, of typeKey: String) -> String { "kore.type.\(name).\(typeKey)" }

    /// The fields left out of the views that have none of their own.
    static func hidden(of typeKey: String, in defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: key("hidden", of: typeKey)) ?? []
    }
}

/// A type's saved views, changed from any page that shows one of them.
extension VaultStore {
    /// Changes the views the type's note holds now, whoever wrote them last,
    /// and returns them: every page follows, and so does sync.
    @discardableResult
    func changeViews(of type: NoteType, _ edit: (inout [SavedView]) throws -> Void) throws -> [SavedView] {
        var after: [SavedView] = []
        try vault.edit(type.path) { text in
            let before = TypeViews.parse(in: text)
            after = before
            try edit(&after)
            return after == before ? text : TypeViews.written(after, over: text)
        }
        // The pages follow now; the type's note is read again behind them.
        if let index = types.firstIndex(where: { $0.key == type.key }) { types[index].views = after }
        noteChangedOnDisk(type.path)
        return after
    }

    /// Names the view `id`.
    func renameView(_ id: String, to name: String, of type: NoteType) throws {
        try changeViews(of: type) { try $0.rename(id, to: name) }
    }

    /// Undoes a change: the view's settings as `before` had them, under the
    /// name it has now.
    func restoreSettings(of before: SavedView, in type: NoteType) throws {
        try changeViews(of: type) { views in
            try views.change(before.id) { view in
                let name = view.name
                view = before
                view.name = name
            }
        }
    }

    // MARK: In a note

    /// The type a fence shows the notes of; nil for a reusable collection,
    /// and for a tag that is no type.
    func type(of fence: CollectionFence) -> NoteType? {
        if case .tag(let tag) = fence.selection { type(NoteType.fold(tag)) } else { nil }
    }

    /// Where `fence` keeps the settings it draws with.
    func view(of fence: CollectionFence) -> FenceView {
        guard fence.saved != nil, let type = type(of: fence) else { return .own }
        return fence.savedView(in: type.views).map(FenceView.saved) ?? .deleted
    }

    /// The settings `fence` draws with, its hidden fields always said: its
    /// saved view's when it names one, else its own.
    func lens(of fence: CollectionFence) -> SavedView {
        guard case .saved(var view) = view(of: fence), let type = type(of: fence) else { return fence.lens }
        view.hidden = view.hidden ?? TypePageMemory.hidden(of: type.key)
        return view
    }

    /// Changes the settings `fence` draws with where it keeps them. Returns
    /// the fence to write in the note, or nil when they went to the type's
    /// saved view and the note stays as it is.
    func change(_ fence: CollectionFence, _ edit: (inout SavedView) throws -> Void) throws -> CollectionFence? {
        guard case .saved(let view) = view(of: fence), let type = type(of: fence) else {
            var lens = fence.lens
            try edit(&lens)
            return fence.with(lens)
        }
        try changeViews(of: type) { try $0.change(view.id, edit) }
        return nil
    }

    /// What the block of `fence` is called: its view's name.
    func title(of fence: CollectionFence) -> String {
        if case .saved(let view) = view(of: fence) { view.name } else { fence.ownName }
    }

    /// A new view of `type`, shaped as `view`, and the block that shows it.
    func addView(_ view: SavedView, to type: NoteType) throws -> (view: SavedView, fence: CollectionFence) {
        var added = view
        try changeViews(of: type) { added = $0.add(view, live: TypeViewState.live(of: type.key)) }
        return (added, CollectionFence(selection: .tag(type.tag), saved: added.id))
    }

    /// The settings `fence` has of its own, saved as a view of its type; the
    /// block then shows that view.
    func saveView(of fence: CollectionFence, in type: NoteType) throws -> (view: SavedView, fence: CollectionFence) {
        var view = fence.lens
        view.name = fence.name ?? SavedView.newName
        let added = try addView(view, to: type).view
        return (added, fence.showing(added))
    }

    /// Puts a block that shows `view` of `type` (all its notes with nil) at
    /// the end of the note at `path`, made when it is today's and missing.
    func show(_ view: SavedView?, of type: NoteType, in path: String) throws {
        let block = CollectionFence(selection: .tag(type.tag), saved: view?.id).block
        try vault.add(to: path) { NoteBlocks.appending(block, to: $0) }
        noteChangedOnDisk(path)
    }

    /// A new note where `source`'s notes are: of its type, or with what its
    /// collection's notes start with. It has what `view` asks for, so that it
    /// shows there, under the `values` given.
    func newNote(in source: CollectionSelection, fitting view: SavedView, values: [String: FrontmatterValue] = [:]) -> NoteSummary? {
        let values = TypeLens.starting(view, source.properties).merging(values) { _, given in given }
        guard let definition = source.definition else { return source.types.first.flatMap { newNote(of: $0, values: values) } }
        return try? newNote(inCollection: definition.note, values: values)
    }

    /// How many notes hold a block that shows `view` of `type`.
    func notesShowing(_ view: SavedView, of type: NoteType) async -> Int {
        let vault = vault
        return await Task.detached(priority: .userInitiated) {
            // The index finds the notes with the words; their blocks say which view.
            let paths = vault.index?.rows("""
                SELECT n.path FROM search_fts f JOIN notes n ON n.id = f.rowid
                WHERE search_fts MATCH 'body:"tag" AND body:"saved"' AND n.kind != 'template'
                """) { $0.text(0) } ?? []
            return paths.filter { path in
                guard let text = try? vault.read(path) else { return false }
                return CollectionFence.all(in: text).contains { fence in
                    guard case .tag(let tag) = fence.selection, NoteType.fold(tag) == type.key else { return false }
                    return fence.savedView(in: type.views)?.id == view.id
                }
            }.count
        }.value
    }
}
