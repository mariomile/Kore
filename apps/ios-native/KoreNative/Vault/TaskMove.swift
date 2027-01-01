import Foundation

/// Moving a task to a project (core markdown/task-move.ts, the Tasks view's
/// "Move to…", Todoist's `m`): cut its list item, its line and every line
/// nested under it so subtasks travel along, then paste it at the end of a
/// section or of the target note. The task line is carried byte for byte
/// (date, priority, repeat, links), only re-indented to the top level.
enum TaskMove {
    /// Where a moved task lands: a project note and maybe one of its headings.
    struct Target: Hashable, Sendable {
        let notePath: String
        /// A heading of the target note, nil for the end of the note.
        let section: String?
    }

    /// The items at `offsets` (each task's `[ ]`), cut out with the items
    /// nested under them (`BlockModel`'s block, as the editor moves it); the
    /// lines come back by offset, dedented to column 0. An item nested under
    /// another one cut travels inside it and has no lines of its own.
    static func cut(_ source: String, at offsets: [Int]) -> (source: String, blocks: [Int: [String]]) {
        let raw = source as NSString
        var blocks: [Int: [String]] = [:]
        var taken: [NSRange] = []
        for offset in offsets.sorted() where offset >= (taken.last.map(NSMaxRange) ?? 0) {
            guard let item = item(in: raw, at: offset) else { continue }
            blocks[offset] = item.lines
            taken.append(item.range)
        }
        let rest = NSMutableString(string: source)
        for range in taken.reversed() { rest.deleteCharacters(in: range) }
        return (rest as String, blocks)
    }

    private static func item(in raw: NSString, at offset: Int) -> (range: NSRange, lines: [String])? {
        var ranges: [NSRange] = []
        var cursor = offset
        while cursor < raw.length {
            ranges.append(raw.lineRange(for: NSRange(location: cursor, length: 0)))
            cursor = NSMaxRange(ranges[ranges.count - 1])
        }
        guard let first = ranges.first else { return nil }
        let rest = ranges.map(raw.substring)
        let block = rest[..<BlockModel.subtreeEnd(rest, 0)]
        let indent = block[0].prefix { $0 == " " || $0 == "\t" }.count
        let lines = block.map { line in
            let line = line.trimmingCharacters(in: .newlines)
            let lead = line.prefix(indent)
            return String(line.dropFirst(lead.allSatisfy { $0 == " " || $0 == "\t" } ? indent : lead.prefix { $0 == " " || $0 == "\t" }.count))
        }
        return (NSRange(location: first.location, length: NSMaxRange(ranges[block.count - 1]) - first.location), lines)
    }

    /// The headings a task can move under: top-level, level 2 or deeper, in
    /// order, once each (a task's own `section` rule).
    static func sections(in source: String) -> [String] {
        var names: [String] = []
        for heading in headings(in: source) where heading.level >= 2 && !heading.text.isEmpty && !names.contains(heading.text) {
            names.append(heading.text)
        }
        return names
    }

    /// `source` with the cut `lines` after the last line of `section` (up to
    /// the next heading of its level or higher), or at the end when nil. A
    /// section the note lost is added back as a `##` heading at the end.
    static func paste(_ lines: [String], into source: String, section: String?) -> String {
        let ending = source.contains("\r\n") ? "\r\n" : "\n"
        let text = lines.joined(separator: ending)
        let base = trimmingEnd(source)
        guard let section else { return (base.isEmpty ? "" : base + ending) + text + ending }
        let all = headings(in: source)
        guard let target = all.first(where: { $0.level >= 2 && $0.text == section }) else {
            return (base.isEmpty ? "" : base + ending + ending) + "## \(section)" + ending + ending + text + ending
        }
        let next = all.first { $0.from > target.from && $0.level <= target.level }
        let raw = source as NSString
        let sectionEnd = next?.from ?? raw.length
        let head = trimmingEnd(raw.substring(to: sectionEnd))
        let rest = raw.substring(from: sectionEnd)
        return head + ending + text + ending + (next == nil ? "" : ending) + rest
    }

    private static func trimmingEnd(_ text: String) -> String {
        String(text[..<(text.lastIndex { !$0.isWhitespace }.map(text.index(after:)) ?? text.startIndex)])
    }

    /// The note's top-level headings as the index reads them (never in
    /// frontmatter, code, a list or a quote), with their UTF-16 offsets.
    private static func headings(in source: String) -> [IndexedNote.Heading] {
        IndexedNote(path: "", source: source, layout: .standard).headings.filter(\.isTopLevel)
    }
}

extension Vault {
    /// Moves `tasks`, each with the items nested under it, to `target` in the
    /// order given, writing every note once. The target gains them before a
    /// source loses any, and a failed write takes the earlier ones back: at
    /// worst a task is in both notes, never in neither.
    func moveTasks(_ tasks: [TaskItem], to target: TaskMove.Target) throws -> [NoteChange] {
        let sources = Dictionary(grouping: tasks, by: \.notePath)
        return try WriteTurns.shared.hold(([target.notePath] + sources.keys).map(url(for:))) {
            var before: [String: String] = [:], after: [String: String] = [:]
            var blocks: [TaskItem.ID: [String]] = [:]
            for (path, items) in sources {
                let source = try read(path)
                let offsets = try items.map { try offset(of: $0, in: source) }
                let cut = TaskMove.cut(source, at: offsets)
                for (item, offset) in zip(items, offsets) { blocks[item.id] = cut.blocks[offset] }
                before[path] = source
                after[path] = cut.source
            }
            let lines = tasks.flatMap { blocks.removeValue(forKey: $0.id) ?? [] }
            guard !lines.isEmpty else { throw TaskError.stale }
            let base = try before[target.notePath] ?? read(target.notePath)
            before[target.notePath] = base
            after[target.notePath] = TaskMove.paste(lines, into: after[target.notePath] ?? base, section: target.section)
            var done: [NoteChange] = []
            do {
                for path in [target.notePath] + before.keys.filter({ $0 != target.notePath }).sorted() {
                    done.append(try edit(path) { onDisk in
                        guard onDisk == before[path], let text = after[path] else { throw TaskError.stale }
                        return text
                    })
                }
            } catch {
                try? undo(done)
                throw error
            }
            return done
        }
    }
}
