import Foundation

/// What a folder holds, its subfolders' notes included: the count its card
/// and row show and the newest notes its card's deck peeks.
struct FolderSummary: Equatable {
    var count = 0
    /// Newest first; ties keep the vault's order.
    var newest: [NoteSummary] = []
}

/// Every folder's summary from one pass over the vault (Astra report 05):
/// a folder page asked each card and row to filter all notes again.
enum FolderSummaries {
    static let deck = 3

    static func of(_ notes: some Sequence<NoteSummary>) -> [String: FolderSummary] {
        var map: [String: FolderSummary] = [:]
        for note in notes where !note.folder.isEmpty {
            var end = note.folder.endIndex
            while true {
                let folder = String(note.folder[..<end])
                map[folder, default: FolderSummary()].add(note)
                guard let slash = note.folder[..<end].lastIndex(of: "/") else { break }
                end = slash
            }
        }
        return map
    }

    @MainActor private static var cached: (store: ObjectIdentifier, version: Int, map: [String: FolderSummary])?

    /// The store's summaries, worked out again only when its notes change.
    @MainActor static func of(_ store: VaultStore) -> [String: FolderSummary] {
        let id = ObjectIdentifier(store)
        if let cached, cached.store == id, cached.version == store.notesVersion { return cached.map }
        let map = of(store.filed)
        cached = (id, store.notesVersion, map)
        return map
    }
}

private extension FolderSummary {
    mutating func add(_ note: NoteSummary) {
        count += 1
        guard newest.count < FolderSummaries.deck || note.modified > newest[newest.count - 1].modified else { return }
        let at = newest.firstIndex { note.modified > $0.modified } ?? newest.endIndex
        newest.insert(note, at: at)
        if newest.count > FolderSummaries.deck { newest.removeLast() }
    }
}
