import Foundation

/// A live page's file in its vault.
extension VaultStore {
    /// The file at `path` and what it says of itself; nothing, and sealed,
    /// when it is gone or not text.
    func livePage(at path: String) async -> (html: String, kind: LivePageFile) {
        let url = vault.url(for: path)
        return await Task.detached(priority: .userInitiated) {
            guard let html = try? String(contentsOf: url, encoding: .utf8) else { return ("", .sealed) }
            return (html, LivePageFile(html: html))
        }.value
    }

    /// The last version of the page at `path` that opened well and is not `html`.
    func livePage(at path: String, before html: String) -> String? {
        LivePageMemory(page: path, vault: vaultID).version(before: html)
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
