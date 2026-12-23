import Foundation

/// The marks a task's box may hold (Obsidian's states, `NoteMarks`): every
/// place that reads a task line knows them all. In progress and deferred
/// are open; done and cancelled are closed.
enum TaskMarks {
    /// A box with any of them, for a line's pattern (no capture).
    static let box = #"\[[ xX/>-]\]"#

    /// A ticked box, not a cancelled one.
    static func isDone(_ box: some StringProtocol) -> Bool { box.hasPrefix("[x]") || box.hasPrefix("[X]") }

    static func isClosed(_ mark: String) -> Bool { ["x", "X", "-"].contains(mark) }

    /// Whether the box in a line's marker (`- [x] `) is closed.
    static func closed(in marker: some StringProtocol) -> Bool {
        guard let open = marker.firstIndex(of: "[") else { return false }
        return isClosed(String(marker[marker.index(after: open)...].prefix(1)))
    }
}

/// One open checkbox somewhere in the vault: a row of the Tasks tab.
/// Located the way Kore locates it (packages/core markdown/edit.ts): the
/// marker's UTF-16 offset in the file plus the marker line from `[` to the
/// end of the line (`raw`), so an edit above the task cannot toggle the
/// wrong line.
struct TaskItem: Identifiable, Hashable, Codable, Sendable {
    let notePath: String
    let offset: Int
    let raw: String
    let text: String
    let noteTitle: String
    let noteModified: Date
    /// How deep the item sits in its list: 0 for a top item, 1 under a
    /// parent item, and so on. The Tasks tab indents child tasks by it.
    var depth = 0
    /// Ticked: only the Done view lists these.
    var checked = false

    var id: String { "\(notePath)#\(offset)" }
}

enum TaskText {
    /// Every task in `source` as the index keeps them: code and frontmatter
    /// hold none.
    static func extract(_ source: String, path: String, title: String, modified: Date, openOnly: Bool) -> [TaskItem] {
        guard source.utf8.contains(91) else { return [] }
        return items(IndexedNote(path: path, source: source, layout: .standard), title: title, modified: modified, openOnly: openOnly)
    }

    static func items(_ note: IndexedNote, title: String, modified: Date, openOnly: Bool) -> [TaskItem] {
        note.tasks.filter { !openOnly || !$0.checked }.map { task in
            TaskItem(notePath: note.path, offset: task.offset, raw: task.raw, text: readable(task.text, raw: task.raw), noteTitle: title, noteModified: modified,
                     depth: task.depth, checked: task.checked)
        }
    }

