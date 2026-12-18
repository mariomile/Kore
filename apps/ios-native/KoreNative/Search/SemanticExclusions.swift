import Foundation

/// The folders a vault keeps out of search by meaning: Tauri's
/// `semantic.excludeFolders` in the vault's `.kore.json`, so every app and
/// every device leaves out the same ones. Shared with the Mac.
enum SemanticExclusions {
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

    /// The notes search by meaning reads: all but those in excluded folders.
    static func indexed(_ notes: [NoteSummary], root: URL) -> [NoteSummary] {
        let folders = excluded(root: root)
        return folders.isEmpty ? notes : notes.filter { !isExcluded($0.path, folders) }
    }
}
