import Foundation

/// What the share sheet saved, waiting in the App Group to be written into
/// the vault. The sheet drops a share here, which never waits on the vault or
/// loses the share to one it cannot reach, then writes it in; the app writes
/// whatever is left when it opens. One folder per share: `item.json` and the
/// files that came with it.
struct ShareInbox: Sendable {
    struct Item: Codable, Equatable, Sendable {
        enum Content: Codable, Equatable, Sendable {
            case link(url: URL, title: String, selection: String, description: String, look: ShareLook)
            case text(String)
            /// The names the files were shared with; they are stored as `0`, `1`…
            case files([String])
        }

        enum Place: Codable, Equatable, Sendable {
            case today
            case note(String)
            case new(title: String, folder: String)
            /// A note of the X type in `Input/X`, in the bookmark folder
            /// named (empty for none). The app writes it, once it has read
            /// the post: its title is who wrote it and their first words.
            case x(collection: String)
        }

        var id = UUID().uuidString
        var content: Content
        var place = Place.today
        var thought = ""
        /// When it was shared: decides which daily note is "today".
        var shared = Date()

        /// A post for the X type, which waits for the app (`XPostShare`).
        var isXPost: Bool {
            if case .x = place { return true }
            return false
        }

        /// The link the app reads once the share is in the vault: not one kept
        /// as a card or a plain link in another note.
        var linkToRead: URL? {
            guard case .link(let url, let title, let selection, let description, let look) = content else { return nil }
            let note = SourceNote(url: url, title: title, look: look, selection: selection, thought: thought, captured: shared, about: description)
            let reads = switch place {
            case .x: true
            case .new: note.hasContent
            case .today, .note: note.blockWaits
            }
            return reads ? url : nil
        }
    }

    let folder: URL

    /// Nil without the App Group (an unsigned build).
    static var shared: ShareInbox? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup)
            .map { ShareInbox(folder: $0.appendingPathComponent("Library/Application Support/ShareInbox", isDirectory: true)) }
    }

    private static let record = "item.json"
    private static let taken = "taken"
    /// A share taken this long ago was dropped by a process that died.
    private static let patience: TimeInterval = 120

    /// Whole or not at all: the folder gets its name once everything is in it.
    func add(_ item: Item, files: [URL] = []) throws {
        let fm = FileManager.default
        let draft = folder.appendingPathComponent(item.id + ".part", isDirectory: true)
        try fm.createDirectory(at: draft, withIntermediateDirectories: true)
        do {
            for (index, file) in files.enumerated() { try fm.copyItem(at: file, to: draft.appendingPathComponent("\(index)")) }
            try JSONEncoder().encode(item).write(to: draft.appendingPathComponent(Self.record))
            try fm.moveItem(at: draft, to: folder.appendingPathComponent(item.id, isDirectory: true))
        } catch {
            try? fm.removeItem(at: draft)
            throw error
        }
    }

    /// Writes every waiting share into `vault`, oldest first, and returns the
    /// notes it changed. One that fails stays for the next time; a post for
    /// the X type stays for the app, which reads it first.
    func drain(into vault: Vault, pending: PendingSourceNotes? = .shared, now: Date = .now) -> [String] {
        var changed: [String] = []
        for (taken, item) in claim(now: now, where: { !$0.isXPost }) {
            do {
                changed += try vault.place(item, files: taken, pending: pending)
                finish(taken)
            } catch {
                release(taken)
            }
        }
        return changed
    }

    /// The waiting shares `wanted` picks, oldest first, each taken for this
    /// process alone: the sheet and the app may both be here, and a rename
    /// has one winner. Hand each back with `finish` or `release`.
    func claim(now: Date = .now, where wanted: (Item) -> Bool) -> [(taken: URL, item: Item)] {
        let fm = FileManager.default
        func names() -> [URL] { (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] }
        for left in names() where left.pathExtension == Self.taken {
            let since = (try? left.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(since) > Self.patience { try? fm.moveItem(at: left, to: left.deletingPathExtension()) }
        }
        let waiting = names().filter(\.pathExtension.isEmpty).compactMap { url -> (url: URL, item: Item)? in
            guard let item = try? JSONDecoder().decode(Item.self, from: Data(contentsOf: url.appendingPathComponent(Self.record))), wanted(item) else { return nil }
            return (url, item)
        }
        return waiting.sorted { $0.item.shared < $1.item.shared }.compactMap { url, item in
            let mine = url.appendingPathExtension(Self.taken)
            guard (try? fm.moveItem(at: url, to: mine)) != nil else { return nil }
            try? fm.setAttributes([.modificationDate: now], ofItemAtPath: mine.path)
            return (mine, item)
        }
    }

    /// The share is in the vault: it leaves the inbox.
    func finish(_ taken: URL) { try? FileManager.default.removeItem(at: taken) }

    /// The share could not be written now: it waits for the next time.
    func release(_ taken: URL) { try? FileManager.default.moveItem(at: taken, to: taken.deletingPathExtension()) }
}