    /// The task's words without Markdown: `[[a|b]]` reads b, `[t](u)` reads t,
    /// and a post or picture is left out (`TaskItem.embeds`).
    static func plain(_ markdown: String) -> String {
        var s = TaskEmbeds.split(markdown).words
        let rules: [(String, String)] = [
            (#"\[\[([^\]|]+)\|([^\]]+)\]\]"#, "$2"),
            (#"\[\[([^\]]+)\]\]"#, "$1"),
            (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
            (#"(\*\*|__|~~|`)"#, ""),
        ]
        for (pattern, template) in rules {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

extension TaskText {
    /// A task's text as lists, search and agents read it: `indexed`, unless
    /// the task embeds something. The index keeps Tauri's text, which holds
    /// the embed's Markdown and its stored snapshot.
    static func readable(_ indexed: String, raw: String) -> String {
        guard raw.contains("![") || raw.contains("<!--") else { return indexed }
        let content = String(raw.dropFirst(3))
        return ([plain(content)] + TaskEmbeds.split(content).embeds.map(\.label)).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

extension Vault {
    enum TaskError: Error { case stale, unreadable }

    /// `openTasks`, refusing when the folder or the index cannot be read (an
    /// empty list would then pass for a vault with nothing to do).
    func scanTasks() throws -> [TaskItem] {
        guard FileManager.default.isReadableFile(atPath: root.path) else { throw TaskError.unreadable }
        return try tasks(checked: false)
    }

    /// Open tasks, newest note first.
    func openTasks() -> [TaskItem] { (try? tasks(checked: false)) ?? [] }

    /// Ticked tasks, most recently edited note first: Kore's "Show archived".
    func completedTasks(limit: Int = 300) -> [TaskItem] { (try? tasks(checked: true, limit: limit)) ?? [] }

    private func tasks(checked: Bool, limit: Int = -1) throws -> [TaskItem] {
        guard let index else {
            // A widget: it asks for open ones only.
            return markdownPaths().sorted { $0.modified > $1.modified }.flatMap { tasks(in: $0.path) }
        }
        return try index.current("""
            SELECT t.note_path, t.marker_offset, t.raw, t.text, n.title, n.mtime, t.depth
            FROM tasks t JOIN notes n ON n.path = t.note_path
            WHERE t.checked = \(checked ? 1 : 0) AND n.kind != 'template'
            ORDER BY n.mtime DESC, t.note_path, t.marker_offset LIMIT \(limit)
            """) { row in
            TaskItem(notePath: row.text(0), offset: Int(row.int(1)), raw: row.text(2), text: TaskText.readable(row.text(3), raw: row.text(2)), noteTitle: row.text(4),
                     noteModified: Date(milliseconds: row.int(5)), depth: Int(row.int(6)), checked: checked)
        }
    }

    /// One note's open tasks, read from its file.
    func tasks(in path: String) -> [TaskItem] {
        guard let source = try? read(path) else { return [] }
        let modified = (try? url(for: path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        let note = IndexedNote(path: path, source: source, layout: NoteLayout.load(root: root))
        return TaskText.items(note, title: note.title, modified: modified, openOnly: true)
    }

    /// Today's open tasks, then the newest from the rest of the vault: what
    /// the Today widget and "mark done" offer first.
    func todayFirstTasks(limit: Int) -> [TaskItem] {
        let today = todayPath()
        let first = tasks(in: today)
        let rest = openTasks().filter { $0.notePath != today }
        return Array((first + rest).prefix(limit))
    }

    /// Every Markdown file in the vault with its modification date.
    func markdownPaths() -> [(path: String, modified: Date)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var paths: [(path: String, modified: Date)] = []
        for case let url as URL in walker {
            let path = VaultPath.of(url, under: rootPath)
            guard VaultPath.isNote(path) else { continue }
            let modified = (try? url.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast
            paths.append((path, modified))
        }
        return paths
    }

    /// Flips an open box and `[x]` by splicing the three marker characters, nothing
    /// else, as Kore's toggleTaskMarker does. The recorded offset is trusted
    /// only while that line is still a task with the same `raw`; otherwise the
    /// unique task with those words is used, and anything else refuses (stale)
    /// rather than ticking the wrong line. Returns the new file text.
    /// `onlyComplete`: tick it, never untick. A Complete Task from a widget
    /// drawn before the task was done elsewhere must not reopen it; the
    /// file comes back unchanged instead. Completing a recurring task also
    /// appends its next occurrence to the note, and undoing that takes it back.
    func toggleTask(_ task: TaskItem, onlyComplete: Bool = false) throws -> String {
        let source = try read(task.notePath)
        let found = TaskText.extract(source, path: task.notePath, title: "", modified: .distantPast, openOnly: false)
        // The words after the marker: the same task whether it is ticked or
        // not, so a tick can be undone from the row it was made on.
        let words = task.raw.dropFirst(3)
        let offset: Int
        if found.contains(where: { $0.offset == task.offset && $0.raw.dropFirst(3) == words }) {
            offset = task.offset
        } else {
            let matches = found.filter { $0.raw.dropFirst(3) == words }
            guard matches.count == 1 else { throw TaskError.stale }
            offset = matches[0].offset
        }
        let ns = source as NSString
        let marker = NSRange(location: offset, length: 3)
        let open = !TaskMarks.closed(in: ns.substring(with: marker))
        if onlyComplete, !open { return source }
        // The row's own box when it is on the other side: undoing a tick, or
        // a reopened cancelled task, gives the state it had.
        let had = String(task.raw.prefix(3))
        let restores = !onlyComplete && TaskMarks.closed(in: had) == open
        let next = restores ? had : open ? "[x]" : "[ ]"
        var text = ns.replacingCharacters(in: marker, with: next)
        if !restores, TaskMarks.isDone(next), let added = TaskRepeats.occurrences(from: source, to: text) {
            text = (text as NSString).replacingCharacters(in: added.range, with: added.text)
        } else if restores, !open, let without = TaskRepeats.removingOccurrence(of: task.raw, from: text) {
            text = without
        }
        try text.write(to: url(for: task.notePath), atomically: true, encoding: .utf8)
        Vault.wrote(url(for: task.notePath))
        return text
    }
}
