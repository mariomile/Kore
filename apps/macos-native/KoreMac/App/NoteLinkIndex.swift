import Foundation

/// The first note in list order matching any spelling wins, even when an
/// alias precedes another note's exact title. Keep indices so previews and
/// other metadata always come from the current list.
struct NoteLinkIndex: Sendable {
    private var positions: [String: Int] = [:]

    init(_ notes: [NoteSummary]) {
        for (index, note) in notes.enumerated() {
            if Task.isCancelled { return }
            let path = note.path.lowercased()
            let stem = ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
            for key in [path, note.title.lowercased(), stem.lowercased()] where positions[key] == nil {
                positions[key] = index
            }
            if path.hasSuffix(".md") {
                let key = String(path.dropLast(3))
                if positions[key] == nil { positions[key] = index }
            }
            for alias in note.aliases {
                let key = alias.lowercased()
                if positions[key] == nil { positions[key] = index }
            }
        }
    }

    subscript(folded: String) -> Int? { positions[folded] }
}

/// Warm against a snapshot. A change to the list immediately retires the
/// snapshot, even if its background build is still in flight.
@MainActor final class NoteLinkLookup {
    private weak var owner: VaultStore?
    private var version: Int?
    private var index: NoteLinkIndex?
    private var build: Task<NoteLinkIndex, Never>?

    func prepare(_ store: VaultStore) {
        guard owner !== store || version != store.notesVersion else { return }
        build?.cancel()
        owner = store
        let revision = store.notesVersion
        version = revision
        index = nil
        let task = Task.detached(priority: .utility) { [notes = store.notes] in NoteLinkIndex(notes) }
        build = task
        Task { [weak self, weak store] in
            let ready = await task.value
            guard let self, let store, !task.isCancelled, self.owner === store, store.notesVersion == revision else { return }
            self.index = ready
            self.build = nil
        }
    }

    func note(_ folded: String, in store: VaultStore) -> NoteSummary? {
        prepare(store)
        let notes = store.notes
        if let index { return index[folded].map { notes[$0] } }
        // A click before the index is ready must never create a duplicate note.
        let markdown = folded + ".md"
        return notes.first { note in
            let path = note.path.lowercased()
            return path == folded || path == markdown || note.title.lowercased() == folded
                || ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() == folded
                || note.aliases.contains { $0.lowercased() == folded }
        }
    }
}
