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

    static let standard = NoteNaming(byFileName: false, daily: .standard)

    /// What the Mac says through Kore Cloud, else the vault's own `.obsidian/app.json`.
    static func namesFilesByTitle(root: URL) -> Bool {
        CloudLayout.load(root: root).map { $0.noteFileNames == "title" } ?? ObsidianSettings(root: root).namesFilesByTitle
    }

    static func load(root: URL) -> NoteNaming {
        NoteNaming(byFileName: namesFilesByTitle(root: root), daily: DailyLayout.load(root: root))
    }

    /// Is the file name this note's name, rather than the heading it opens with?
    func fileNameNamesNote(heading: String, frontmatterTitle: String?, path: String) -> Bool {
        guard byFileName, frontmatterTitle == nil, daily.day(of: path) == nil, !Self.hasPlaceholderFileName(path) else { return false }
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
        guard daily.day(of: path) == nil, !Self.hasPlaceholderFileName(path) else { return nil }
        let body = NoteText.splitFrontmatter(text).1
        guard let line = body.split(separator: "\n").first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return name }
        let first = line.trimmingCharacters(in: .whitespaces)
        guard first == "#" || first.hasPrefix("# ") else { return name }
        let heading = first.dropFirst(1).trimmingCharacters(in: .whitespaces)
        return heading.isEmpty ? nil : titleLineDiffers(heading: heading, name: name) ? name : nil
    }

    // MARK: Keys

    static func fold(_ value: String) -> String { TextRules.fold(value) }

    /// A title as read (`displayNoteTitle`): a wiki link shows its alias or
    /// target, a Markdown link its text, an address itself.
    static func display(_ title: String) -> String {
        guard title.utf8.contains(where: { $0 == 91 || $0 == 60 }) else { return title }
        let units = Array(title.utf16)
        var shown = ""
        var cursor = 0
        func show(_ node: MarkdownNode, _ text: String) {
            if node.from > cursor { shown += TextRules.string(units[cursor..<node.from]) }
            shown += text
            cursor = node.to
        }
        func visit(_ node: MarkdownNode) {
            switch node.kind {
            case .wikilink, .wikiEmbed:
                var node = node
                if node.kind == .wikiEmbed { node.from += 1 }
                let parts = TextRules.string(units[(node.from + 2)..<(node.to - 2)])
                    .split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map { TextRules.trim(String($0)) }
                show(node, parts.last.flatMap { $0.isEmpty ? nil : $0 } ?? parts[0])
            case .url, .autolink:
                show(node, TextRules.string(units[node.from..<node.to].filter { $0 != 60 && $0 != 62 }))
            case .link, .image:
                let raw = NSString(units: units[node.from..<node.to])
                guard let match = MarkdownNode.inlineLink.first(raw) else { return node.children.forEach(visit) }
                show(node, raw.substring(with: match.range(at: 2)))
            default: node.children.forEach(visit)
            }
        }
        visit(MarkdownNode.parse(units))
        return shown + TextRules.string(units[cursor...])
    }

    static func stem(_ path: String) -> String { TextRules.stem(path) }

    /// A 26-character ULID stem: a note born untitled, before its rename (Plan 17).
    static func hasPlaceholderFileName(_ path: String) -> Bool {
        stem(path).range(of: #"^[0-7][0-9a-hjkmnp-tv-z]{25}$"#, options: .regularExpression) != nil
    }

    // MARK: Lists

    /// The folders to show beside each note whose name another note in the
    /// same list shares (`Meetings` in `Captoo` and in `DeepAgent`): the
    /// fewest last folders of its path that tell it from the others
    /// (`Input › Books` beside `Readwise › Books`, where the last folder alone
    /// says `Books` twice). Notes with a name of their own, and notes at the
    /// vault root, get none (core's `sameNameFolderHints`, which stops at
    /// the last folder).
    static func folderHints(_ notes: [(path: String, title: String)]) -> [String: String] {
        var hints: [String: String] = [:]
        for same in Dictionary(grouping: notes, by: { fold($0.title) }).values where same.count > 1 {
            let folders = same.map { (path: $0.path, crumbs: $0.path.split(separator: "/").dropLast().map(String.init)) }
            // Each folder's shortest tail that no other one ends with. Notes
            // in one folder share its hint: no path tells them apart.
            var tails: [[String]: ArraySlice<String>] = [:]
            var pending = Set(folders.map(\.crumbs)), depth = 1
            while !pending.isEmpty {
                for (tail, alike) in Dictionary(grouping: pending, by: { $0.suffix(depth) }) where alike.count == 1 {
                    tails[alike[0]] = tail
                    pending.remove(alike[0])
                }
                depth += 1
            }
            for folder in folders where !folder.crumbs.isEmpty {
                hints[folder.path] = tails[folder.crumbs]?.joined(separator: " › ")
            }
        }
        return hints
    }
}