/// Writes a share where the sheet said, in the Markdown Tauri writes
/// (placed-capture.ts, file-capture.ts): today's note, a link under Links and
/// anything else in the day's own body; the end of a note; or a note of its
/// own, linked from today.
extension Vault {
    private static let links = "Links"

    /// Returns the paths changed: none when the note already holds the link.
    fileprivate func place(_ item: ShareInbox.Item, files folder: URL, pending: PendingSourceNotes?) throws -> [String] {
        let today = DailyLayout.load(root: root).path(for: item.shared)
        switch item.content {
        case .text(let words):
            try add(to: today) { NoteBlocks.appending(item: words, to: $0) }
            return [today]
        case .files(let names):
            let block = try attach(names, from: folder, thought: item.thought)
            if case .new(let title, let place) = item.place {
                let title = Self.title(title, else: "Shared files")
                let path = try createNote(titled: title, in: place, text: "---\nid: \(SourceNote.newID())\n---\n# \(title)\n\n\(block)\n")
                try add(to: today) { NoteBlocks.inserting(SourceNote.wikiLink(to: path, title: title), beforeSection: Self.links, in: $0) }
                return [path, today]
            }
            if let path = picked(item) {
                try add(to: path) { NoteBlocks.appending(block, to: $0) }
                return [path]
            }
            try add(to: today) { NoteBlocks.inserting(block, beforeSection: Self.links, in: $0) }
            return [today]
        case .link(let url, let title, let selection, let description, let look):
            var note = SourceNote(url: url, title: Self.title(title, else: url.host() ?? url.absoluteString), look: look,
                                  selection: selection, thought: item.thought, captured: item.shared, about: description)
            if case .new(let title, let place) = item.place {
                note.title = Self.title(title, else: note.title)
                let path = try createNote(titled: note.title, in: place, text: note.markdown())
                // Without it the note keeps the link alone, as for a page that cannot be read.
                if note.hasContent { try? pending?.add(.init(note: note, path: path)) }
                try add(to: today) { NoteBlocks.appending(SourceNote.wikiLink(to: path, title: note.title), underSection: Self.links, in: $0) }
                return [path, today]
            }
            let path = picked(item) ?? today, block = note.block()
            guard try !current(path).contains(url.absoluteString) else { return [] }
            try add(to: path) { path == today && picked(item) == nil ? NoteBlocks.appending(block, underSection: Self.links, in: $0) : NoteBlocks.appending(block, to: $0) }
            if note.blockWaits { try? pending?.add(.init(note: note, path: path, card: block)) }
            return [path]
        }
    }

    /// The note picked in the sheet; nil when it is gone, and today takes it.
    private func picked(_ item: ShareInbox.Item) -> String? {
        guard case .note(let path) = item.place, Vault.present(url(for: path)) else { return nil }
        return path
    }

    /// The note's text, empty when there is none yet. One that is there and
    /// cannot be read throws: it would be written over.
    func current(_ path: String) throws -> String {
        Vault.present(url(for: path)) ? try String(contentsOf: url(for: path), encoding: .utf8) : ""
    }

    /// Adds to a note from the text it holds now, making it when there is none.
    func add(to path: String, _ next: (String) -> String) throws {
        try change(path) { next($0 ?? "") }
    }

