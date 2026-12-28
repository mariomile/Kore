import Foundation

/// The marks a task's box may hold (Obsidian's states, `NoteMarks`): every
/// place that reads a task line knows them all. In progress, deferred and
/// waiting for the user's ok (`[?]`) are open; done and cancelled are closed.
enum TaskMarks {
    /// A box with any of them, for a line's pattern (no capture).
    static let box = #"\[[ xX/?>-]\]"#

    /// A ticked box, not a cancelled one.
    static func isDone(_ box: some StringProtocol) -> Bool { box.hasPrefix("[x]") || box.hasPrefix("[X]") }

    static func isClosed(_ mark: String) -> Bool { ["x", "X", "-"].contains(mark) }

    /// Whether the box in a line's marker (`- [x] `) is closed.
    static func closed(in marker: some StringProtocol) -> Bool {
        guard let open = marker.firstIndex(of: "[") else { return false }
        return isClosed(String(marker[marker.index(after: open)...].prefix(1)))
    }

    /// Kore's priority, written in the task as a leading bang run
    /// (task-priority.ts): `!!` high (2), `!` medium (1), none (0).
    static func priority(of raw: String) -> Int {
        // Every sort asks this of every task it compares: read by hand, no regex.
        let space = UInt8(ascii: " "), tab = UInt8(ascii: "\t")
        let content = raw.dropFirst(3).utf8.drop { $0 == space || $0 == tab }
        let bangs = content.prefix { $0 == UInt8(ascii: "!") }.count, rest = content.dropFirst(bangs)
        guard bangs == 1 || bangs == 2 else { return 0 }
        // A line that ends in `\r\n` keeps its `\r`.
        return rest.isEmpty || rest.first == space || rest.first == tab || rest.elementsEqual([UInt8(ascii: "\r")]) ? bangs : 0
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
    /// Belongs in Tasks. A bare checkbox in a note is a checklist, shown only
    /// when asked for (`IndexedNote.Task.isShared`, or written in a daily).
    var isListed = true
    /// What was last said under it, while it is shared with an agent.
    var update: String?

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
            TaskItem(notePath: note.path, offset: task.offset, raw: task.raw, text: task.text, noteTitle: title, noteModified: modified,
                     depth: task.depth, checked: task.checked, isListed: task.isShared || note.kind == .daily, update: task.update)
        }
    }

    /// The task's words without Markdown: `[[a|b]]` reads b, `[t](u)` reads t,
    /// and a post or picture is left out (`TaskItem.embeds`).
    static func plain(_ markdown: String) -> String {
        var s = InlineEmbeds.split(markdown).words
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

extension Vault {
    enum TaskError: Error {
        case stale, unreadable
        /// Only the user closes it, once they have read it (`TaskStep.approve`).
        case needsApproval
    }

    /// `openTasks`, refusing when the folder or the index cannot be read (an
    /// empty list would then pass for a vault with nothing to do).
    func scanTasks() throws -> [TaskItem] {
        guard FileManager.default.isReadableFile(atPath: root.path) else { throw TaskError.unreadable }
        return try tasks(checked: false)
    }

    /// Open tasks, newest note first, the checkboxes Tasks leaves out included.
    func openTasks() -> [TaskItem] { (try? tasks(checked: false)) ?? [] }

    /// Ticked tasks, most recently edited note first: Kore's "Show archived".
    /// Checklists have a limit of their own, so they never push a task out.
    func completedTasks(limit: Int = 300) -> [TaskItem] {
        let done = [true, false].flatMap { (try? tasks(checked: true, listed: $0, limit: limit)) ?? [] }
        return done.sorted { ($1.noteModified, $0.notePath, $0.offset) < ($0.noteModified, $1.notePath, $1.offset) }
    }

    private func tasks(checked: Bool, listed: Bool? = nil, limit: Int = -1) throws -> [TaskItem] {
        guard let index else {
            // A widget: it asks for open ones only.
            return markdownPaths().sorted { $0.modified > $1.modified }.flatMap { tasks(in: $0.path) }
        }
        let isListed = "(t.is_shared OR n.kind = 'daily')"
        return try index.current("""
            SELECT t.note_path, t.marker_offset, t.raw, t.text, n.title, n.mtime, t.depth, \(isListed), t.last_comment
            FROM tasks t JOIN notes n ON n.path = t.note_path
            WHERE t.checked = \(checked ? 1 : 0) AND n.kind != 'template' \(listed.map { "AND \(isListed) = \($0 ? 1 : 0)" } ?? "")
            ORDER BY n.mtime DESC, t.note_path, t.marker_offset LIMIT \(limit)
            """) { row in
            TaskItem(notePath: row.text(0), offset: Int(row.int(1)), raw: row.text(2), text: row.text(3), noteTitle: row.text(4),
                     noteModified: Date(milliseconds: row.int(5)), depth: Int(row.int(6)), checked: checked,
                     isListed: row.int(7) != 0, update: row.optional(8))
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
    /// "mark done" offers first. What waits for an ok is not to be ticked.
    func todayFirstTasks(limit: Int) -> [TaskItem] {
        let today = todayPath()
        let first = tasks(in: today)
        let rest = openTasks().filter { $0.isListed && $0.notePath != today }
        return Array((first + rest).lazy.filter { !$0.waitsForApproval }.prefix(limit))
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
    /// `done`: leave it done, or open, whatever it is now. A Complete Task
    /// from a widget drawn before the task was done elsewhere must not
    /// reopen it; the file comes back unchanged instead. Completing a
    /// recurring task also appends its next occurrence to the note, and
    /// undoing that takes it back. One that waits for the user's ok is not
    /// closed by a tick: it is approved (`take`), so its last step is not lost.
    func toggleTask(_ task: TaskItem, to done: Bool? = nil) throws -> String {
        try edit(task.notePath) { try Self.toggled(task, in: $0, to: done) }
    }

    /// `toggleTask` on a note's text.
    static func toggled(_ task: TaskItem, in source: String, to done: Bool?) throws -> String {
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
        if done == !open { return source }
        if ns.substring(with: marker) == "[?]" { throw TaskError.needsApproval }
        // The row's own box when it is on the other side: undoing a tick, or
        // a reopened cancelled task, gives the state it had.
        let had = String(task.raw.prefix(3))
        let restores = done != true && TaskMarks.closed(in: had) == open
        let next = restores ? had : open ? "[x]" : "[ ]"
        var text = ns.replacingCharacters(in: marker, with: next)
        if !restores, TaskMarks.isDone(next), let added = TaskRepeats.occurrences(from: source, to: text) {
            text = (text as NSString).replacingCharacters(in: added.range, with: added.text)
        } else if restores, !open, let without = TaskRepeats.removingOccurrence(of: task.raw, from: text) {
            text = without
        }
        return text
    }
}
