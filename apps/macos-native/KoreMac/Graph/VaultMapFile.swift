import Foundation

extension VaultMap {
    /// The map of `vault` as it is now. It goes on from `former`, the one on
    /// screen, or from the places kept in the last launch, so only what
    /// changed moves. Nil when the vault can't be read or the task is
    /// cancelled. Off the main thread.
    static func read(_ vault: Vault, daily: Bool, after former: VaultMap? = nil) -> VaultMap? {
        guard let links = vault.links(daily: daily) else { return nil }
        if let former, former.links == links { return former }
        let file = VaultIndex.companion(daily ? "days.map" : "map", for: vault.root)
        let before = former.map { SavedArrangement($0.arrangement, of: $0.links) }
            ?? (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SavedArrangement.self, from: $0) }
        guard !Task.isCancelled, let arrangement = VaultArrangement.make(for: links, after: before) else { return nil }
        // Kept for the next launch; the notes can make it again.
        try? JSONEncoder().encode(SavedArrangement(arrangement, of: links)).write(to: file, options: .atomic)
        return VaultMap(links: links, arrangement: arrangement)
    }
}
