import Foundation

extension NoteUndo {
    /// A note's frontmatter with the edit `before` → `after` taken out,
    /// property by property: one the owner changed since stays, the rest go
    /// back. Whole properties move, never single lines, so what comes out is
    /// always as readable as what went in.
    static func restoreHeader(before: String, after: String, now: String) -> String {
        if NoteMerge.same(now, after) { return before }
        if NoteMerge.same(before, after) { return now }
        let old = Properties(before), agent = Properties(after), current = Properties(now)
        var entries = current.entries.compactMap { mine -> Properties.Entry? in
            guard let theirs = agent[mine.key] else { return mine }
            let was = old[mine.key]
            if NoteMerge.same(mine.text, theirs.text) { return was }
            guard let was, !NoteMerge.same(was.text, theirs.text), was.head == theirs.head, was.head == mine.head else { return mine }
            // A list all three wrote one item a line: item by item.
            return Properties.Entry(key: mine.key, text: restoreLines(before: was.text, after: theirs.text, now: mine.text))
        }
        for (index, was) in old.entries.enumerated() where current[was.key] == nil {
            // The agent left it alone, so it was the owner who took it out.
            if let theirs = agent[was.key], NoteMerge.same(theirs.text, was.text) { continue }
            let above = Set(old.entries[..<index].map(\.key))
            entries.insert(was, at: entries.lastIndex { above.contains($0.key) }.map { $0 + 1 } ?? 0)
        }
        if entries.isEmpty { return old.entries.isEmpty ? before : "" }
        let fences = now.isEmpty ? old : current
        return ([fences.open] + entries.map(\.text) + fences.close).joined(separator: "\n")
    }

    /// A frontmatter block as its fences and top-level properties.
    private struct Properties {
        struct Entry {
            /// The name, and which one it is when a name is there twice.
            let key: String
            /// Its line and the lines under it.
            var text: String

            var head: String { NoteMerge.lines(text)[0] }
        }

        var open = "---"
        /// The closing fence and what follows it on the split.
        var close: [String] = []
        var entries: [Entry] = []

        init(_ header: String) {
            let lines = NoteMerge.lines(header)
            guard lines.count > 1, let end = lines.lastIndex(where: { $0.hasPrefix("---") }), end > 0 else { return }
            open = lines[0]
            close = Array(lines[end...])
            var seen: [String: Int] = [:]
            for line in lines[1..<end] {
                let startsProperty = line.first.map { !" \t#-\r".contains($0) } ?? false
                if !startsProperty, let last = entries.indices.last {
                    entries[last].text += "\n" + line
                } else {
                    let name = startsProperty ? line.prefix { $0 != ":" }.trimmingCharacters(in: .whitespaces) : ""
                    seen[name, default: 0] += 1
                    entries.append(Entry(key: "\(name):\(seen[name]!)", text: line))
                }
            }
        }

        subscript(key: String) -> Entry? { entries.first { $0.key == key } }
    }
}
