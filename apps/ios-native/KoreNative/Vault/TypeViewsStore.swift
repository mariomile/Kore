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
}
