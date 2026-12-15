import Foundation

/// Creating, renaming and trashing note templates, as Kore's
/// `apps/desktop/src/lib/note-templates.ts` does for Settings > Writing >
/// Note templates: a template is a plain Markdown file in the templates
/// folder, named by the slug of its name (`-2`, `-3` when taken), and its
/// name is the frontmatter `title:` (insertion strips frontmatter, so the
/// name never lands in a note as a stray heading).
/// Foundation only: the Vault folder is shared with other targets.
extension NoteTemplates {
    enum TemplateError: LocalizedError {
        case emptyName
        var errorDescription: String? { "Enter a name." }
    }

    /// The first free `templates/<slug>.md` for `title`. `current` (the
    /// template's own path, on a rename) always counts as free, so a no-op
    /// rename never moves a file onto a `-2` name.
    static func availablePath(forTitle title: String, in vault: Vault, current: String? = nil) -> String {
        let folder = Layout.load(root: vault.root).folder
        let slug = Vault.slug(title)
        func taken(_ path: String) -> Bool {
            if let current, current.lowercased() == path.lowercased() { return false }
            return FileManager.default.fileExists(atPath: vault.url(for: path).path)
        }
        var path = "\(folder)/\(slug).md"
        var n = 2
        while taken(path) {
            path = "\(folder)/\(slug)-\(n).md"
            n += 1
        }
        return path
    }

    /// Creates the template `name`: `templates/<slug>.md` holding only the
    /// frontmatter title. The first template also creates the folder (the
    /// vault is never seeded with one). Returns the new path.
    @discardableResult
    static func create(named name: String, in vault: Vault) throws -> String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw TemplateError.emptyName }
        let path = availablePath(forTitle: title, in: vault)
        try FileManager.default.createDirectory(at: vault.url(for: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try NoteText.settingProperty("", key: "title", value: .string(title)).write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        Vault.wrote(vault.url(for: path))
        return path
    }

    /// Renames the template: the file moves onto the new name's slug and the
    /// title it authors is rewritten (the leading H1 when that is what names
    /// it, else the frontmatter `title:`). A template that authors no title
    /// needs no rewrite: its file name is its name. Returns the path.
    @discardableResult
    static func rename(_ path: String, to name: String, in vault: Vault) throws -> String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw TemplateError.emptyName }
        let target = availablePath(forTitle: title, in: vault, current: path)
        if target != path {
            if target.lowercased() == path.lowercased() {
                // Case-only: APFS sees one file, so go through a temporary name.
                let temp = vault.url(for: target).deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).md")
                try FileManager.default.moveItem(at: vault.url(for: path), to: temp)
                try FileManager.default.moveItem(at: temp, to: vault.url(for: target))
            } else {
                try FileManager.default.createDirectory(at: vault.url(for: target).deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: vault.url(for: path), to: vault.url(for: target))
            }
            Vault.wrote(vault.url(for: path))
            Vault.wrote(vault.url(for: target))
        }
        let source = try vault.read(target)
        if let retitled = retitled(source, to: title, fileName: ((target as NSString).lastPathComponent as NSString).deletingPathExtension) {
            try retitled.write(to: vault.url(for: target), atomically: true, encoding: .utf8)
            Vault.wrote(vault.url(for: target))
        }
        return target
    }

    /// The vault's trash (recoverable from there, as Kore's delete is).
    @discardableResult
    static func trash(_ path: String, in vault: Vault) throws -> String {
        defer { Vault.wrote(vault.url(for: path)) }
        return try vault.trash(path)
    }

    /// `source` with the title it authors set to `title`, or nil when there
    /// is nothing to change.
    static func retitled(_ source: String, to title: String, fileName: String) -> String? {
        let summary = NoteText.summarize(source, fileName: fileName)
        if let heading = summary.heading, heading == summary.title {
            guard heading != title else { return nil }
            return replacingFirstHeading(in: source, with: title)
        }
        let hasFrontmatterTitle = NoteText.frontmatterValues(source).contains { $0.key == "title" }
        guard hasFrontmatterTitle || summary.heading != nil else { return nil }
        let next = NoteText.settingProperty(source, key: "title", value: .string(title))
        return next == source ? nil : next
    }

    private static func replacingFirstHeading(in source: String, with title: String) -> String? {
        var lines = source.components(separatedBy: "\n")
        let (frontmatter, _) = NoteText.splitFrontmatter(source)
        var index = frontmatter.map { $0.components(separatedBy: "\n").count + 2 } ?? 0
        var inFence = false
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle() }
            else if !inFence, line.hasPrefix("# "), !line.dropFirst(2).trimmingCharacters(in: .whitespaces).isEmpty {
                lines[index] = "# \(title)"
                return lines.joined(separator: "\n")
            }
            index += 1
        }
        return nil
    }
}
