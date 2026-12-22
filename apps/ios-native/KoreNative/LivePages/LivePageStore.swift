import Foundation

/// A live page's file in its vault.
extension VaultStore {
    func livePage(at path: String) async -> LivePageDocument {
        let url = vault.url(for: path), memory = LivePageMemory(page: path, vault: vaultID)
        return await Task.detached(priority: .userInitiated) {
            let html = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return LivePageDocument(path: path, html: html, kind: LivePageFile(html: html), before: memory.version(before: html))
        }.value
    }

    /// The place in the app of the page read as `document`.
    func livePageSeat(for document: LivePageDocument, _ manifest: LivePageManifest, theme: LivePageFrame.Theme) -> LivePageSeat {
        let vault = vault, acts = LivePageActs(vault: vault) { [weak self] in self?.wrote($0) }
        return LivePageSeat(path: document.path, html: document.html, manifest: manifest, root: vault.root, index: vault.index,
                            memory: LivePageMemory(page: document.path, vault: vaultID), acts: acts, theme: theme)
    }

    /// Does the person let the page at `path` change notes? Nil when they
    /// have not said; false when it does not want to.
    func letsLivePage(_ path: String, _ manifest: LivePageManifest) -> Bool? { LivePageMemory(page: path, vault: vaultID).lets(manifest.changes, in: manifest.reads) }

    func letLivePage(_ path: String, _ manifest: LivePageManifest, act isAllowed: Bool) {
        LivePageMemory(page: path, vault: vaultID).answer(manifest.changes, in: manifest.reads, isAllowed)
        NotificationCenter.default.post(name: .koreLivePageAnswered, object: path)
    }

    /// Writes `html` over the page at `path`, and shows it.
    func writeLivePage(_ html: String, to path: String) throws {
        let url = vault.url(for: path)
        try html.write(to: url, atomically: true, encoding: .utf8)
        Vault.wrote(url)
        // Nothing else tells the open page: a watcher skips what Kore writes itself.
        Vault.filesChanged([path])
    }

    /// Moves the page to the vault's `.trash/`, with what this device kept of it.
    func trashLivePage(_ path: String) throws {
        _ = try vault.trash(path)
        LivePageMemory(page: path, vault: vaultID).forget()
        unpin(VaultPin(kind: .page, target: path).id)
        Vault.filesChanged([path])
    }
}

extension Notification.Name {
    /// The person said whether a page may change notes; the object is its path.
    static let koreLivePageAnswered = Notification.Name("koreLivePageAnswered")
}
