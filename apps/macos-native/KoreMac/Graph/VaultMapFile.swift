import Foundation

extension VaultMap {
    /// The map of `vault` as it is now. It goes on from `former`, the one on
    /// screen, or from the places kept in the last launch, so only what
    /// changed moves; the first time, from `other`: the same vault with its
    /// days, or without them. Nil when the vault can't be read or the task is
    /// cancelled. Off the main thread.
    static func read(_ vault: Vault, daily: Bool, after former: VaultMap? = nil, or other: VaultMap? = nil) -> VaultMap? {
        guard let links = vault.links(daily: daily) else { return nil }
        if let former, former.links == links { return former }
        let before = former.map(SavedArrangement.init) ?? saved(for: vault, daily: daily) ?? other.map(SavedArrangement.init) ?? saved(for: vault, daily: !daily)
        guard !Task.isCancelled, let arrangement = VaultArrangement.make(for: links, after: before) else { return nil }
        // Kept for the next launch; the notes can make it again.
        do {
            try JSONEncoder().encode(SavedArrangement(arrangement, of: links)).write(to: file(for: vault, daily: daily), options: .atomic)
        } catch {
            print("[kore-mac] map not kept: \(error.localizedDescription)")
        }
        return VaultMap(links: links, arrangement: arrangement)
    }

    private static func file(for vault: Vault, daily: Bool) -> URL { VaultIndex.companion(daily ? "days.map" : "map", for: vault.root) }

    private static func saved(for vault: Vault, daily: Bool) -> SavedArrangement? {
        (try? Data(contentsOf: file(for: vault, daily: daily))).flatMap { try? JSONDecoder().decode(SavedArrangement.self, from: $0) }
    }
}
