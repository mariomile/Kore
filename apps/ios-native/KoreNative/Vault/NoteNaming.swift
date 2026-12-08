import Foundation

/// How a vault names its notes, as Kore does (#872, `fileNameNamesNote` in
/// packages/core/src/markdown/extract.ts): in a vault that names files after
/// titles (it carries Obsidian's `.obsidian/app.json`), a note's name is its
/// frontmatter `title:` or else its file name, never a `#` heading that says
/// something else. Eight CVs that all open with `# Mario Miletta` keep eight
/// names. The H1 of a daily note, or of a note still on its placeholder file
/// name, still names it.
struct NoteNaming: Sendable {
    /// The vault names files after titles (`noteFileNames: 'title'`).
    let byFileName: Bool
    let daily: DailyLayout

    static func load(root: URL) -> NoteNaming {
        NoteNaming(byFileName: namesFilesByTitle(root: root), daily: DailyLayout.load(root: root))
    }

    /// Kore adopts Obsidian's file naming when `.obsidian/app.json` reads as
    /// JSON settings (`vaultLayoutFromObsidian`).
    static func namesFilesByTitle(root: URL) -> Bool {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(".obsidian/app.json")) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
    }

    /// Is the file name this note's name, rather than the heading it opens with?
    func fileNameNamesNote(heading: String, frontmatterTitle: String?, path: String) -> Bool {
        guard byFileName, daily.date(of: path) == nil, !Self.hasPlaceholderFileName(path) else { return false }
        if let title = frontmatterTitle, !title.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        // Compared as read: `# [[Resources/HEART Framework|HEART Framework]]`
        // in `HEART Framework.md` already says the file name.
        return Self.fold(Self.display(heading)) != Self.fold(Self.stem(path))
    }

    /// Does a leading H1 say something else than the note's `name`? Then the
    /// page draws the name above it (Kore's inline title).
    func titleLineDiffers(heading: String?, name: String) -> Bool {
        guard byFileName, let heading else { return false }
        return Self.fold(Self.display(heading)) != Self.fold(Self.display(name))
    }

    /// The name the page draws as its title above the text (Kore's inline
    /// title, `inline-title-plugin.ts`): when the note has no `#` title line
    /// (its name lives in its file or its `title:`), or, in a vault that
    /// names files after titles, one that says something else. Nil while a
    /// title line is still being typed, for a daily note and for a note
    /// still on its placeholder file name.
    func inlineTitle(text: String, name: String, path: String) -> String? {
        guard daily.date(of: path) == nil, !Self.hasPlaceholderFileName(path) else { return nil }
        let body = NoteText.splitFrontmatter(text).1
        guard let line = body.split(separator: "\n").first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return name }
        let first = line.trimmingCharacters(in: .whitespaces)
        guard first == "#" || first.hasPrefix("# ") else { return name }
        let heading = first.dropFirst(1).trimmingCharacters(in: .whitespaces)
        return heading.isEmpty ? nil : titleLineDiffers(heading: heading, name: name) ? name : nil
    }

    // MARK: Keys

    /// `foldKey`: NFC, trimmed, lowercased.
    static func fold(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// A title as read (`displayNoteTitle`): a wiki link shows its alias or
    /// target, a Markdown link its text.
    static func display(_ title: String) -> String {
        var s = title
        s = s.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        return s
    }

    static func stem(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    /// A 26-character ULID stem: a note born untitled, before its rename (Plan 17).
    static func hasPlaceholderFileName(_ path: String) -> Bool {
        stem(path).range(of: #"^[0-7][0-9a-hjkmnp-tv-z]{25}$"#, options: .regularExpression) != nil
    }

    // MARK: Lists

    /// The folder to show beside each note whose name another note in the
    /// same list shares (`Meetings` in `Captoo` and in `DeepAgent`): the last
    /// folder of its path. Notes with a name of their own, and notes at the
    /// vault root, get none (`sameNameFolderHints`).
    static func folderHints(_ notes: [(path: String, title: String)]) -> [String: String] {
        var counts: [String: Int] = [:]
        for note in notes { counts[fold(note.title), default: 0] += 1 }
        var hints: [String: String] = [:]
        for note in notes where (counts[fold(note.title)] ?? 0) > 1 {
            let folder = (note.path as NSString).deletingLastPathComponent
            guard !folder.isEmpty else { continue }
            hints[note.path] = (folder as NSString).lastPathComponent
        }
        return hints
    }
}
