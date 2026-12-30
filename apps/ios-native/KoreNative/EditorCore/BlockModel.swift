import Foundation

/// What a block is in a Kore note, the one definition the iPhone and the Mac
/// editors share (Mario 2026-12-19: "Mac e iPhone si comportano diversi").
///
/// A block is a line and the deeper lines under it. Blank lines inside it
/// belong to it when deeper lines follow them, so a list item never leaves
/// a loose paragraph behind. A code fence, a GFM table and an X post's card
/// are atoms: one block, never split by a move, a drag or a selection. A
/// callout is one block too (`whole`).
/// Headings are one line; Move to note carries their section (`branch`).
///
/// Foundation only, no view or layout calls: text in, ranges out. The edits
/// built on these ranges are in `BlockOps`.
enum BlockModel {
    static let listPattern = #"^\s*([-*+]( \#(TaskMarks.box))?|\d+\.) "#

    /// An indent's width: a tab is four spaces.
    static func width(_ indent: Substring) -> Int {
        indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    static func width(of line: String) -> Int { width(line.prefix { $0 == " " || $0 == "\t" }) }

    /// The indent's width of the line at `line`, nil when it is blank: what a
    /// walk over many lines asks, without copying each.
    static func width(ofLine line: NSRange, in text: NSString) -> Int? {
        var width = 0
        for at in line.location..<NSMaxRange(line) {
            switch text.character(at: at) {
            case 32: width += 1
            case 9: width += 4
            case 10, 13: return nil
            case 33...126: return width
            // Rare first characters (a no-break space, a letter with an accent).
            default: return isBlank(text.substring(with: line)) ? nil : width
            }
        }
        return nil
    }

    static func isItem(_ line: String) -> Bool { line.range(of: listPattern, options: .regularExpression) != nil }
    static func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// What a title starts with: one to six `#`, then a space, a tab or the
    /// space that Option types.
    static let headingMarks = "#{1,6}[ \\t\u{A0}]"

    /// Whether `line` starts as a title. Set in under no item it is plain text
    /// all the same: `NoteLine` tells.
    static func isHeading(_ line: String) -> Bool { line.range(of: "^[ \\t]*" + headingMarks, options: .regularExpression) != nil }

    /// 1 to 6 when `words` start with a title's marks.
    static func headingLevel(_ words: String) -> Int? {
        words.range(of: "^" + headingMarks, options: .regularExpression).map { words[$0].utf16.count - 1 }
    }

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

    /// The note's properties, both `---` lines included; it reads no further.
    /// Nil when no line closes them: that note only opens with a divider.
    static func frontmatter(_ text: NSString) -> NSRange? {
        let isMark = { (line: NSRange) in text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) == "---" }
        guard text.length > 0 else { return nil }
        let first = text.lineRange(for: NSRange(location: 0, length: 0))
        guard isMark(first) else { return nil }
        var end = NSMaxRange(first)
        while end < text.length {
            let line = text.lineRange(for: NSRange(location: end, length: 0))
            end = NSMaxRange(line)
            if isMark(line) { return NSRange(location: 0, length: end) }
        }
        return nil
    }

    /// The properties are not drawn, so no key may reach into them: broken,
    /// they show as raw YAML. The edit a key makes instead of `range` and
    /// `typed`: it starts at `start`, where the text starts under them, and
    /// words typed after a closing `---` that ends the file go on their own
    /// line. Nil when the edit is fine as it is.
    static func keepingProperties(_ range: NSRange, _ typed: String, in text: NSString, start: Int) -> (range: NSRange, typed: String)? {
        guard start > 0, start <= text.length else { return nil }
        let from = max(range.location, start), end = max(NSMaxRange(range), start)
        let needsNewline = text.character(at: start - 1) != 10 && !typed.isEmpty && !typed.hasPrefix("\n")
        guard from != range.location || needsNewline else { return nil }
        return (NSRange(location: from, length: end - from), needsNewline ? "\n" + typed : typed)
    }

