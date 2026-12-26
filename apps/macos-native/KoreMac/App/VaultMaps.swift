import Foundation

/// The whole vault's map, with and without its days, kept while the vault is
/// open: the Graph shows the one it has at once and takes the new one after.
@MainActor
@Observable
final class VaultMaps {
    private struct Held {
        let map: VaultMap
        /// `VaultStore.revision` when it was read.
        let revision: Int
    }

    private var root: URL?
    private var held: [Bool: Held] = [:]

    /// The last map read of `store`'s vault, or none yet.
    func map(of store: VaultStore, daily: Bool) -> VaultMap? { root == store.vault.root ? held[daily]?.map : nil }

    /// The map of the vault as it is now; nil when it can't be read or the task is cancelled.
    func read(_ store: VaultStore, daily: Bool) async -> VaultMap? {
        let vault = store.vault, revision = store.revision, former = map(of: store, daily: daily)
        if let former, held[daily]?.revision == revision { return former }
        guard let map = await cancellableDetached({ VaultMap.read(vault, daily: daily, after: former) }), !Task.isCancelled else { return nil }
        if root != vault.root { (root, held) = (vault.root, [:]) }
        held[daily] = Held(map: map, revision: revision)
        return map
    }

    /// The group of the note at `path`, once the Graph has been open. A note
    /// with no links is in one only for its folder.
    func group(of path: String, in store: VaultStore) -> (name: String, part: GraphPart)? {
        guard let map = map(of: store, daily: false), map.isGrouped, let note = map.place(of: path), map.degrees[note] > 0 else { return nil }
        return map.named(map.group(of: note))
    }

    /// What a tab showing `part` says after "Graph".
    func title(of part: GraphPart, in store: VaultStore?) -> String {
        let name = { (hub: String) -> String in
            if let store, let map = self.map(of: store, daily: false), let group = map.group(at: hub) { return map.groups[group].name }
            return store?.note(at: hub)?.displayTitle ?? NoteNaming.stem(hub)
        }
        return switch part {
        case .group(let hub): name(hub)
        case .pair(let first, let second): "\(name(first)) and \(name(second))"
        case .unlinked: "Unlinked notes"
        }
    }
}
