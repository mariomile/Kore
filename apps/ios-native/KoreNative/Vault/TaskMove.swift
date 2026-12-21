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

    /// One note just before and just after a move rewrote it, for the undo.
    struct Rewrite: Sendable, Equatable {
        let path: String
        let before: String
        let after: String
    }

    /// The task's item at `offset` (its `[ ]`), cut out with the items nested
    /// under it (`BlockModel`'s block, as the editor moves it); the lines
    /// come back dedented to column 0.
    static func cut(_ source: String, at offset: Int) -> (source: String, lines: [String]) {
        let raw = source as NSString
        var ranges: [NSRange] = []
        var cursor = offset
        while cursor < raw.length {
            ranges.append(raw.lineRange(for: NSRange(location: cursor, length: 0)))
            cursor = NSMaxRange(ranges[ranges.count - 1])
        }
        guard let first = ranges.first else { return (source, []) }
        let rest = ranges.map(raw.substring)
        let block = rest[..<BlockModel.subtreeEnd(rest, 0)]
        let indent = block[0].prefix { $0 == " " || $0 == "\t" }.count
        let lines = block.map { line in
            let line = line.trimmingCharacters(in: .newlines)
            let lead = line.prefix(indent)
            return String(line.dropFirst(lead.allSatisfy { $0 == " " || $0 == "\t" } ? indent : lead.prefix { $0 == " " || $0 == "\t" }.count))
        }
        let end = NSMaxRange(ranges[block.count - 1])
        return (raw.replacingCharacters(in: NSRange(location: first.location, length: end - first.location), with: ""), lines)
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
    /// Moves `task`, with the items nested under it, to `target`. The target
    /// gains the block before the source loses it, and a failed cut takes the
    /// copy back out: at worst the task is in both notes, never in neither.
    func moveTask(_ task: TaskItem, to target: TaskMove.Target) throws -> [TaskMove.Rewrite] {
        let source = try read(task.notePath)
        let offset = try offset(of: task, in: source)
        let cut = TaskMove.cut(source, at: offset)
        guard !cut.lines.isEmpty else { throw TaskError.stale }
        if task.notePath == target.notePath {
            let after = TaskMove.paste(cut.lines, into: cut.source, section: target.section)
            _ = try save(after, to: task.notePath, base: source)
            return [TaskMove.Rewrite(path: task.notePath, before: source, after: after)]
        }
        let targetBefore = try read(target.notePath)
        let targetAfter = TaskMove.paste(cut.lines, into: targetBefore, section: target.section)
        _ = try save(targetAfter, to: target.notePath, base: targetBefore)
        let added = TaskMove.Rewrite(path: target.notePath, before: targetBefore, after: targetAfter)
        do {
            _ = try save(cut.source, to: task.notePath, base: source)
        } catch {
            try? restore(added)
            throw error
        }
        return [added, TaskMove.Rewrite(path: task.notePath, before: source, after: cut.source)]
    }

    /// Undoes a move, newest write first. A note edited since keeps its text
    /// and the whole undo is refused (`TaskError.stale`): taking back one
    /// half would leave the task in both notes.
    func undoTaskMove(_ rewrites: [TaskMove.Rewrite]) throws {
        guard try rewrites.allSatisfy({ try read($0.path) == $0.after }) else { throw TaskError.stale }
        for rewrite in rewrites.reversed() { try restore(rewrite) }
    }

    private func restore(_ rewrite: TaskMove.Rewrite) throws {
        guard try read(rewrite.path) == rewrite.after else { throw TaskError.stale }
        _ = try save(rewrite.before, to: rewrite.path, base: rewrite.after)
    }
}
