import Foundation

/// Search by meaning on the Mac: the iPhone's `SemanticIndex` (Apple's own
/// language model, nothing downloaded, nothing leaves the Mac) fed with the
/// vault's notes minus the folders the vault keeps out of it. The excluded
/// folders are Tauri's `semantic.excludeFolders` in the vault's `.kore.json`,
/// so both apps and every device leave out the same ones.
enum MacSemantic {
    static let fileKey = "semantic"

    /// The vault's excluded folders, trimmed of slashes, unique and sorted.
    static func excluded(root: URL) -> [String] {
        let file = (try? ConnectorSettingsStore.readVaultFile(root: root)) ?? [:]
        return normalized(((file[fileKey] as? [String: Any])?["excludeFolders"] as? [String]) ?? [])
    }

    /// Writes the list, keeping every other key of the file and of `semantic`.
    static func setExcluded(_ folders: [String], root: URL) throws {
        var file = try ConnectorSettingsStore.readVaultFile(root: root)
        var semantic = (file[fileKey] as? [String: Any]) ?? [:]
        semantic["excludeFolders"] = normalized(folders)
        file[fileKey] = semantic
        let url = root.appendingPathComponent(ConnectorSettingsStore.vaultFile)
        let text = JSONText.stringify(file) + "\n"
        if (try? String(contentsOf: url, encoding: .utf8)) != text {
            try text.write(to: url, atomically: true, encoding: .utf8)
            Vault.wrote(url)
        }
    }

    static func normalized(_ folders: [String]) -> [String] {
        Array(Set(folders.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }.filter { !$0.isEmpty })).sorted()
    }

    /// Tauri's isInExcludedFolder: the path sits under one of the folders.
    static func isExcluded(_ path: String, _ folders: [String]) -> Bool {
        folders.contains { path.hasPrefix($0 + "/") }
    }

    /// Embeds what is new or changed, and forgets excluded notes, in the background.
    @MainActor static func update(_ store: VaultStore) {
        guard SemanticPrefs.enabled else { return }
        let root = store.vault.root
        let all = store.notes
        Task.detached(priority: .utility) {
            let folders = excluded(root: root)
            await SemanticIndex.shared.update(all.filter { !isExcluded($0.path, folders) }, root: root)
        }
    }
}
