import Foundation

/// The fields the person hid from every note's properties panel, Notion's
/// "Hide in page" (core `tags/note-fields.ts`). A choice about the vault, so
/// every device and the Tauri app agree: `.kore.json` at the vault root,
///
///     "properties": { "hiddenInNote": ["created_by", "updated"] }
///
/// Hidden fields fold behind the panel's "more" toggle with the empty ones:
/// they never vanish, so a hidden field can always be shown again. Every
/// other key of the file is kept on write.
enum HiddenNoteFields {
    static func load(root: URL) -> Set<String> {
        keys(in: (try? ConnectorSettingsStore.readVaultFile(root: root)) ?? [:])
    }

    private static func keys(in file: [String: Any]) -> Set<String> {
        let list = ((file["properties"] as? [String: Any])?["hiddenInNote"] as? [Any]) ?? []
        return Set(list.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// Hides `key` (or shows it again) on the list the file holds now, read
    /// right before writing, so a key another device hid meanwhile stays.
    /// Stored trimmed, unique and sorted, as core writes it.
    @discardableResult
    static func set(_ key: String, hidden: Bool, root: URL) throws -> Set<String> {
        var file = try ConnectorSettingsStore.readVaultFile(root: root)
        var next = keys(in: file)
        if hidden { next.insert(key) } else { next.remove(key) }
        var properties = (file["properties"] as? [String: Any]) ?? [:]
        properties["hiddenInNote"] = next.sorted()
        file["properties"] = properties
        let text = JSONText.stringify(file) + "\n"
        let url = root.appendingPathComponent(ConnectorSettingsStore.vaultFile)
        if (try? String(contentsOf: url, encoding: .utf8)) != text {
            try text.write(to: url, atomically: true, encoding: .utf8)
            Vault.wrote(url)
        }
        return next
    }
}