    /// The frontmatter and the code fences, as the styler finds them: the
    /// parts of a note a drag or a block op never splits.
    static func protectedRanges(_ text: NSString) -> (frontmatter: NSRange?, fences: [NSRange]) {
        let frontmatter = frontmatter(text)
        return (frontmatter, fences(in: text, after: frontmatter))
    }

    /// `protected` in one list: where text is read as it is written.
    static func verbatim(_ protected: (frontmatter: NSRange?, fences: [NSRange])) -> [NSRange] {
        [protected.frontmatter].compactMap { $0 } + protected.fences
    }

    /// The code blocks under the properties: each ends with the mark it opens
    /// with, or with the note. A key asks this more than once, so the characters are
    /// read in one go, and only a line that starts with a mark is looked at.
    static func fences(in text: NSString, after frontmatter: NSRange?) -> [NSRange] {
        let start = frontmatter.map(NSMaxRange) ?? 0, count = text.length - start
        guard count > 0 else { return [] }
        let characters = [unichar](unsafeUninitializedCapacity: count) { buffer, filled in
            text.getCharacters(buffer.baseAddress!, range: NSRange(location: start, length: count))
            filled = count
        }
        var fences: [NSRange] = []
        var open: (start: Int, mark: unichar)?
        var at = 0, isLead = true
        while at < count {
            let character = characters[at]
            at += 1
            switch character {
            case 10, 13, 0x85, 0x2028, 0x2029: isLead = true
            case 32, 9: break
            case 96, 126:
                guard isLead, at + 1 < count, characters[at] == character, characters[at + 1] == character else { isLead = false; continue }
                let line = text.lineRange(for: NSRange(location: start + at, length: 0))
                at = NSMaxRange(line) - start
                if let block = open {
                    guard block.mark == character else { continue }
                    fences.append(NSRange(location: block.start, length: NSMaxRange(line) - block.start))
                    open = nil
                } else {
                    open = (line.location, character)
                }
            default: isLead = false
            }
        }
        if let open { fences.append(NSRange(location: open.start, length: text.length - open.start)) }
        return fences
    }

    private static let fenceMarks = ["```", "~~~"]

    /// The mark that opens or closes a code block on `line`, if one does.
    static func fenceMark(_ line: String) -> String? {
        let words = line.drop { $0 == " " || $0 == "\t" }
        return fenceMarks.first { words.hasPrefix($0) }
    }

