import Foundation

/// Rename, move and delete: the note menu's file actions. Links are by file
/// name in Kore and Obsidian, so a rename rewrites `[[Old]]` to `[[New]]`
/// across the vault; a move keeps the name and needs no rewrite.
extension Vault {
    enum FileError: LocalizedError {
        case taken(String), badName
        var errorDescription: String? {
            switch self {
            case .taken(let name): "A note called \(name) is already there."
            case .badName: "That name can't be used for a note."
            }
        }
    }

    /// Renames the file to `title` (same folder) and rewrites links to it.
    /// Returns the new path and the notes whose links changed.
    func rename(_ path: String, to title: String) throws -> (path: String, relinked: [String]) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty, !name.hasPrefix(".") else { throw FileError.badName }
        let folder = (path as NSString).deletingLastPathComponent
        let next = (folder.isEmpty ? "" : folder + "/") + name + ".md"
        guard next != path else { return (path, []) }
        // A case-only rename is the same file on APFS: allowed.
        if next.lowercased() != path.lowercased(), FileManager.default.fileExists(atPath: url(for: next).path) { throw FileError.taken(name) }
        let old = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        try FileManager.default.moveItem(at: url(for: path), to: url(for: next))
        // The note's own `# Title` follows when it matched the old name.
        if let text = try? read(next), text.hasPrefix("# \(old)\n") || text == "# \(old)" {
            try? ("# \(name)" + text.dropFirst(2 + old.count)).write(to: url(for: next), atomically: true, encoding: .utf8)
        }
        return (next, relink(from: old, to: name))
    }

    /// Moves the note into `folder` ("" is the vault's root), keeping its name.
    func move(_ path: String, toFolder folder: String) throws -> String {
        let clean = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.contains("..") else { throw FileError.badName }
        let file = (path as NSString).lastPathComponent
        let next = (clean.isEmpty ? "" : clean + "/") + file
        guard next != path else { return path }
        guard !FileManager.default.fileExists(atPath: url(for: next).path) else { throw FileError.taken((file as NSString).deletingPathExtension) }
        try FileManager.default.createDirectory(at: url(for: next).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url(for: path), to: url(for: next))
        return next
    }

    /// Moves the note to the vault's `.trash/` (Obsidian's "move to vault
    /// trash"), so a delete can always be undone from Files or the Mac.
    /// Returns where it went, for Undo.
    func trash(_ path: String) throws -> String {
        let trash = url(for: ".trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var name = stem + ".md", n = 2
        while FileManager.default.fileExists(atPath: trash.appendingPathComponent(name).path) {
            name = "\(stem) \(n).md"
            n += 1
        }
        try FileManager.default.moveItem(at: url(for: path), to: trash.appendingPathComponent(name))
        return ".trash/" + name
    }

    /// Puts a trashed note back where it was.
    func restore(_ trashed: String, to path: String) throws {
        try FileManager.default.createDirectory(at: url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url(for: trashed), to: url(for: path))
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
    /// every note. Returns the paths it changed.
    private func relink(from old: String, to new: String) -> [String] {
        let escaped = NSRegularExpression.escapedPattern(for: old)
        guard let pattern = try? NSRegularExpression(pattern: #"\[\[((?:[^\]|#]*/)?)"# + escaped + #"(?=[\]|#])"#, options: .caseInsensitive) else { return [] }
        var changed: [String] = []
        for (path, _) in markdownPaths() {
            guard let text = try? read(path), text.range(of: old, options: .caseInsensitive) != nil else { continue }
            let ns = text as NSString
            let next = pattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "[[$1" + NSRegularExpression.escapedTemplate(for: new))
            guard next != text else { continue }
            if (try? save(next, to: path, base: text)) != nil { changed.append(path) }
        }
        return changed
    }
}
