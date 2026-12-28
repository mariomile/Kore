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

/// A type's saved views, changed from any page that shows one of them.
extension VaultStore {
    enum TypeViewError: LocalizedError {
        case gone
        var errorDescription: String? { "The view is no longer there." }
    }

    /// Writes `views` into the type's note: every page follows, and so does sync.
    func saveViews(_ views: [SavedView], of type: NoteType) throws {
        try changeViews(of: type) { $0 = views }
    }

    /// Changes the views the type's note holds now, whoever wrote them last.
    func changeViews(of type: NoteType, _ edit: (inout [SavedView]) throws -> Void) throws {
        let text = try vault.edit(type.path) { text in
            let before = TypeViews.parse(in: text)
            var views = before
            try edit(&views)
            return views == before ? text : TypeViews.written(views, over: text)
        }
        // The pages follow now; the type's note is read again behind them.
        if let index = types.firstIndex(where: { $0.key == type.key }) { types[index].views = TypeViews.parse(in: text) }
        noteChangedOnDisk(type.path)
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

    /// `fence` with the settings it draws with, its saved view's when it names one.
    func shown(_ fence: CollectionFence) -> CollectionFence {
        guard case .saved(let view) = view(of: fence), let type = type(of: fence) else { return fence }
        var next = fence.with(view)
        next.hidden = view.hidden ?? TypeViewState.keptHidden(of: type.key)
        return next
    }

    /// Keeps the settings `next` draws with where `fence` has them. Returns
    /// the fence to write in the note, or nil when they went to the type's
    /// saved view and the note stays as it is.
    func keep(_ next: CollectionFence, for fence: CollectionFence) throws -> CollectionFence? {
        guard case .saved(let view) = view(of: fence), let type = type(of: fence) else { return next }
        let shown = shown(fence)
        try changeViews(of: type) { views in
            guard let index = views.firstIndex(where: { $0.id == view.id }) else { throw TypeViewError.gone }
            views[index] = views[index].taking(next, hidesFields: next.hidden != shown.hidden)
        }
        return nil
    }
}

private extension SavedView {
    /// This view with the settings of `fence`, its name and id as they are.
    /// What a layout doesn't use stays with the view for when it comes back.
    func taking(_ fence: CollectionFence, hidesFields: Bool) -> SavedView {
        var next = self
        // A list draws as a table in a note: only another layout replaces it.
        if !(view == .list && fence.view == .table) { next.view = fence.view }
        next.sorts = fence.sorts
        if fence.view == .board { next.group = fence.group } else { next.tableGroup = fence.group }
        next.match = fence.match
        next.filters = fence.filters
        if fence.view == .timeline {
            next.start = fence.start
            next.end = fence.end
            next.zoom = fence.zoom
        }
        if hidesFields { next.hidden = fence.hidden }
        return next
    }
}
