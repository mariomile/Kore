#if canImport(Darwin)
import Foundation

extension VaultStore {
    /// Add to vault: puts a copy of `file` in `folder`, which is the one
    /// ready next time, and returns the copy's path. `holding` is what the
    /// page shows now, for words not saved yet and a file that is gone.
    @MainActor func add(_ file: OutsideFile, to folder: String, holding: Data?) async throws -> String {
        let vault = vault
        let path = try await Task.detached(priority: .userInitiated) { try file.copy(into: vault, folder: folder, holding: holding) }.value
        RecentFolders().remember(folder)
        if path.hasSuffix(".md") { noteChangedOnDisk(path) } else { Vault.filesChanged([path]) }
        return path
    }
}
#endif
