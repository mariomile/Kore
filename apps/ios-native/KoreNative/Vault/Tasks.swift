import Foundation
import SQLite3

/// One open checkbox somewhere in the vault: a row of the Tasks tab.
/// Located the way Kore locates it (packages/core markdown/edit.ts): the
/// marker's UTF-16 offset in the file plus the marker line from `[` to the
/// end of the line (`raw`), so an edit above the task cannot toggle the
/// wrong line.
struct TaskItem: Identifiable, Hashable, Sendable {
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
    /// `- [ ] text`, `* [x] text`, `1. [ ] text`: the bullet, then the marker.
    private static let line = try! NSRegularExpression(pattern: #"^[ \t]*(?:[-*+]|\d+[.)])[ \t]+(\[[ xX]\])(?=[ \t]|$)"#)
    /// Any list item, task or not: its indent decides the nesting.
    private static let item = try! NSRegularExpression(pattern: #"^([ \t]*)(?:[-*+]|\d+[.)])[ \t]"#)

    /// Every task in `source`, outside frontmatter and fenced code, with the
    /// same offset and `raw` Kore's indexer stores.
    static func extract(_ source: String, path: String, title: String, modified: Date, openOnly: Bool) -> [TaskItem] {
        let ns = source as NSString
        var tasks: [TaskItem] = []
        var fence: String?
        var start = 0
        var first = true
        var inFrontmatter = false
        /// Indent widths of the list items open above the current line.
        var indents: [Int] = []
        // `<`, not `<=`: at the very end of a file with no final newline,
        // lineRange hands back the last line again and the loop never ends.
        while start < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: start, length: 0))
            var content = ns.substring(with: lineRange)
            while content.hasSuffix("\n") || content.hasSuffix("\r") { content.removeLast() }
            defer {
                first = false
                start = lineRange.location + max(lineRange.length, 1)
            }
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            if first, trimmed == "---" { inFrontmatter = true; continue }
            if inFrontmatter { if trimmed == "---" { inFrontmatter = false }; continue }
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence = String(trimmed.prefix(3)); continue }
            let range = NSRange(location: 0, length: (content as NSString).length)
            var depth = 0
            if let listItem = item.firstMatch(in: content, range: range) {
                let width = (content as NSString).substring(with: listItem.range(at: 1)).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                while let last = indents.last, last >= width { indents.removeLast() }
                depth = indents.count
                indents.append(width)
            } else if !trimmed.isEmpty, !content.hasPrefix(" "), !content.hasPrefix("\t") {
                indents.removeAll()
            }
            guard let match = line.firstMatch(in: content, range: range) else { continue }
            let marker = match.range(at: 1)
            let checked = (content as NSString).substring(with: marker) != "[ ]"
            if openOnly, checked { continue }
            let raw = (content as NSString).substring(from: marker.location)
            tasks.append(TaskItem(
                notePath: path,
                offset: lineRange.location + marker.location,
                raw: raw,
                text: plain(String(raw.dropFirst(3))),
                noteTitle: title,
                noteModified: modified,
                depth: depth,
                checked: checked
            ))
        }
        return tasks
    }

    /// The index's task text, without a leading marker if it kept one.
    static func words(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("["), t.count >= 3, ["[ ]", "[x]", "[X]"].contains(String(t.prefix(3))) else { return t }
        return String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
    }

    /// The task's words without Markdown: `[[a|b]]` reads b, `[t](u)` reads t.
    static func plain(_ markdown: String) -> String {
        var s = markdown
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
    enum TaskError: Error { case stale, unreadable }

    /// `openTasks`, refusing when the vault folder itself cannot be read
    /// (an empty list would then pass for a vault with nothing to do).
    func scanTasks(fresh: Set<String>) throws -> [TaskItem] {
        guard FileManager.default.isReadableFile(atPath: root.path) else { throw TaskError.unreadable }
        return openTasks(fresh: fresh)
    }

    /// Open tasks, newest note first. From the index's `tasks` table
    /// (migration 0011) when there is one; notes saved since the index was
    /// built (`fresh`) are read from disk instead, as is every note without
    /// an index.
    func openTasks(fresh: Set<String>) -> [TaskItem] {
        var tasks: [TaskItem]
        var reread = fresh
        if let (indexed, known) = openTasksFromIndex() {
            // Notes the index has not caught up with (sync, another app, a
            // note born after the build) are read from disk too: unknown to
            // the index, or changed on disk since their indexed version. The
            // index file's own date says nothing here: any later write to it
            // bumps it without indexing those notes.
            reread.formUnion(markdownPaths().filter { path, modified in
                guard let seen = known[path] else { return true }
                return modified.timeIntervalSince(seen) > 1
            }.map(\.path))
            tasks = withDepth(indexed.filter { !reread.contains($0.notePath) })
        } else {
            tasks = []
            reread = Set(markdownPaths().map(\.path))
        }
        for path in reread { tasks += self.tasks(in: path) }
        return tasks.sorted { ($0.noteModified, $1.offset) > ($1.noteModified, $0.offset) }
    }

    /// Ticked tasks, most recently edited note first: Kore's "Show
    /// archived". Read from the files, newest first, up to `limit`.
    func completedTasks(limit: Int = 300) -> [TaskItem] {
        var found: [TaskItem] = []
        let naming = naming
        for file in markdownPaths().sorted(by: { $0.modified > $1.modified }) {
            guard let source = try? read(file.path), source.contains("[x]") || source.contains("[X]") else { continue }
            let stem = ((file.path as NSString).lastPathComponent as NSString).deletingPathExtension
            let title = NoteText.summarize(String(source.prefix(4096)), fileName: stem, path: file.path, naming: naming).title
            found += TaskText.extract(source, path: file.path, title: title, modified: file.modified, openOnly: false).filter(\.checked)
            if found.count >= limit { break }
        }
        return found
    }

    /// One note's open tasks, read from its file.
    func tasks(in path: String) -> [TaskItem] {
        guard let source = try? read(path) else { return [] }
        let modified = (try? url(for: path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let title = NoteText.summarize(String(source.prefix(4096)), fileName: stem, path: path, naming: naming).title
        return TaskText.extract(source, path: path, title: title, modified: modified, openOnly: true)
    }

    /// Today's open tasks, then the newest from the rest of the vault: what
    /// the Today widget and "mark done" offer first.
    func todayFirstTasks(limit: Int) -> [TaskItem] {
        let today = todayPath()
        let first = tasks(in: today)
        let rest = openTasks(fresh: [today]).filter { $0.notePath != today }
        return Array((first + rest).prefix(limit))
    }

    /// The index keeps no nesting, so read each note with open tasks once
    /// and take every task's depth from the file (offset and `raw` agree).
    private func withDepth(_ tasks: [TaskItem]) -> [TaskItem] {
        var depths: [String: Int] = [:]
        for path in Set(tasks.map(\.notePath)) {
            guard let source = try? read(path) else { continue }
            for task in TaskText.extract(source, path: path, title: "", modified: .distantPast, openOnly: true) where task.depth > 0 {
                depths[task.id] = task.depth
            }
        }
        return tasks.map { task in
            var copy = task
            copy.depth = depths[task.id] ?? 0
            return copy
        }
    }

    /// Open tasks from the index, and every indexed note's `mtime`.
    private func openTasksFromIndex() -> ([TaskItem], [String: Date])? {
        let dbURL = root.appendingPathComponent(".kore/index.sqlite")
        var db: OpaquePointer?
        guard FileManager.default.fileExists(atPath: dbURL.path),
              sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT t.note_path, t.marker_offset, t.raw, t.text, n.title, n.mtime
            FROM tasks t JOIN notes n ON n.path = t.note_path
            WHERE t.checked = 0
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        var tasks: [TaskItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let raw = Double(sqlite3_column_int64(stmt, 5))
            tasks.append(TaskItem(
                notePath: String(cString: sqlite3_column_text(stmt, 0)),
                offset: Int(sqlite3_column_int64(stmt, 1)),
                raw: String(cString: sqlite3_column_text(stmt, 2)),
                text: TaskText.words(String(cString: sqlite3_column_text(stmt, 3))),
                noteTitle: String(cString: sqlite3_column_text(stmt, 4)),
                noteModified: Self.indexDate(raw)
            ))
        }
        var known: [String: Date] = [:]
        var notesStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT path, mtime FROM notes", -1, &notesStmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(notesStmt) }
        while sqlite3_step(notesStmt) == SQLITE_ROW {
            known[String(cString: sqlite3_column_text(notesStmt, 0))] = Self.indexDate(Double(sqlite3_column_int64(notesStmt, 1)))
        }
        return (tasks, known)
    }

    /// The index stores `mtime` in milliseconds (older builds: seconds).
    private static func indexDate(_ raw: Double) -> Date {
        Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw)
    }

    /// Every Markdown file in the vault with its modification date.
    func markdownPaths() -> [(path: String, modified: Date)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var paths: [(path: String, modified: Date)] = []
        for case let url as URL in walker {
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            guard VaultPath.isNote(path) else { continue }
            let modified = (try? url.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast
            paths.append((path, modified))
        }
        return paths
    }

    /// Flips `[ ]` and `[x]` by splicing the three marker characters, nothing
    /// else, as Kore's toggleTaskMarker does. The recorded offset is trusted
    /// only while that line is still a task with the same `raw`; otherwise the
    /// unique task with those words is used, and anything else refuses (stale)
    /// rather than ticking the wrong line. Returns the new file text.
    /// `onlyComplete`: tick it, never untick. A Complete Task from a widget
    /// drawn before the task was done elsewhere must not reopen it; the
    /// file comes back unchanged instead. Completing a recurring task also
    /// appends its next occurrence to the note.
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
        let open = ns.substring(with: marker) == "[ ]"
        if onlyComplete, !open { return source }
        let next = open ? "[x]" : "[ ]"
        var text = ns.replacingCharacters(in: marker, with: next)
        // Completing a `@repeat(...)` task appends its next occurrence.
        if open, let raw = found.first(where: { $0.offset == offset })?.raw, let spawned = TaskRepeats.spawnLine(afterCompleting: raw) {
            if !text.hasSuffix("\n") { text += "\n" }
            text += spawned + "\n"
        }
        try text.write(to: url(for: task.notePath), atomically: true, encoding: .utf8)
        Vault.wrote(url(for: task.notePath))
        return text
    }
}
