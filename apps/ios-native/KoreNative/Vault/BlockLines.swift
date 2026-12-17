import Foundation

/// A note's blocks as lines of Markdown, for moving them (meowdown's
/// `Alt-ArrowUp` / `Alt-ArrowDown`, "Move the block or list item up/down")
/// and keeping numbered lists counted after a move. A block is a line and
/// the deeper lines under it; it swaps only with a sibling: the closest line
/// above or below at the same depth and of the same kind (list item or not),
/// so an item never leaves its list. Text in, edits out: the editor applies
/// them as one typed change.
enum BlockLines {
    static let listPattern = #"^\s*([-*+]( \[[ xX]\])?|\d+\.) "#

    /// An indent's width: a tab is four spaces.
    static func width(_ indent: Substring) -> Int {
        indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func width(of line: String) -> Int { width(line.prefix { $0 == " " || $0 == "\t" }) }
    private static func isItem(_ line: String) -> Bool { line.range(of: listPattern, options: .regularExpression) != nil }
    private static func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The line holding `caret`; an empty range at the end on the empty
    /// last line after a final newline (lineRange would give the line above).
    static func line(at caret: Int, in text: NSString) -> NSRange {
        if caret >= text.length, text.length == 0 || text.hasSuffix("\n") { return NSRange(location: text.length, length: 0) }
        return text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0))
    }

    /// The block starting on `line`: it and the deeper lines under it.
    static func block(at line: NSRange, in text: NSString) -> NSRange {
        let width = width(of: text.substring(with: line))
        var end = NSMaxRange(line)
        while end < text.length {
            let next = text.lineRange(for: NSRange(location: end, length: 0))
            let t = text.substring(with: next)
            guard !isBlank(t), self.width(of: t) > width else { break }
            end = NSMaxRange(next)
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// The sibling block above or below the one on `line`, if any. A blank
    /// line, a shallower line or a different kind ends the run.
    static func sibling(of line: NSRange, up: Bool, in text: NSString) -> NSRange? {
        let mine = text.substring(with: line)
        let width = width(of: mine)
        let list = isItem(mine)
        // nil: keep walking (a child of the sibling); true/false: found or stop.
        let matches = { (t: String) -> Bool? in
            if isBlank(t) { return false }
            let w = self.width(of: t)
            if w > width { return nil }
            return w == width && isItem(t) == list
        }
        if up {
            var cursor = line.location
            while cursor > 0 {
                let prev = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
                cursor = prev.location
                guard let found = matches(text.substring(with: prev)) else { continue }
                return found ? NSRange(location: prev.location, length: line.location - prev.location) : nil
            }
            return nil
        }
        let start = NSMaxRange(block(at: line, in: text))
        guard start < text.length else { return nil }
        let next = text.lineRange(for: NSRange(location: start, length: 0))
        return matches(text.substring(with: next)) == true ? block(at: next, in: text) : nil
    }

    /// Whether the block at `caret` has a sibling to swap with that way.
    static func canMove(at caret: Int, up: Bool, in text: NSString) -> Bool {
        let line = line(at: caret, in: text)
        return line.length > 0 && sibling(of: line, up: up, in: text) != nil
    }

    struct Move {
        /// The two blocks' span, and what replaces it.
        let range: NSRange
        let replacement: String
        /// Where the caret goes: the same spot in the moved block.
        let caret: Int
        /// A numbered list's first number, kept through the move (`renumbered`).
        let firstNumber: Int?
    }

    /// The block at `caret` swapped with its sibling above or below.
    static func move(at caret: Int, up: Bool, in text: NSString) -> Move? {
        let line = line(at: caret, in: text)
        guard line.length > 0, let sibling = sibling(of: line, up: up, in: text) else { return nil }
        let mine = block(at: line, in: text)
        let whole = NSUnionRange(sibling, mine)
        // A numbered list keeps its first number; the items count on by position.
        let span = text.substring(with: whole)
        let first = span.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression)
            .flatMap { Int(span[$0].trimmingCharacters(in: .whitespaces)) }
        var a = text.substring(with: up ? sibling : mine)
        var b = text.substring(with: up ? mine : sibling)
        // The last line of the note may have no newline.
        if !b.hasSuffix("\n") { b += "\n"; a = a.hasSuffix("\n") ? String(a.dropLast()) : a }
        let start = up ? sibling.location : whole.location + (b as NSString).length
        return Move(range: whole, replacement: b + a, caret: start + caret - mine.location, firstNumber: first)
    }

    /// The block at `block` taken out and put back at the line starting at
    /// `target` (a block drag): nil when `target` is inside the block or
    /// leaves it where it is. The caret lands at the block's new start.
    static func relocate(_ block: NSRange, to target: Int, in text: NSString) -> Move? {
        guard target < block.location || target > NSMaxRange(block) else { return nil }
        let whole = NSUnionRange(block, NSRange(location: target, length: 0))
        // Work with every line ending in a newline; a note without a final
        // one gets it back off at the end.
        let lastOpen = NSMaxRange(whole) == text.length && !text.hasSuffix("\n")
        let span = (text.substring(with: whole) + (lastOpen ? "\n" : "")) as NSString
        let inner = NSRange(location: block.location - whole.location,
                            length: block.length + (lastOpen && NSMaxRange(block) == text.length ? 1 : 0))
        let moved = span.substring(with: inner)
        let rest = span.replacingCharacters(in: inner, with: "") as NSString
        let at = target < block.location ? 0 : rest.length
        var out = rest.replacingCharacters(in: NSRange(location: at, length: 0), with: moved)
        if lastOpen { out.removeLast() }
        return Move(range: whole, replacement: out, caret: whole.location + at, firstNumber: nil)
    }

    /// What Move to note carries from `line` (move-branch.ts): a heading
    /// with its whole section (up to the next heading as high or higher),
    /// else the block.
    static func branch(at line: NSRange, in text: NSString) -> NSRange {
        let head = text.substring(with: line)
        guard let hashes = head.range(of: #"^#{1,6}(?= )"#, options: .regularExpression) else { return block(at: line, in: text) }
        let level = head[hashes].count
        var end = NSMaxRange(line)
        while end < text.length {
            let next = text.lineRange(for: NSRange(location: end, length: 0))
            let t = text.substring(with: next)
            if let h = t.range(of: #"^#{1,6}(?= )"#, options: .regularExpression), t[h].count <= level { break }
            end = NSMaxRange(next)
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// The span deleting `block` removes: on the note's last block, which has
    /// no newline of its own, the newline before it too, so no empty line stays.
    static func removal(of block: NSRange, in text: NSString) -> NSRange {
        guard NSMaxRange(block) == text.length, block.location > 0, !text.substring(with: block).hasSuffix("\n") else { return block }
        return NSRange(location: block.location - 1, length: block.length + 1)
    }

    /// Where a copy of `block` goes (right after it) and the text to insert.
    static func duplicate(_ block: NSRange, in text: NSString) -> (at: Int, text: String) {
        let copy = text.substring(with: block)
        return copy.hasSuffix("\n") ? (NSMaxRange(block), copy) : (NSMaxRange(block), "\n" + copy)
    }

    /// A line's marker (`# `, `- [ ] `, `- `, `1. `, `> `) after its indent.
    static let markerPattern = #"^(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> ?)"#

    /// The edit that gives `line` the marker `prefix` in place of the one it
    /// had, keeping its text; a list keeps its depth, a heading, quote or
    /// paragraph (`keepIndent` false) moves to the margin. Turn into, and
    /// the slash menu's block kinds.
    static func retyped(_ line: NSRange, prefix: String, keepIndent: Bool = true, in text: NSString) -> (range: NSRange, replacement: String) {
        var lineText = line.length > 0 ? text.substring(with: line) : ""
        if lineText.hasSuffix("\n") { lineText.removeLast() }
        let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
        let rest = lineText.dropFirst(indent.count)
        let marker = rest.range(of: markerPattern, options: .regularExpression).map { (String(rest[$0]) as NSString).length } ?? 0
        let range = NSRange(location: line.location, length: (indent as NSString).length + marker)
        return (range, (keepIndent ? indent : "") + prefix)
    }

    /// The edit that turns `block` into a code block: its lines, markers
    /// and depth gone, inside a ``` fence.
    static func fenced(_ block: NSRange, in text: NSString) -> (range: NSRange, replacement: String) {
        var body = text.substring(with: block)
        let newline = body.hasSuffix("\n")
        if newline { body.removeLast() }
        let lines = body.components(separatedBy: "\n").map { line -> String in
            let rest = line.drop { $0 == " " || $0 == "\t" }
            return rest.range(of: markerPattern, options: .regularExpression).map { String(rest[$0.upperBound...]) } ?? String(rest)
        }
        return (block, "```\n" + lines.joined(separator: "\n") + "\n```" + (newline ? "\n" : ""))
    }

    /// Numbered items count by position, as Tauri's ordered lists do: each
    /// depth of the list around `location` counts up from its first item's
    /// number (a nested list from 1). `start` keeps a top-level list's first
    /// number from before a move. The edits run in text order; apply them
    /// last to first.
    static func renumbered(around location: Int, in text: NSString, start: Int? = nil) -> [(range: NSRange, number: String)] {
        guard text.length > 0 else { return [] }
        let isNested = { (t: String) in !isBlank(t) && (t.first == " " || t.first == "\t") }
        let inList = { (t: String) in isItem(t) || isNested(t) }
        var first = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        if !inList(text.substring(with: first)) {
            guard first.location > 0 else { return [] }
            first = text.lineRange(for: NSRange(location: first.location - 1, length: 0))
            guard inList(text.substring(with: first)) else { return [] }
        }
        while first.location > 0 {
            let prev = text.lineRange(for: NSRange(location: first.location - 1, length: 0))
            guard inList(text.substring(with: prev)) else { break }
            first = prev
        }
        var lines: [NSRange] = []
        var cursor = first.location
        while cursor < text.length {
            let l = text.lineRange(for: NSRange(location: cursor, length: 0))
            guard inList(text.substring(with: l)) else { break }
            lines.append(l)
            cursor = NSMaxRange(l)
        }
        let top = lines.map { width(of: text.substring(with: $0)) }.min() ?? 0
        var counters: [Int: Int] = [:]
        var edits: [(range: NSRange, number: String)] = []
        for l in lines {
            let t = text.substring(with: l)
            let width = width(of: t)
            counters = counters.filter { $0.key <= width }
            guard let m = t.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression) else {
                if isItem(t) { counters[width] = nil }
                continue
            }
            let digits = t[m].drop { $0 == " " || $0 == "\t" }
            let own = Int(digits) ?? 1
            let n = counters[width] ?? (width == top ? (start ?? own) : 1)
            counters[width] = n + 1
            if n != own {
                let indent = (String(t[m].prefix { $0 == " " || $0 == "\t" }) as NSString).length
                edits.append((NSRange(location: l.location + indent, length: (String(digits) as NSString).length), "\(n)"))
            }
        }
        return edits
    }
}
