import Foundation

/// A note whose `# ` title line was edited takes the title for its file name
/// when it is left, and the links to it follow (Tauri's settled-title rename:
/// title-rename.ts, use-inline-title-rename.ts). A fresh note still named
/// "Untitled" is the same case, its first title.
enum TitleRename {
    /// The words of the note's `# ` title line, as the page names it; nil without one.
    static func title(of text: String) -> String? {
        // Line by line from the top, never the whole note split at once: a
        // page leaving or opening a 300 KB note paid for every line of it.
        var rest = NoteText.splitFrontmatter(text).1
        var found: Substring?
        while !rest.isEmpty {
            let end = rest.firstIndex(of: "\n") ?? rest.endIndex
            let candidate = rest[rest.startIndex..<end]
            rest = end == rest.endIndex ? rest[end...] : rest[rest.index(after: end)...]
            if !candidate.trimmingCharacters(in: .whitespaces).isEmpty { found = candidate; break }
        }
        guard let line = found else { return nil }
        let first = line.trimmingCharacters(in: .whitespaces)
        guard first == "#" || first.hasPrefix("# ") else { return nil }
        let words = NoteNaming.display(String(first.dropFirst())).trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : words
    }

    /// The new name for the file at `path` once its title line reads `title`;
    /// nil when it keeps the one it has, as the files agents look up do.
    static func stem(for title: String, at path: String, in vault: Vault) -> String? {
        let folder = (path as NSString).deletingLastPathComponent
        let stem = stem(for: title, currentStem: NoteNaming.stem(path), byFileName: vault.naming.byFileName, taken: { name in
            FileManager.default.fileExists(atPath: vault.url(for: (folder.isEmpty ? "" : folder + "/") + name + ".md").path)
        })
        return stem == nil || AgentRules.keepsName(path, in: vault) ? nil : stem
    }

    /// The file name for `title`, by the vault's rule: a slug, or the title
    /// itself in a vault that names files after titles. Nil when the file
    /// already has it. A name another file has gets `-2` (` 2`), as new notes do.
    static func stem(for title: String, currentStem: String, byFileName: Bool, taken: (String) -> Bool) -> String? {
        let wanted = byFileName ? Vault.titleStem(title) : Vault.slug(title)
        guard NoteNaming.fold(wanted) != NoteNaming.fold(currentStem) else { return nil }
        var stem = wanted, n = 2
        while taken(stem) {
            stem = byFileName ? "\(wanted) \(n)" : "\(wanted)-\(n)"
            n += 1
        }
        return stem
    }
}
