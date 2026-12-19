import Foundation

/// What a block is in a Kore note, the one definition the iPhone and the Mac
/// editors share (Mario 2026-12-19: "Mac e iPhone si comportano diversi").
///
/// A block is a line and the deeper lines under it. Blank lines inside it
/// belong to it when deeper lines follow them, so a list item never leaves
/// a loose paragraph behind. A code fence, a GFM table and an X post's card
/// are atoms: one block, never split by a move, a drag or a selection.
/// Headings are one line; Move to note carries their section (`branch`).
///
/// Foundation only, no view or layout calls: text in, ranges out. The edits
/// built on these ranges are in `BlockOps`.
enum BlockModel {
    static let listPattern = #"^\s*([-*+]( \[[ xX]\])?|\d+\.) "#

    /// An indent's width: a tab is four spaces.
    static func width(_ indent: Substring) -> Int {
        indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    static func width(of line: String) -> Int { width(line.prefix { $0 == " " || $0 == "\t" }) }
    static func isItem(_ line: String) -> Bool { line.range(of: listPattern, options: .regularExpression) != nil }
    static func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    static func isHeading(_ line: String) -> Bool { line.range(of: #"^#{1,6} "#, options: .regularExpression) != nil }

    /// The line holding `caret`; an empty range at the end on the empty
    /// last line after a final newline (lineRange would give the line above).
    static func line(at caret: Int, in text: NSString) -> NSRange {
        if caret >= text.length, text.length == 0 || text.hasSuffix("\n") { return NSRange(location: text.length, length: 0) }
        return text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0))
    }

    // MARK: Atoms

    /// The note's code fences, opener to closer (an open one runs to the
    /// end), front matter skipped. The styler keeps them cached; pass that
    /// list as `fences` to skip the scan.
    static func fences(in text: NSString) -> [NSRange] { protectedRanges(text).fences }

    private static let notBlank = CharacterSet.whitespacesAndNewlines.inverted

    /// The frontmatter and the code fences, as the styler finds them: the
    /// parts of a note a drag or a block op never splits.
    static func protectedRanges(_ text: NSString) -> (frontmatter: NSRange?, fences: [NSRange]) {
        var frontmatter: NSRange?
        var fences: [NSRange] = []
        var fenceStart: Int?
        var location = 0
        var first = true
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            // Only a line that can be a fence is copied: most are prose, and
            // copying every line of a long note cost a frame per key.
            let lead = text.rangeOfCharacter(from: notBlank, options: [], range: line)
            let mark = lead.location == NSNotFound ? unichar(0) : text.character(at: lead.location)
            let trimmed = mark == 0x60 || mark == 0x2D ? text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if first, trimmed == "---" {
                // Up to the closing `---`.
                var next = NSMaxRange(line)
                while next < text.length {
                    let inner = text.lineRange(for: NSRange(location: next, length: 0))
                    next = NSMaxRange(inner)
                    if text.substring(with: inner).trimmingCharacters(in: .whitespacesAndNewlines) == "---" { break }
                }
                frontmatter = NSRange(location: 0, length: next)
                location = next
                first = false
                continue
            }
            first = false
            if trimmed.hasPrefix("```") {
                if let start = fenceStart {
                    fences.append(NSRange(location: start, length: NSMaxRange(line) - start))
                    fenceStart = nil
                } else {
                    fenceStart = line.location
                }
            }
            location = NSMaxRange(line)
        }
        if let start = fenceStart { fences.append(NSRange(location: start, length: text.length - start)) }
        return (frontmatter, fences)
    }

    /// The atom holding `line`: the code fence, the table or the X post card
    /// it is a line of; nil for any other line.
    static func atom(at line: NSRange, in text: NSString, fences: [NSRange]? = nil) -> NSRange? {
        guard text.length > 0, line.location < text.length else { return nil }
        if let fence = (fences ?? self.fences(in: text)).first(where: { NSLocationInRange(line.location, $0) }) { return fence }
        return EditorSyntax.table(text, line)?.block ?? EditorSyntax.xCard(text, line)?.item
    }

    // MARK: Blocks

