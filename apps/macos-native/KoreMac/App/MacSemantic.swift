import Foundation

/// Search by meaning on the Mac: the iPhone's `SemanticIndex` (Apple's own
/// language model, nothing downloaded, nothing leaves the Mac) fed with the
/// vault's notes minus the folders it keeps out (`SemanticExclusions`,
/// shared with the iPhone and Tauri's `semantic.excludeFolders`).
enum MacSemantic {
    /// Embeds what is new or changed, and forgets excluded notes, in the background;
    /// the task ends when they are ready.
    @discardableResult
    @MainActor static func update(_ store: VaultStore) -> Task<Void, Never> {
        let root = store.vault.root
        let all = store.notes
        return Task.detached(priority: .utility) {
            guard SemanticPrefs.enabled else { return }
            await SemanticIndex.shared.update(SemanticExclusions.indexed(all, root: root), root: root)
        }
    }
}
