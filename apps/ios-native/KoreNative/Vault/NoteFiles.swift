import Foundation

/// Rename, move and delete: the note menu's file actions. Links are by file
/// name in Kore and Obsidian, so a rename rewrites `[[Old]]` to `[[New]]`
/// across the vault; a move keeps the name and needs no rewrite.
extension Vault {
    enum FileError: LocalizedError {
        case taken(String), badName, unsaved
        var errorDescription: String? {
            switch self {
            case .taken(let name): "A note called \(name) is already there. Rename one of them first."
            case .badName: "That name can't be used for a note."
            case .unsaved: "Its last edits could not be saved yet, so it stays where it is."
            }
        }
    }

    /// Renames the file to `title` (same folder) and rewrites links to it.
    /// Returns the new path and the notes whose links changed.
    func rename(_ path: String, to title: String) throws -> (path: String, relinked: [String]) {
        // Characters that break a file name or a [[wiki link]] become "-".
        let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines)
            .map { "/:|#[]^\\".contains($0) ? "-" : $0 })
        guard !name.isEmpty, !name.hasPrefix(".") else { throw FileError.badName }
        let folder = (path as NSString).deletingLastPathComponent
        let next = (folder.isEmpty ? "" : folder + "/") + name + ".md"
        guard next != path else { return (path, []) }
        // A case-only rename is the same file on APFS: allowed.
        if next.lowercased() != path.lowercased(), FileManager.default.fileExists(atPath: url(for: next).path) { throw FileError.taken(name) }
        let old = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        if next.lowercased() == path.lowercased() {
            // Case-only: APFS sees the same file, so go through a temporary name.
            let temp = url(for: next).deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).md")
            try FileManager.default.moveItem(at: url(for: path), to: temp)
            try FileManager.default.moveItem(at: temp, to: url(for: next))
        } else {
            try FileManager.default.moveItem(at: url(for: path), to: url(for: next))
        }
        // The note's own `# Title` follows when it matched the old name.
        if let text = try? read(next), text.hasPrefix("# \(old)\n") || text == "# \(old)" {
            try? ("# \(name)" + text.dropFirst(2 + old.count)).write(to: url(for: next), atomically: true, encoding: .utf8)
        }
        Vault.wrote(url(for: path))
        Vault.wrote(url(for: next))
        return (next, rewriteLinks(to: old, inFolder: folder, as: name, bare: true))
    }

    /// Moves the note into `folder` ("" is the vault's root), keeping its name.
    /// Bare `[[Name]]` links keep working; `[[OldFolder/Name]]` ones follow.
    func move(_ path: String, toFolder folder: String) throws -> String {
        let clean = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.contains("..") else { throw FileError.badName }
        let file = (path as NSString).lastPathComponent
        let next = (clean.isEmpty ? "" : clean + "/") + file
        guard next != path else { return path }
        guard !FileManager.default.fileExists(atPath: url(for: next).path) else { throw FileError.taken((file as NSString).deletingPathExtension) }
        try FileManager.default.createDirectory(at: url(for: next).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url(for: path), to: url(for: next))
        Vault.wrote(url(for: path))
        Vault.wrote(url(for: next))
        let stem = (file as NSString).deletingPathExtension
        let from = (path as NSString).deletingLastPathComponent
        if !from.isEmpty { _ = rewriteLinks(to: stem, inFolder: from, as: (clean.isEmpty ? "" : clean + "/") + stem, bare: false) }
        return next
    }

    /// Moves the note (or another file) to the vault's `.trash/` (Obsidian's "move to vault
    /// trash"), so a delete can always be undone from Files or the Mac.
    /// Returns where it went, for Undo.
    func trash(_ path: String) throws -> String {
        let trash = url(for: ".trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let file = (path as NSString).lastPathComponent as NSString
        let stem = file.deletingPathExtension, ending = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        var name = stem + ending, n = 2
        while FileManager.default.fileExists(atPath: trash.appendingPathComponent(name).path) {
            name = "\(stem) \(n)\(ending)"
            n += 1
        }
        try FileManager.default.moveItem(at: url(for: path), to: trash.appendingPathComponent(name))
        Vault.wrote(url(for: path))
        return ".trash/" + name
    }

    /// Puts a trashed note back where it was.
    func restore(_ trashed: String, to path: String) throws {
        try FileManager.default.createDirectory(at: url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url(for: trashed), to: url(for: path))
        Vault.wrote(url(for: path))
    }

    /// Every folder in the vault that holds notes, hidden ones left out.
    func folders() -> [String] {
        let rootPath = root.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [String] = []
        for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            if relative == "attachments" || relative.hasPrefix("attachments/") { continue }
            found.append(relative)
        }
        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Rewrites `[[old]]`, `[[old|…]]` and `[[old#…]]` to the new name in
    /// every note, and `[[folder/old]]` only for this note's own folder. When
    /// another note also has the old name, bare links may mean that one, so
    /// only the folder-qualified links are rewritten. Returns the paths it
    /// changed.
    /// `bare`: also rewrite unqualified `[[old]]` (a rename; a move keeps
    /// them valid). `replacement` replaces the folder prefix and name of a
    /// qualified link, and the name of a bare one.
    private func rewriteLinks(to old: String, inFolder folder: String, as replacement: String, bare: Bool) -> [String] {
        let escaped = NSRegularExpression.escapedPattern(for: old)
        guard let pattern = try? NSRegularExpression(pattern: #"\[\[((?:[^\]|#]*/)?)"# + escaped + #"(?=[\]|#])"#, options: .caseInsensitive) else { return [] }
        let paths = markdownPaths().map(\.path)
        let ambiguous = paths.contains { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.caseInsensitiveCompare(old) == .orderedSame }
        let ownPrefix = folder.isEmpty ? "" : folder + "/"
        var changed: [String] = []
        for path in paths {
            guard let text = try? read(path), text.range(of: old, options: .caseInsensitive) != nil else { continue }
            let ns = text as NSString
            var next = text
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
                let prefix = ns.substring(with: match.range(at: 1))
                let mine = prefix.isEmpty ? bare && !ambiguous : prefix.caseInsensitiveCompare(ownPrefix) == .orderedSame
                guard mine, let range = Range(match.range, in: next) else { continue }
                // A rename keeps the link's folder; a move swaps it.
                let target = prefix.isEmpty || bare ? prefix + replacement : replacement
                next.replaceSubrange(range, with: "[[" + target)
            }
            guard next != text else { continue }
            if (try? save(next, to: path, base: text)) != nil { changed.append(path) }
        }
        return changed
    }
}
