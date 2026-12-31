import Foundation

/// Rename, move and delete: the note menu's file actions. The links to a note
/// go with it (`LinkFollow`).
extension Vault {
    enum FileError: LocalizedError {
        case taken(String), fileTaken(String), badName, unsaved, unread
        var errorDescription: String? {
            switch self {
            case .taken(let name): "A note called \(name) is already there. Rename one of them first."
            case .fileTaken(let path): "\(Vault.folderName(of: path)) already has “\((path as NSString).lastPathComponent)”."
            case .badName: "That name can't be used for a note."
            case .unsaved: "Its last edits could not be saved yet, so it stays where it is."
            case .unread: "Your notes are still being read, so its links can't follow yet. Try again in a moment."
            }
        }
    }

    /// Renames the file to `title` (same folder). Returns the new path and the
    /// notes and canvases whose links changed. `oldTitle` is the title the
    /// note had, when that is what changed.
    func rename(_ path: String, to title: String, oldTitle: String? = nil) throws -> (path: String, relinked: [String]) {
        // Characters that break a file name or a [[wiki link]] become "-".
        let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines)
            .map { "/:|#[]^\\".contains($0) ? "-" : $0 })
        guard !name.isEmpty, !name.hasPrefix(".") else { throw FileError.badName }
        let folder = (path as NSString).deletingLastPathComponent
        let next = (folder.isEmpty ? "" : folder + "/") + name + ".md"
        let old = TextRules.stem(path)
        var isRetitled = false
        var relinked: [String] = []
        do {
            if next != path {
                relinked = try relocate(path, to: next, taken: name) {
                    // The note's own `# Title` follows when it matched the old name.
                    try? rewrite(next) { text in
                        let titled = TitleLine.renamed(text, from: old, to: name)
                        isRetitled = titled != text
                        return titled
                    }
                }
            }
        } catch {
            if isRetitled { try? rewrite(path) { TitleLine.renamed($0, from: name, to: old) } }
            throw error
        }
        // The file has its new name by now, whether or not these can follow.
        if let oldTitle { relinked += ((try? followTitle(of: next, from: oldTitle)) ?? []).filter { !relinked.contains($0) } }
        return (next, relinked)
    }

    /// The links that named the note at `path` by its title follow a title
    /// that changed from `old`. Returns the notes whose links changed.
    func followTitle(of path: String, from old: String) throws -> [String] {
        try LinkFollow.turn.withLock { try LinkFollow(in: self, note: path, titledBefore: old).finish() }
    }

    /// Moves the note, or a file, into `folder` ("" is the vault's root),
    /// keeping its name. Returns its new path and the notes and canvases
    /// whose links changed, its own included.
    func move(_ path: String, toFolder folder: String) throws -> (path: String, relinked: [String]) {
        let clean = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.contains("..") else { throw FileError.badName }
        let file = (path as NSString).lastPathComponent
        let next = (clean.isEmpty ? "" : clean + "/") + file
        guard next != path else { return (path, []) }
        return (next, try relocate(path, to: next, taken: (file as NSString).deletingPathExtension))
    }

    /// Takes a note, a file or a folder from `path` to `next`, and every link
    /// with it. `settled` runs once it is there, before the links are read
    /// again. Nothing moves when the links to it cannot be told.
    func relocate(_ path: String, to next: String, taken name: String, settled: () -> Void = {}) throws -> [String] {
        LinkFollow.turn.lock()
        defer { LinkFollow.turn.unlock() }
        let follow = try LinkFollow(in: self, from: path, to: next)
        try moveItem(path, to: next, taken: name)
        settled()
        // Said before any link is rewritten: sync has to see the whole move,
        // or the old paths read as notes deleted.
        Vault.wrote(url(for: path))
        Vault.wrote(url(for: next))
        do { return try follow.finish() } catch {
            // No link was written yet, so it goes back to where they lead.
            try moveItem(next, to: path, taken: name)
            Vault.wrote(url(for: next))
            Vault.wrote(url(for: path))
            throw error
        }
    }

    private func moveItem(_ path: String, to next: String, taken name: String) throws {
        let files = FileManager.default, old = url(for: path), new = url(for: next)
        try writing(path, next) {
            if next.lowercased() == path.lowercased() {
                // Case-only: APFS sees the same file, so go through a temporary name.
                let temp = new.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)" + (VaultPath.isNote(next) ? ".md" : ""))
                try files.moveItem(at: old, to: temp)
                try files.moveItem(at: temp, to: new)
            } else {
                guard !files.fileExists(atPath: new.path) else { throw VaultPath.classify(next) == .attachment ? FileError.fileTaken(next) : .taken(name) }
                try files.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.moveItem(at: old, to: new)
            }
        }
    }

    /// Moves the note (or another file) to the vault's `.trash/` (Obsidian's "move to vault
    /// trash"), so a delete can always be undone from Files or the Mac.
    /// Returns where it went, for Undo.
    func trash(_ path: String) throws -> String {
        let trash = url(for: ".trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let file = (path as NSString).lastPathComponent as NSString
        let stem = file.deletingPathExtension, ext = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        var name = stem + ext, n = 2
        while FileManager.default.fileExists(atPath: trash.appendingPathComponent(name).path) {
            name = "\(stem) \(n)\(ext)"
            n += 1
        }
        try writing(path) { try FileManager.default.moveItem(at: url(for: path), to: trash.appendingPathComponent(name)) }
        Vault.wrote(url(for: path))
        return ".trash/" + name
    }

    /// `trash`, for a file as it was read: one another app wrote since goes
    /// back in its place, to be decided on again (`deciding`).
    @discardableResult
    func trash(_ path: String, ifStill isStill: (URL) throws -> Bool) throws -> String {
        let trashed = try trash(path)
        if (try? isStill(url(for: trashed))) == true { return trashed }
        try restore(trashed, to: path)
        throw WrittenMeanwhile()
    }

    /// Puts a note's file, trashed or renamed, back where it was; never over
    /// another.
    func restore(_ trashed: String, to path: String) throws {
        try FileManager.default.createDirectory(at: url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try writing(path) { try FileManager.default.moveItem(at: url(for: trashed), to: url(for: path)) }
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
}