    /// Copies the files into the attachment folder; returns the paragraphs
    /// that show them: a picture as itself, any other file as its link.
    private func attach(_ names: [String], from folder: URL, thought: String) throws -> String {
        var blocks: [String] = []
        for (index, name) in names.enumerated() {
            let data = try Data(contentsOf: folder.appendingPathComponent("\(index)"), options: .mappedIfSafe)
            let own = name as NSString
            let ext = own.pathExtension.lowercased()
            let path = try keepAsset(data, named: Self.slug(own.deletingPathExtension.replacingOccurrences(of: ".", with: "-")) + (ext.isEmpty ? "" : "." + ext))
            let picture = ["png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "heif"].contains(ext)
            blocks.append(picture ? "![](\(SourceNote.destination(path)))" : SourceNote.link(name, path))
        }
        return (blocks + (thought.isEmpty ? [] : [thought])).joined(separator: "\n\n")
    }

    /// A title on one line, without what would break a `[[link]]`.
    private static func title(_ title: String, else fallback: String) -> String {
        let line = title.replacing(/[\[\]|\s]+/, with: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? fallback : line
    }
}

/// Where a block goes in a note's text, as core's markdown/edit.ts puts it:
/// a paragraph of its own, one blank line from what is around it.
enum NoteBlocks {
    static func appending(_ block: String, to text: String) -> String {
        joined(text[...], block, "")
    }

    /// At the end of the `## [[title]]` section, made at the note's end when
    /// missing; a plain `## title` becomes the link.
    static func appending(_ block: String, underSection title: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard let section = section(title, in: lines) else { return appending("## [[\(title)]]\n\n" + block, to: text) }
        if !lines[section.lowerBound].contains("[[") { lines[section.lowerBound] = "## [[\(title)]]" }
        return joined(lines[..<section.upperBound].joined(separator: "\n")[...], block, lines[section.upperBound...].joined(separator: "\n"))
    }

    /// In the note's own body: above that section, else at the end.
    static func inserting(_ block: String, beforeSection title: String, in text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard let section = section(title, in: lines) else { return appending(block, to: text) }
        return joined(lines[..<section.lowerBound].joined(separator: "\n")[...], block, lines[section.lowerBound...].joined(separator: "\n"))
    }

    /// How a quick line is written (core's `ListItemKind`): a bullet, a
    /// square `- [ ]` checkbox, or Kore's round `+ [ ]` task.
    enum ItemKind: Sendable { case bullet, checkbox, task }

    /// `words`, on one line, as the last item of the list the note ends with,
    /// else as a list of its own. A checkbox never joins a `+` list and a
    /// task joins only one (`appendListItem`): a `+ [ ]` line is a task.
    static func appending(item words: String, kind: ItemKind = .bullet, to text: String) -> String {
        let words = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let payload = kind == .bullet ? words : "[ ] " + words
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The list's own first-level line, above what is indented under it.
        let last = written.components(separatedBy: "\n").last { !$0.isEmpty && !$0.hasPrefix(" ") && !$0.hasPrefix("\t") }
        let joins: (Substring) -> Bool = { mark in
            switch kind {
            case .bullet: true
            case .checkbox: mark != "+"
            case .task: mark == "+"
            }
        }
        guard let mark = last?.firstMatch(of: /^([-*+])\s/)?.output.1, joins(mark) else {
            return appending((kind == .task ? "+ " : "- ") + payload, to: text)
        }
        return kept(text[...]) + "\n\(mark) \(payload)\n"
    }

    /// `content` as one list item under the `## [[title]]` section
    /// (`appendListItemUnderBacklinkedHeading`): it joins the first bullet
    /// list before the section's next heading, with that list's own bullet,
    /// or starts one right under the heading. A plain `## title` becomes the
    /// link; a missing section is made at the note's end.
    static func appending(listItem content: String, underSection title: String, in text: String) -> String {
        let item = content.trimmingCharacters(in: .whitespaces)
        var lines = text.components(separatedBy: "\n")
        guard let section = section(title, in: lines) else { return appending("## [[\(title)]]\n\n- " + item, to: text) }
        if !lines[section.lowerBound].contains("[[") { lines[section.lowerBound] = "## [[\(title)]]" }
        let body = (section.lowerBound + 1)..<section.upperBound
        // Any heading ends the part an entry may land in: never a subsection the user wrote.
        let end = body.first { lines[$0].firstMatch(of: /^ {0,3}#{1,6}[ \t]/) != nil } ?? section.upperBound
        if let list = (body.lowerBound..<end).first(where: { lines[$0].firstMatch(of: /^[-+*][ \t]/) != nil }) {
            var last = list
            while last + 1 < end, lines[last + 1].firstMatch(of: /^[-+*][ \t]/) != nil
                || ((lines[last + 1].hasPrefix(" ") || lines[last + 1].hasPrefix("\t")) && !lines[last + 1].trimmingCharacters(in: .whitespaces).isEmpty) {
                last += 1
            }
            let mark = lines[list].prefix(1)
            lines.insert("\(mark) \(item)", at: last + 1)
            return lines.joined(separator: "\n")
        }
        // Starting the list: the blank lines the author left stay below it.
        let next = (body.lowerBound..<lines.count).first { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        let gap = next.map { $0 - body.lowerBound } ?? 0
        var inserted = ["", "- " + item]
        if next == nil {
            lines.removeSubrange(body.lowerBound..<lines.count)
            inserted.append("")
        } else if gap == 0 {
            inserted.append("")
        }
        lines.insert(contentsOf: inserted, at: body.lowerBound)
        return lines.joined(separator: "\n")
    }

    private static func joined(_ before: Substring, _ block: String, _ after: String) -> String {
        let before = kept(before)
        return (before.isEmpty ? "" : before + "\n\n") + block + "\n" + (after.isEmpty ? "" : "\n" + after)
    }

    private static func kept(_ text: Substring) -> String {
        text.lastIndex { !$0.isWhitespace }.map { String(text[...$0]) } ?? ""
    }

    /// The section's lines, from its heading to the next of its level or
    /// higher; headings inside code blocks are code.
    static func section(_ title: String, in lines: [String]) -> Range<Int>? {
        var start: Int?, fence: Substring?
        for (index, line) in lines.enumerated() {
            if let mark = line.prefixMatch(of: /\s{0,3}(```|~~~)/)?.output.1 {
                if fence == nil { fence = mark } else if fence == mark { fence = nil }
            }
            guard fence == nil, let heading = line.firstMatch(of: /^(#{1,2})[ \t]+(.*)$/)?.output else { continue }
            if let start { return start..<index }
            let name = heading.2.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = name.wholeMatch(of: /\[\[([^\]|]+)(?:\|[^\]]*)?\]\]/).map { String($0.output.1).trimmingCharacters(in: .whitespaces) } ?? name
            if heading.1 == "##", TextRules.fold(target) == TextRules.fold(title) { start = index }
        }
        return start.map { $0..<lines.count }
    }
}

/// The note list the sheet offers (`share-targets.json`, which the app
/// publishes as it opens and goes to the background), kept current by the
/// sheet itself: a note it just wrote leads the list and counts in its
/// folders, so the next share finds it without the app opening in between.
/// Plain JSON, the shape both the app's `ShareTargetList` and the sheet's
/// `ShareTargets` read.
enum ShareTargetsFile {
    static let name = "share-targets.json"

    static func note(_ paths: [String], in vault: Vault, now: Date = .now) {
        guard !paths.isEmpty,
              let file = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Vault.appGroup)?.appendingPathComponent(name) else { return }
        // Daily notes are not offered: Today is its own row.
        let daily = DailyLayout.load(root: vault.root)
        let notes = paths.filter { daily.date(of: $0) == nil }.map { path in (path: path, title: title(of: path, in: vault)) }
        guard let data = adding(notes, to: try? Data(contentsOf: file), now: now) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// `list` with `notes` first, newest; a note it did not hold yet counts
    /// in every folder above it. Nil for a list in a shape it cannot read.
    static func adding(_ notes: [(path: String, title: String)], to list: Data?, now: Date) -> Data? {
        var root: [String: Any] = ["version": 1, "notes": [], "folders": [], "newNoteFolder": ""]
        if let list {
            guard let read = (try? JSONSerialization.jsonObject(with: list)) as? [String: Any], read["version"] as? Int == 1 else { return nil }
            root = read
        }
        var listed = root["notes"] as? [[String: Any]] ?? []
        var folders = root["folders"] as? [[String: Any]] ?? []
        let mtime = now.timeIntervalSince1970 * 1000
        for note in notes.reversed() {
            let known = listed.contains { $0["path"] as? String == note.path }
            listed.removeAll { $0["path"] as? String == note.path }
            listed.insert(["path": note.path, "title": note.title, "mtime": mtime], at: 0)
            guard !known else { continue }
            var folder = (note.path as NSString).deletingLastPathComponent
            while !folder.isEmpty {
                if let at = folders.firstIndex(where: { $0["path"] as? String == folder }) {
                    folders[at]["count"] = (folders[at]["count"] as? Int ?? 0) + 1
                } else {
                    folders.append(["path": folder, "count": 1])
                }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        root["notes"] = listed
        root["folders"] = folders
        return try? JSONSerialization.data(withJSONObject: root)
    }

    /// The note's `# ` title, else its file name.
    private static func title(of path: String, in vault: Vault) -> String {
        let text = (try? vault.read(path)) ?? ""
        let heading = text.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        return heading.flatMap { $0.isEmpty ? nil : $0 } ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