    /// The block holding `line`: the atom it belongs to, else the line and
    /// the deeper lines under it (blank lines between them too, never a
    /// trailing one).
    static func block(at line: NSRange, in text: NSString, fences: [NSRange]? = nil) -> NSRange {
        let fences = fences ?? self.fences(in: text)
        if let atom = atom(at: line, in: text, fences: fences) { return atom }
        guard line.length > 0 else { return line }
        let first = text.substring(with: line)
        // A heading is its line; its section moves with Move to note (`branch`).
        if isHeading(first) { return line }
        let width = width(of: first)
        var end = NSMaxRange(line)
        var cursor = end
        while cursor < text.length {
            let next = text.lineRange(for: NSRange(location: cursor, length: 0))
            let t = text.substring(with: next)
            if isBlank(t) { cursor = NSMaxRange(next); continue }
            guard self.width(of: t) > width else { break }
            // A fence nested under the item comes whole, whatever its lines' indent.
            // (Never less than the line: a stale fence must not stall the walk.)
            let whole = fences.first { $0.location == next.location }.map { NSUnionRange($0, next) } ?? next
            end = NSMaxRange(whole)
            cursor = end
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// The block's first line: where an atom starts, else the line itself.
    static func head(of line: NSRange, in text: NSString, fences: [NSRange]? = nil) -> NSRange {
        guard let atom = atom(at: line, in: text, fences: fences) else { return line }
        return text.lineRange(for: NSRange(location: atom.location, length: 0))
    }

    /// The sibling block above or below the one on `line`, if any: the
    /// closest block at the same depth and of the same kind (list item or
    /// not), so an item never leaves its list. Atoms are passed whole. A
    /// shallower line or a different kind ends the run. Across a blank line
    /// any top-level block steps over the one next to it, as on Tauri
    /// (block-move.ts), where the swap leaves both apart from what is around
    /// them (`standApart`).
    static func sibling(of line: NSRange, up: Bool, in text: NSString, fences: [NSRange]? = nil) -> NSRange? {
        let fences = fences ?? self.fences(in: text)
        let start = head(of: line, in: text, fences: fences)
        guard start.length > 0 else { return nil }
        let mine = text.substring(with: start)
        let width = width(of: mine)
        let list = isItem(mine)
        // nil: keep walking (a child of the sibling); true/false: found or stop.
        let matches = { (t: String) -> Bool? in
            let w = self.width(of: t)
            if w > width { return nil }
            return w == width && isItem(t) == list
        }
        if up {
            var cursor = start.location
            var crossedBlank = false
            while cursor > 0 {
                var prev = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
                let prevText = text.substring(with: prev)
                if isBlank(prevText) {
                    crossedBlank = true
                    cursor = prev.location
                    continue
                }
                // An atom above is passed whole and judged by its first line.
                if let atom = atom(at: prev, in: text, fences: fences), atom.location <= prev.location {
                    prev = text.lineRange(for: NSRange(location: atom.location, length: 0))
                }
                cursor = prev.location
                let head = text.substring(with: prev)
                guard let found = matches(head) else { continue }
                let above = trimmed(NSRange(location: prev.location, length: start.location - prev.location), in: text)
                guard crossedBlank, !(list && isItem(head)) else { return found ? above : nil }
                return standApart(above, block(at: start, in: text, fences: fences), in: text) ? above : nil
            }
            return nil
        }
        let whole = block(at: start, in: text, fences: fences)
        var cursor = NSMaxRange(whole)
        while cursor < text.length {
            let next = text.lineRange(for: NSRange(location: cursor, length: 0))
            let t = text.substring(with: next)
            if isBlank(t) {
                cursor = NSMaxRange(next)
                continue
            }
            let below = block(at: next, in: text, fences: fences)
            guard next.location > NSMaxRange(whole), !(list && isItem(t)) else { return matches(t) == true ? below : nil }
            return standApart(whole, below, in: text) ? below : nil
        }
        return nil
    }

    /// Whether two blocks with a blank line between them can trade places:
    /// both at the margin, under the frontmatter and the title, and with a
    /// blank line (or a heading above, or the note's edge) around the pair,
    /// so neither runs into a neighbour's paragraph, list or table. An item
    /// of a loose list stays in it, and nothing lands between two of them.
    private static func standApart(_ first: NSRange, _ second: NSRange, in text: NSString) -> Bool {
        let line = { (at: Int) in text.substring(with: text.lineRange(for: NSRange(location: at, length: 0))) }
        let top = line(first.location)
        guard width(of: top) == 0, width(of: line(second.location)) == 0 else { return false }
        let body = text.hasPrefix("---") ? protectedRanges(text).frontmatter.map(NSMaxRange) ?? 0 : 0
        guard first.location >= body else { return false }
        if isHeading(top), isBlank(text.substring(with: NSRange(location: body, length: first.location - body))) { return false }
        if first.location > body {
            let above = line(first.location - 1)
            guard isBlank(above) || isHeading(above) else { return false }
        }
        guard NSMaxRange(second) >= text.length || isBlank(line(NSMaxRange(second))) else { return false }
        if isItem(top) {
            let above = text.rangeOfCharacter(from: notBlank, options: .backwards, range: NSRange(location: body, length: first.location - body))
            if above.location != NSNotFound, isItem(line(above.location)) || width(of: line(above.location)) > 0 { return false }
        }
        if isItem(line(second.location)) {
            let end = NSMaxRange(second)
            let below = text.rangeOfCharacter(from: notBlank, range: NSRange(location: end, length: text.length - end))
            if below.location != NSNotFound, isItem(line(below.location)) { return false }
        }
        return true
    }

    /// Whether the list item on `line` can nest one step deeper: it needs an
    /// item above it at the same depth or deeper, as Tauri's sink-list-item.
    static func canIndent(_ line: NSRange, in text: NSString) -> Bool {
        let lineText = text.substring(with: line)
        guard isItem(lineText), line.location > 0 else { return false }
        let width = width(of: lineText)
        var cursor = line.location
        while cursor > 0 {
            let prev = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
            let t = text.substring(with: prev)
            cursor = prev.location
            if isBlank(t) { continue }
            return isItem(t) && self.width(of: t) >= width
        }
        return false
    }

    /// `range` without the blank lines it ends with.
    static func trimmed(_ range: NSRange, in text: NSString) -> NSRange {
        var end = NSMaxRange(range)
        while end > range.location {
            let last = text.lineRange(for: NSRange(location: end - 1, length: 0))
            guard last.location >= range.location, isBlank(text.substring(with: last)) else { break }
            end = last.location
        }
        return NSRange(location: range.location, length: end - range.location)
    }

    /// What Move to note carries from `line` (move-branch.ts): a heading
    /// with its whole section (up to the next heading as high or higher),
    /// else the block.
    static func branch(at line: NSRange, in text: NSString, fences: [NSRange]? = nil) -> NSRange {
        let head = text.substring(with: line)
        guard let hashes = head.range(of: #"^#{1,6}(?= )"#, options: .regularExpression) else { return block(at: line, in: text, fences: fences) }
        let level = head[hashes].count
        let fences = fences ?? self.fences(in: text)
        var end = NSMaxRange(line)
        while end < text.length {
            let next = text.lineRange(for: NSRange(location: end, length: 0))
            // A `#` line inside a code fence is code, not a heading.
            if let fence = fences.first(where: { $0.location == next.location }) { end = max(NSMaxRange(fence), NSMaxRange(next)); continue }
            let t = text.substring(with: next)
            if let h = t.range(of: #"^#{1,6}(?= )"#, options: .regularExpression), t[h].count <= level { break }
            end = NSMaxRange(next)
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// The lines a zoom into the block at `location` shows: a heading's
    /// section, else the block (an item with everything nested under it).
    static func zoomRange(in text: NSString, at location: Int, fences: [NSRange]? = nil) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        return branch(at: head(of: line, in: text, fences: fences), in: text, fences: fences)
    }

    /// For text held as lines: the end (exclusive) of the block starting at
    /// line `i`, its deeper lines and the blank lines between them, never a
    /// trailing blank. The same rule as `block(at:in:)`, for callers that
    /// read a note line by line (backlink context, block embeds).
    static func subtreeEnd(_ lines: [String], _ i: Int) -> Int {
        guard i < lines.count, !isHeading(lines[i]) else { return min(i + 1, lines.count) }
        let base = width(of: lines[i])
        var end = i + 1, j = end
        while j < lines.count, isBlank(lines[j]) || width(of: lines[j]) > base {
            if !isBlank(lines[j]) { end = j + 1 }
            j += 1
        }
        return end
    }
}