    /// The parts of a line that opens or closes a code block, its mark as long
    /// as it is written; nil for any other line.
    static func fenceLine(_ line: String) -> (indent: String, mark: String, language: String)? {
        guard let first = fenceMark(line)?.first else { return nil }
        let indent = line.prefix { $0 != first }, mark = line.dropFirst(indent.count).prefix { $0 == first }
        return (String(indent), String(mark), line.dropFirst(indent.count + mark.count).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Whether `fence` ends with its closing line; one still open runs to the note's end.
    static func isClosed(_ fence: NSRange, in text: NSString) -> Bool {
        guard fence.length > 0 else { return false }
        let first = text.lineRange(for: NSRange(location: fence.location, length: 0))
        let last = text.lineRange(for: NSRange(location: NSMaxRange(fence) - 1, length: 0))
        guard last.location > first.location, NSMaxRange(last) == NSMaxRange(fence), let mark = fenceMark(text.substring(with: first)) else { return false }
        return fenceMark(text.substring(with: last)) == mark
    }

    /// Whether `line` opens a code block nobody closed: one that runs to the
    /// note's end, or one just typed, which took the mark that opens the block
    /// under it. A language on that mark tells, as no closing mark has one. So
    /// does a mark left over at the note's end, with an empty line under `line`
    /// or over the mark it took, where a block of code has its first and last lines.
    static func opensUnclosed(_ line: NSRange, in text: NSString) -> Bool {
        let fences = fences(in: text)
        guard let fence = fences.first(where: { $0.location == line.location }), let last = fences.last else { return false }
        guard isClosed(fence, in: text) else { return true }
        let taken = text.lineRange(for: NSRange(location: NSMaxRange(fence) - 1, length: 0))
        if fenceLine(text.substring(with: taken))?.language.isEmpty == false { return true }
        guard !isClosed(last, in: text) else { return false }
        return [NSMaxRange(line), taken.location - 1].contains { isBlank(text.substring(with: text.lineRange(for: NSRange(location: $0, length: 0)))) }
    }

    /// Whether `line` is one of `fence`'s, the empty last line of a note whose
    /// last block is still open included.
    static func holds(_ fence: NSRange, _ line: NSRange, in text: NSString) -> Bool {
        NSLocationInRange(line.location, fence) || line.location == text.length && NSMaxRange(fence) == text.length && !isClosed(fence, in: text)
    }

    /// The atom holding `line`: the code fence, the table or the X post card
    /// it is a line of; nil for any other line.
    static func atom(at line: NSRange, in text: NSString, fences: [NSRange]? = nil, walks: LazyWalks? = nil) -> NSRange? {
        guard text.length > 0, line.location < text.length else { return nil }
        if let fence = (fences ?? self.fences(in: text)).first(where: { NSLocationInRange(line.location, $0) }) { return fence }
        return EditorSyntax.table(text, line, walks: walks)?.block ?? EditorSyntax.xCard(text, line, walks: walks)?.item
    }

    /// The block of several lines level with each other that `line` is any
    /// line of: an atom, or a callout. A callout can still turn into other
    /// kinds (`BlockOps.turned`); an atom never does.
    static func whole(at line: NSRange, in text: NSString, fences: [NSRange]? = nil, walks: LazyWalks? = nil) -> NSRange? {
        atom(at: line, in: text, fences: fences, walks: walks) ?? EditorSyntax.callout(text, line)?.block
    }

    // MARK: Blocks

    /// The block holding `line`: the atom or callout it belongs to, else the line and
    /// the deeper lines under it (blank lines between them too, never a
    /// trailing one). With `walks`, many lines of one text look up to the post
    /// they may be in once.
    static func block(at line: NSRange, in text: NSString, fences: [NSRange]? = nil, walks: LazyWalks? = nil) -> NSRange {
        let fences = fences ?? self.fences(in: text)
        return whole(at: line, in: text, fences: fences, walks: walks) ?? withDeeper(line, in: text, fences: fences)
    }

    /// `line`, in no atom or callout, and the deeper lines under it.
    static func withDeeper(_ line: NSRange, in text: NSString, fences: [NSRange]) -> NSRange {
        guard line.length > 0 else { return line }
        let first = text.substring(with: line)
        // A heading is its line; its section moves with Move to note (`branch`).
        if isHeading(first) { return line }
        let width = width(of: first)
        var end = NSMaxRange(line)
        var cursor = end
        while cursor < text.length {
            let next = text.lineRange(for: NSRange(location: cursor, length: 0))
            guard let indent = self.width(ofLine: next, in: text) else { cursor = NSMaxRange(next); continue }
            guard indent > width else { break }
            // A fence nested under the item comes whole, whatever its lines' indent.
            // (Never less than the line: a stale fence must not stall the walk.)
            let whole = fences.first { $0.location == next.location }.map { NSUnionRange($0, next) } ?? next
            end = NSMaxRange(whole)
            cursor = end
        }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// `blocks` without those another one holds, top to bottom: one inside
    /// another is that block's, one card and one count.
    static func outermost(_ blocks: [NSRange]) -> [NSRange] {
        var kept: [NSRange] = []
        for block in blocks.sorted(by: { ($0.location, $1.length) < ($1.location, $0.length) }) {
            if let last = kept.last, block.location == last.location || NSLocationInRange(block.location, last) { continue }
            kept.append(block)
        }
        return kept
    }

    /// The blocks `range` covers, top to bottom, each as `block` reads the
    /// line it starts on. A line that is nobody's (`block` gives nil: a blank
    /// line, the title) is passed over, never the end of the walk.
    static func blocks(in range: NSRange, of text: NSString, block: (_ line: NSRange) -> NSRange?) -> [NSRange] {
        var blocks: [NSRange] = []
        var at = range.location
        while at < min(NSMaxRange(range), text.length) {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            let found = block(line).flatMap { NSMaxRange($0) > at ? $0 : nil }
            if let found { blocks.append(found) }
            at = NSMaxRange(found ?? line)
        }
        return blocks
    }

    /// The block each line starts, for `blocks` and for a move: nil for an empty
    /// line, and for the title and the properties, which nothing passes. The
    /// lines of a quote are one, but where `picked` has only some of them.
    static func reader(of text: NSString, fences: [NSRange], picked: [NSRange] = []) -> (_ line: NSRange) -> NSRange? {
        let first = firstBlock(in: text), walks = LazyWalks()
        return { line in
            guard line.location >= first, !isBlank(text.substring(with: line)) else { return nil }
            if let atom = atom(at: line, in: text, fences: fences, walks: walks) { return atom }
            if let quote = EditorSyntax.quote(text, line),
               !picked.contains(where: { NSLocationInRange($0.location, quote) && NSUnionRange($0, quote) != $0 }) { return quote }
            return block(at: line, in: text, fences: fences, walks: walks)
        }
    }

    /// The block's first line: where an atom or a callout starts, else the line itself.
    static func head(of line: NSRange, in text: NSString, fences: [NSRange]? = nil) -> NSRange {
        guard let whole = whole(at: line, in: text, fences: fences) else { return line }
        return text.lineRange(for: NSRange(location: whole.location, length: 0))
    }

    /// The sibling block above or below the one on `line`, if any: the
    /// closest block at the same depth and of the same kind (list item or
    /// not), so an item never leaves its list. Atoms are passed whole. A
    /// shallower line or a different kind ends the run. Across a blank line
    /// any top-level block steps over the one next to it, as on Tauri
    /// (block-move.ts), where the swap leaves both apart from what is around
    /// them (`standApart`). The properties and the title are nobody's sibling.
    static func sibling(of line: NSRange, up: Bool, in text: NSString, fences: [NSRange]? = nil) -> NSRange? {
        let fences = fences ?? self.fences(in: text)
        let start = head(of: line, in: text, fences: fences), top = firstBlock(in: text)
        guard start.length > 0, start.location >= top else { return nil }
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
            while cursor > top {
                var prev = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
                let prevText = text.substring(with: prev)
                if isBlank(prevText) {
                    crossedBlank = true
                    cursor = prev.location
                    continue
                }
                // An atom or a callout above is passed whole and judged by its first line.
                if let whole = whole(at: prev, in: text, fences: fences), whole.location <= prev.location {
                    prev = text.lineRange(for: NSRange(location: whole.location, length: 0))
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

    /// Where the blocks that trade places start: under the properties and the
    /// note's `# ` title, which stay on top whatever moves.
    static func firstBlock(in text: NSString) -> Int {
        let body = frontmatter(text).map(NSMaxRange) ?? 0
        let words = text.rangeOfCharacter(from: notBlank, range: NSRange(location: body, length: text.length - body))
        guard words.location != NSNotFound else { return body }
        let line = text.lineRange(for: NSRange(location: words.location, length: 0))
        return text.substring(with: line).hasPrefix("# ") ? NSMaxRange(line) : body
    }

    /// Whether two blocks with a blank line between them can trade places:
    /// both at the margin, not over the note's first heading, and with a
    /// blank line (or a heading above, or the note's edge) around the pair,
    /// so neither runs into a neighbour's paragraph, list or table. An item
    /// of a loose list stays in it, and nothing lands between two of them.
    private static func standApart(_ first: NSRange, _ second: NSRange, in text: NSString) -> Bool {
        let line = { (at: Int) in text.substring(with: text.lineRange(for: NSRange(location: at, length: 0))) }
        let top = line(first.location)
        guard width(of: top) == 0, width(of: line(second.location)) == 0 else { return false }
        let body = frontmatter(text).map(NSMaxRange) ?? 0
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

    /// The note's own indent step: a tab when its lists nest with tabs
    /// (Obsidian), four spaces when its items are set in by four under their
    /// parents, else two spaces, what Kore's editor writes. How far in an item
    /// with no parent stands says nothing: it may have come in twice.
    static func indentUnit(_ text: NSString) -> String {
        let has = { (pattern: String) in text.range(of: pattern, options: .regularExpression).location != NSNotFound }
        if has(#"(^|\n)\t+([-*+]|\d+\.) "#) { return "\t" }
        return has(child(setIn: 4)) && !has(child(setIn: 2)) ? "    " : "  "
    }

    /// An item, lines under it that are none, and an item `spaces` deeper.
    private static func child(setIn spaces: Int) -> String {
        let item = #"(?:[-*+]|\d+\.) "#
        return #"(?:^|\n)( *)"# + item + #"[^\n]*+(?:\n(?![ \t]*"# + item + #")(?:\1[ \t][^\n]*+|[ \t]*(?=\n|$)))*+\n\1 {"# + "\(spaces)}" + item
    }

    /// The list item the words on `line`, set in, are under: the first less
    /// indented line above, and so on up, reaches it. Nil for code or words set
    /// in on their own. `walks` keeps each answer for the lines below.
    static func item(over line: NSRange, in text: NSString, walks: LazyWalks = LazyWalks()) -> NSRange? {
        var width = width(of: text.substring(with: line)), cursor = line.location
        var item: NSRange?
        while cursor > 0, width > 0 {
            let above = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
            let words = text.substring(with: above), inset = self.width(of: words)
            cursor = above.location
            if isBlank(words) || inset > width { continue }
            if inset == width {
                guard let known = walks.itemOver[above.location] else { continue }
                item = known
                break
            }
            if isItem(words) { item = above; break }
            width = inset
        }
        walks.itemOver[line.location] = .some(item)
        return item
    }

    /// Whether the list item on `line` can nest one step deeper: it needs an
    /// item above it at the same depth or deeper, as Tauri's sink-list-item.
    /// What is set in under that item, its text or its code, is part of it.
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
            if isItem(t) { return self.width(of: t) >= width }
            if self.width(of: t) <= width { return false }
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
        let head = NoteLine(line, in: text), fences = fences ?? self.fences(in: text)
        guard head.isTitle else { return block(at: line, in: text, fences: fences) }
        let below = NoteHeading.lines(from: NSMaxRange(line), in: text, fences: fences).lazy.filter(\.isTitle)
        let end = sectionEnd(of: head, before: below, in: text, fences: fences)
        return NSRange(location: line.location, length: end - line.location)
    }

    /// Where the section of `head` ends: at the first of `titles`, those below
    /// it, that is as high or higher and as far in. One under an item ends
    /// with that item, and ends no section outside it.
    static func sectionEnd(of head: NoteLine, before titles: some Sequence<NoteLine>, in text: NSString, fences: [NSRange]) -> Int {
        let inset = width(ofLine: head.range, in: text)
        let holder = inset == 0 ? nil : item(over: head.range, in: text)
        let end = holder.map { NSMaxRange(withDeeper($0, in: text, fences: fences)) } ?? text.length
        let next = titles.lazy.prefix { $0.range.location < end }
            .first { $0.level ?? 7 <= head.level ?? 7 && width(ofLine: $0.range, in: text) == inset }
        return next?.range.location ?? end
    }

    /// The lines a zoom into the block at `location` shows: a heading's
    /// section, else the block (an item with everything nested under it).
    static func zoomRange(in text: NSString, at location: Int, fences: [NSRange]? = nil) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        return branch(at: head(of: line, in: text, fences: fences), in: text, fences: fences)
    }

    /// The list items that have lines under them, each with those lines
    /// (`block(at:)` less its first line): what folds when a bullet folds.
    /// One pass over the note; front matter and code fences are skipped as
    /// heads, and a fence under an item is one of its lines whatever its
    /// indent. An X post's card is an atom and never folds.
    static func parentItems(in text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange])? = nil) -> [(line: NSRange, children: NSRange)] {
        let protected = protected ?? protectedRanges(text)
        var out: [(line: NSRange, children: NSRange)] = []
        // Open items, outermost first, and where the last line under each ends.
        var open: [(line: NSRange, width: Int, end: Int?)] = []
        func close(below width: Int) {
            while let top = open.last, top.width >= width {
                open.removeLast()
                guard let end = top.end else { continue }
                if !open.isEmpty { open[open.count - 1].end = max(open[open.count - 1].end ?? 0, end) }
                if text.range(of: "**", range: top.line).location != NSNotFound, EditorSyntax.xCard(text, top.line) != nil { continue }
                out.append((top.line, NSRange(location: NSMaxRange(top.line), length: end - NSMaxRange(top.line))))
            }
        }
        eachLine(in: text, skipping: protected) { line in
            guard !line.isBlank else { return }
            close(below: line.width)
            if !open.isEmpty { open[open.count - 1].end = NSMaxRange(line.range) }
            if !line.isFence, startsItem(line, in: text) { open.append((line.range, line.width, nil)) }
        }
        close(below: 0)
        return out.sorted { $0.line.location < $1.line.location }
    }

    /// A line as one pass over the note meets it. A code block is one line,
    /// placed by its opener's indent.
    struct Line {
        let range: NSRange
        /// Where its whitespace ends, and how wide that is.
        let lead: Int, width: Int
        let isBlank: Bool, isFence: Bool
    }

    /// Every line under the properties. The characters are read in one go and
    /// walked by hand: this runs on every key in a note with lists, and
    /// substrings per line cost a frame on a long one.
    static func eachLine(in text: NSString, skipping protected: (frontmatter: NSRange?, fences: [NSRange]), _ visit: (Line) -> Void) {
        let length = text.length
        guard length > 0 else { return }
        let units = UnsafeMutablePointer<unichar>.allocate(capacity: length)
        defer { units.deallocate() }
        text.getCharacters(units, range: NSRange(location: 0, length: length))
        var fences = protected.fences.makeIterator()
        var fence = fences.next()
        var at = protected.frontmatter.map(NSMaxRange) ?? 0
        while at < length {
            let start = at
            var width = 0
            while at < length, units[at] == 32 || units[at] == 9 { width += units[at] == 9 ? 4 : 1; at += 1 }
            let lead = at
            while at < length, units[at] != 10, units[at] != 13 { at += 1 }
            let isBlank = at == lead
            if at < length, units[at] == 13 { at += 1 }
            if at < length, units[at] == 10 { at += 1 }
            var range = NSRange(location: start, length: at - start)
            while let open = fence, NSMaxRange(open) <= start { fence = fences.next() }
            let block = isBlank ? nil : fence.flatMap { $0.location == start ? $0 : nil }
            if let block { range = NSUnionRange(range, block); at = max(at, NSMaxRange(range)) }
            visit(Line(range: range, lead: lead, width: width, isBlank: isBlank, isFence: block != nil))
        }
    }

    /// `listPattern` where the words of `line` start: a `-`, `*` or `+` (a
    /// `[ ]` box may follow) or a number and a dot, then a space.
    private static func startsItem(_ line: Line, in text: NSString) -> Bool {
        let end = NSMaxRange(line.range), first = text.character(at: line.lead)
        if first == 45 || first == 42 || first == 43 { return line.lead + 1 < end && text.character(at: line.lead + 1) == 32 }
        var at = line.lead
        while at < end, (48...57).contains(text.character(at: at)) { at += 1 }
        return at > line.lead && at + 1 < end && text.character(at: at) == 46 && text.character(at: at + 1) == 32
    }

    // MARK: Folded bullets

    /// A bullet, not a to-do or a number: the only item that folds
    /// (Meowdown's flat lists collapse `kind == "bullet"`).
    static func isBullet(_ line: String) -> Bool {
        line.range(of: bulletPattern, options: .regularExpression) != nil
    }

    private static let bulletPattern = #"^\s*[-*+] (?!\#(TaskMarks.box) )"#

    /// A bullet written `+ `: folded shut. Tauri saves a collapsed bullet so
    /// (Meowdown `listMarkerChar`: collapsed ? "+" : marker === "*" ? "*" : "-"),
    /// and the Mac does too: the fold travels with the file.
    static func isFoldedBullet(_ line: String) -> Bool {
        isBullet(line) && line.drop { $0 == " " || $0 == "\t" }.hasPrefix("+ ")
    }

    /// The one-character edit that folds the bullet on `line` (`+`) or opens
    /// it (`-`); `open` nil toggles. Nil when the line is no bullet, has
    /// nothing under it, or already is as asked.
    static func bulletFoldEdit(_ line: NSRange, in text: NSString, open: Bool? = nil) -> (range: NSRange, marker: String)? {
        let raw = text.substring(with: line)
        guard isBullet(raw), NSMaxRange(block(at: line, in: text)) > NSMaxRange(line) else { return nil }
        let shut = isFoldedBullet(raw)
        let shutting = open.map { !$0 } ?? !shut
        guard shutting != shut else { return nil }
        let lead = raw.prefix { $0 == " " || $0 == "\t" }.utf16.count
        return (NSRange(location: line.location + lead, length: 1), shutting ? "+" : "-")
    }

    /// Return with the caret at the end of a folded bullet's words, or of a
    /// line's that starts a section in `shut`: the open bullet to insert under the lines it
    /// hides, which stay its own (Tauri's doSplitList), and where the caret
    /// goes. Nil anywhere else.
    static func returnAfterFoldedBullet(_ caret: Int, in text: NSString, shut: [NSRange] = []) -> (at: Int, insert: String, caret: Int)? {
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        guard caret == contentEnd(line, in: text),
              shut.contains(where: { $0.location == line.location }) || bulletFoldEdit(line, in: text, open: true) != nil else { return nil }
        let at = contentEnd(block(at: line, in: text), in: text)
        let insert = "\n" + text.substring(with: line).prefix { $0 == " " || $0 == "\t" } + "- "
        return (at, insert, at + (insert as NSString).length)
    }

    /// Where the words of `range`'s last line end, its line break left out.
    private static func contentEnd(_ range: NSRange, in text: NSString) -> Int {
        var end = NSMaxRange(range)
        while end > range.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        return end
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

// Beside the list markers it reads: the widgets and the share sheet compile `Vault/` without them.
extension BlockIds {
    /// The hidden `^id` at the end of `line`, from where the caret stops: an
    /// empty item keeps the space of its marker.
    static func tail(of line: String) -> NSRange? {
        guard let hidden = hiddenTail(line) else { return nil }
        let marker = line.range(of: BlockModel.listPattern, options: .regularExpression).map { (line[$0] as NSString).length } ?? 0
        guard !hidden.idOnly || marker > 0 else { return nil }
        let start = max(hidden.start, marker)
        return NSRange(location: start, length: (line as NSString).length - start)
    }

    /// Where a caret that lands at `caret` in or after `tail`, a hidden `^id`
    /// of the note, stands: at the end of the words, or for a step right from
    /// there on the line below, when that is within `shown`.
    static func step(over tail: NSRange, from old: NSRange?, to caret: Int, within shown: NSRange, in text: NSString) -> Int {
        guard caret > tail.location, caret <= NSMaxRange(tail) else { return caret }
        let below = NSMaxRange(text.lineRange(for: tail)), isRight = old == NSRange(location: tail.location, length: 0) && caret == tail.location + 1
        // The empty last line of a note is a line too.
        return isRight && below > NSMaxRange(tail) && (below < NSMaxRange(shown) || below == text.length && NSMaxRange(shown) == below) ? below : tail.location
    }
}
