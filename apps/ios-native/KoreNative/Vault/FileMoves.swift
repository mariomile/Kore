import Foundation

/// Moving, renaming and trashing a file that is no note (a photo, a PDF, a
/// canvas), from either app: the links to it follow, and what shows it hears.
extension VaultStore {
    /// Moves the file into `folder` ("" is the vault's root). Returns where it is now.
    func moveFile(_ path: String, toFolder folder: String) async throws -> String {
        try await relocating(path) { try $0.move(path, toFolder: folder) }
    }

    /// Gives a canvas another name, in its folder. Returns where it is now.
    func renameCanvas(_ path: String, to name: String) async throws -> String {
        let next = CanvasLibrary.path(of: name, beside: path)
        return try await relocating(path) { (next, try $0.relocate(path, to: next, taken: CanvasDocument.displayName(next))) }
    }

    private func relocating(_ path: String, _ change: @escaping @Sendable (Vault) throws -> (path: String, relinked: [String])) async throws -> String {
        let vault = vault
        let moved = try await Task.detached(priority: .userInitiated) { try change(vault) }.value
        if moved.path != path { Vault.filesChanged([path, moved.path]) }
        await relinked(moved.relinked)
        return moved.path
    }

    /// Moves the file to the vault's `.trash/`. Returns where it went, for Undo.
    func trashFile(_ path: String) async throws -> String {
        let vault = vault
        let trashed = try await Task.detached(priority: .userInitiated) { try vault.trash(path) }.value
        Vault.filesChanged([path])
        return trashed
    }

    /// Puts a trashed file back. False when it can't go there: another has its place now.
    func restoreFile(_ trashed: String, to path: String) async -> Bool {
        let vault = vault
        guard (try? await Task.detached(priority: .userInitiated) { try vault.restore(trashed, to: path) }.value) != nil else { return false }
        Vault.filesChanged([path])
        return true
    }

    /// How many notes show the file, as a picture, a cover or a card.
    func notesShowing(file path: String) async -> Int {
        let vault = vault
        return await Task.detached(priority: .userInitiated) { vault.notesShowing(file: path).count }.value
    }
}

extension Vault {
    /// The notes that name the file by its path, or by its bare name alone.
    func notesShowing(file path: String) -> [String] {
        let name = isFoundByName(path) ? (path as NSString).lastPathComponent : path
        return index?.rows("SELECT DISTINCT note_path FROM attachments WHERE path = ?1 OR lower(path) = lower(?2)", [.path(path), .path(name)]) { $0.text(0) } ?? []
    }

    /// Whether `![[name.png]]` with no folder finds this file, not another of
    /// that name. While the names are still being read, it is taken to.
    func isFoundByName(_ path: String) -> Bool {
        guard let found = attachmentURL((path as NSString).lastPathComponent) else { return true }
        return found.standardizedFileURL.path == url(for: path).standardizedFileURL.path
    }
}
