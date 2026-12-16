import Foundation

/// A folder's own actions: rename, move and trash. Like Kore's folder
/// operations, a move rewrites the explicit `[[OldFolder/Note]]` links that
/// pointed into the folder; bare `[[Note]]` links keep working untouched.
extension Vault {
    /// Renames or moves `folder` to `destination` (both vault paths) and
    /// returns the notes whose links were rewritten.
    func moveFolder(_ folder: String, to destination: String) throws -> [String] {
        let clean = destination.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let name = (clean as NSString).lastPathComponent
        guard !folder.isEmpty, !clean.isEmpty, !name.hasPrefix("."), !clean.contains(".."), clean != folder,
              !clean.lowercased().hasPrefix(folder.lowercased() + "/") else { throw FileError.badName }
        if clean.lowercased() == folder.lowercased() {
            // Case-only: APFS sees the same folder, so go through a temporary name.
            let temp = url(for: clean).deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
            try FileManager.default.moveItem(at: url(for: folder), to: temp)
            try FileManager.default.moveItem(at: temp, to: url(for: clean))
        } else {
            guard !FileManager.default.fileExists(atPath: url(for: clean).path) else { throw FileError.taken(name) }
            try FileManager.default.createDirectory(at: url(for: clean).deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url(for: folder), to: url(for: clean))
        }
        // Said before any link is rewritten: sync has to see the whole move,
        // or the old paths read as notes deleted.
        Vault.wrote(url(for: folder))
        Vault.wrote(url(for: clean))
        return rewriteFolderLinks(from: folder, to: clean)
    }

    /// Moves the folder to the vault's `.trash/`. Returns where it went.
    func trashFolder(_ folder: String) throws -> String {
        let trash = url(for: ".trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let stem = (folder as NSString).lastPathComponent
        var name = stem, n = 2
        while FileManager.default.fileExists(atPath: trash.appendingPathComponent(name).path) {
            name = "\(stem) \(n)"
            n += 1
        }
        try FileManager.default.moveItem(at: url(for: folder), to: trash.appendingPathComponent(name))
        Vault.wrote(url(for: folder))
        return ".trash/" + name
    }

    /// `[[from/…` becomes `[[to/…` in every note.
    private func rewriteFolderLinks(from: String, to: String) -> [String] {
        guard let pattern = try? NSRegularExpression(pattern: #"\[\["# + NSRegularExpression.escapedPattern(for: from + "/"), options: .caseInsensitive) else { return [] }
        let replacement = NSRegularExpression.escapedTemplate(for: "[[" + to + "/")
        var changed: [String] = []
        for path in markdownPaths().map(\.path) {
            guard let text = try? read(path), text.range(of: from + "/", options: .caseInsensitive) != nil else { continue }
            let next = pattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: replacement)
            guard next != text else { continue }
            if (try? save(next, to: path, base: text)) != nil { changed.append(path) }
        }
        return changed
    }
}
