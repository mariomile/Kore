import Foundation

/// The edits on blocks, the same on iPhone and Mac: move, drag, indent,
/// duplicate, delete, retype, copy and a table row's move. Each one is a
/// pure function from the note's text (and the block or caret) to the span
/// it replaces, the replacement and where the caret goes; the host applies
/// it as one typed change, so it is one undo step. What a block is lives in
/// `BlockModel`.
enum BlockOps {
    /// A span of the note and what replaces it.
    typealias Edit = (range: NSRange, replacement: String)

    /// The lines of `range`, and whether the last one ends with a newline.
    static func lines(of range: NSRange, in text: NSString) -> (lines: [String], newline: Bool) {
        // (To a String, `\r\n` holds no `\n`.)
        var lines = text.substring(with: range).replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let newline = lines.count > 1 && lines.last == ""
        if newline { lines.removeLast() }
        return (lines, newline)
    }

    struct Move: Equatable {
        /// The span the edit replaces, and what replaces it.
        let range: NSRange
        let replacement: String
        /// Where the caret goes: the same spot in the moved block.
        let caret: Int
        /// A numbered list's first number, kept through the move (`renumbered`).
        let firstNumber: Int?
    }

    // MARK: Move up and down

    /// Whether the block at `caret` has a sibling to swap with that way.
    static func canMove(at caret: Int, up: Bool, in text: NSString, fences: [NSRange]? = nil) -> Bool {
        let line = BlockModel.line(at: caret, in: text)
        return line.length > 0 && BlockModel.sibling(of: line, up: up, in: text, fences: fences) != nil
    }

    /// The block at `caret` swapped with its sibling above or below. Blank
    /// lines between the two (a loose list) stay where they are.
    static func move(at caret: Int, up: Bool, in text: NSString, fences: [NSRange]? = nil) -> Move? {
        let fences = fences ?? BlockModel.fences(in: text)
        let line = BlockModel.head(of: BlockModel.line(at: caret, in: text), in: text, fences: fences)
        guard line.length > 0, let sibling = BlockModel.sibling(of: line, up: up, in: text, fences: fences) else { return nil }
        let mine = BlockModel.block(at: line, in: text, fences: fences)
        let first = up ? sibling : mine, second = up ? mine : sibling
        // Fences that no longer match the text can make the two overlap: no move.
        guard NSMaxRange(first) <= second.location else { return nil }
        let whole = NSUnionRange(first, second)
        let gap = NSRange(location: NSMaxRange(first), length: second.location - NSMaxRange(first))
        // A numbered list keeps its first number; the items count on by position.
        let span = text.substring(with: whole)
        let number = span.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression)
            .flatMap { Int(span[$0].trimmingCharacters(in: .whitespaces)) }
        var a = text.substring(with: first)
        var b = text.substring(with: second)
        // The last line of the note may have no newline.
        // (Asked of UTF-16: to a String, `\r\n` does not end in `\n`.)
        if b.utf16.last != 10 { b += "\n"; a = a.utf16.last == 10 ? String(a.dropLast()) : a }
        let between = text.substring(with: gap)
        let newStart = up ? first.location : whole.location + (b as NSString).length + (between as NSString).length
        return Move(range: whole, replacement: b + between + a, caret: newStart + max(0, caret - mine.location), firstNumber: number)
    }

    // MARK: Drag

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

    // MARK: Indent

    /// The block at `block` one step deeper (`step` > 0) or shallower, its
    /// children and blank lines included (blank lines stay blank). `unit`
    /// is the note's indent; `caret` follows its line.
    static func indent(_ block: NSRange, by step: Int, unit: String, caret: Int, in text: NSString) -> Move {
        var lines = text.substring(with: block).components(separatedBy: "\n")
        let trailing = lines.last == ""
        if trailing { lines.removeLast() }
        var caretDelta = 0
        var offset = block.location
        for (i, l) in lines.enumerated() {
            let length = (l as NSString).length
            defer { offset += length + 1 }
            if BlockModel.isBlank(l) { continue }
            var new: String
            if step > 0 { new = unit + l }
            else if l.hasPrefix("\t") { new = String(l.dropFirst()) }
            else { new = String(l.dropFirst(min(unit == "\t" ? 2 : unit.count, l.prefix { $0 == " " }.count))) }
            let delta = (new as NSString).length - length
            // Lines starting at or before the caret move it with their indent.
            if offset <= caret { caretDelta += delta }
            lines[i] = new
        }
        let joined = lines.joined(separator: "\n") + (trailing ? "\n" : "")
        return Move(range: block, replacement: joined, caret: max(block.location, caret + caretDelta), firstNumber: nil)
    }

    // MARK: Duplicate, delete, copy

    /// Where a copy of `block` goes (right after it) and the text to insert.
    /// A table's or a callout's copy keeps a blank line between: right under
    /// the first, the second would read as more of it. Ids are not copied
    /// (`PageBlocks.copied`).
    static func duplicate(_ block: NSRange, in text: NSString) -> (at: Int, text: String) {
        var copy = PageBlocks.copied(text.substring(with: block), in: text)
        let first = text.lineRange(for: NSRange(location: block.location, length: 0))
        let runsOn = EditorSyntax.table(text, first) != nil || EditorSyntax.callout(text, first) != nil
        if !copy.hasSuffix("\n") { copy = "\n" + copy }
        if runsOn { copy = "\n" + copy }
        return (NSMaxRange(block), copy)
    }

    /// The span deleting `block` removes: on the note's last block, which has
    /// no newline of its own, the newline before it too, so no empty line stays.
    static func removal(of block: NSRange, in text: NSString) -> NSRange {
        guard NSMaxRange(block) == text.length, block.location > 0, !text.substring(with: block).hasSuffix("\n") else { return block }
        return NSRange(location: block.location - 1, length: block.length + 1)
    }

    /// The Markdown Copy puts on the clipboard for the selected blocks, in order.
    static func markdown(of blocks: [NSRange], in text: NSString) -> String {
        blocks.sorted { $0.location < $1.location }
            .map { text.substring(with: $0) }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `block` as it lands at the end of another note (Tauri's appendBlock):
    /// at the margin, whatever it was nested under, and a blank line after
    /// what is there, so it joins no paragraph, list or page.
    static func landing(_ block: String, after target: String) -> String {
        let root = block.prefix { $0 == " " || $0 == "\t" }
        let lines = block.trimmingCharacters(in: .newlines).components(separatedBy: "\n").map { line in
            line.hasPrefix(root) ? String(line.dropFirst(root.count)) : line
        }
        let isBlank = target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let gap = isBlank || target.range(of: #"\n[ \t]*\n[ \t]*$"#, options: .regularExpression) != nil ? "" : "\n"
        return gap + lines.joined(separator: "\n") + "\n"
    }

    // MARK: Date

    /// Date (block-action "Date"): the line becomes a to-do due `day`
    /// (`YYYY-MM-DD`): its marker turns into `- [ ] `, a date it has is
    /// replaced, else `[[day]]` goes at its end, before a trailing `^id`.
    static func dated(_ line: NSRange, day: String, in text: NSString) -> Edit {
        var content = text.substring(with: line)
        if content.hasSuffix("\n") { content.removeLast() }
        let range = NSRange(location: line.location, length: (content as NSString).length)
        let indent = String(content.prefix { $0 == " " || $0 == "\t" })
        var rest = String(content.dropFirst(indent.count))
        if rest.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) == nil {
            if let marker = rest.range(of: #"^([-*+] |\d+\. |> ?|#{1,6} )"#, options: .regularExpression) { rest.removeSubrange(marker) }
            rest = "- [ ] " + rest
        }
        if let existing = rest.range(of: #"\[\[\d{4}-\d{2}-\d{2}\]\]"#, options: .regularExpression) {
            rest.replaceSubrange(existing, with: "[[\(day)]]")
            return (range, indent + rest)
        }
        // Before a trailing `^id`, which stays last on the line.
        let at = rest.range(of: #"\s\^[A-Za-z0-9-]+\s*$"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
        let before = rest[..<at]
        let lead = before.hasSuffix(" ") || before.isEmpty ? "" : " "
        rest.insert(contentsOf: "\(lead)[[\(day)]]", at: at)
        return (range, indent + rest)
    }

    // MARK: Copy link

    /// "Copy link to line" (copy-block-link.ts): the `^id` to append to the
    /// block's first line, a callout's last, when it has none (nil when it has
    /// one: only that line changes, one undo step) and the `[[note#^id]]` to
    /// copy. nil for a code fence or a table, which have no line of their own to name.
    static func linkToLine(_ line: NSRange, note stem: String, in text: NSString, fences: [NSRange]? = nil) -> (append: (at: Int, text: String)?, link: String)? {
        var head = BlockModel.head(of: line, in: text, fences: fences)
        // An id after `> [!NOTE]` would be the callout's title: its last line
        // takes it, unless that is the title, a code fence or a table row.
        if let callout = EditorSyntax.callout(text, head) {
            head = text.lineRange(for: NSRange(location: NSMaxRange(callout.block) - 1, length: 0))
            guard head.location > callout.block.location,
                  text.substring(with: head).range(of: #"^[ \t>]*(```|\|)"#, options: .regularExpression) == nil else { return nil }
        }
        let fences = fences ?? BlockModel.fences(in: text)
        guard head.length > 0, !fences.contains(where: { NSLocationInRange(head.location, $0) }),
              EditorSyntax.table(text, head) == nil else { return nil }
        var content = text.substring(with: head)
        if content.hasSuffix("\n") { content.removeLast() }
        let ensured = BlockIds.ensured(content)
        let append = ensured.append.map { (at: head.location + (content as NSString).length, text: $0) }
        return (append, "[[\(stem)#^\(ensured.id)]]")
    }

    // MARK: Turn into

    /// What starts a block of its own right under a quote, with no blank line between.
    static let startsBlock = #"^[ \t]*(#{1,6} |[-*+] |1\. |```)"#

    /// A line's marker (`# `, `- [ ] `, `- `, `1. `, `> `) after its indent.
    static let markerPattern = #"^(#{1,6} |[-*+] \#(TaskMarks.box) |[-*+] |\d+\. |> ?)"#

    /// The edit that gives `line` the marker `prefix` in place of the one it
    /// had, keeping its text; a list keeps its depth, a heading, quote or
    /// paragraph (`keepIndent` false) moves to the margin. The slash menu's
    /// block kinds, and Turn into on any block but a callout (`turned`).
    static func retyped(_ line: NSRange, prefix: String, keepIndent: Bool = true, in text: NSString) -> Edit {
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
    static func fenced(_ block: NSRange, in text: NSString) -> Edit {
        // A callout's code is what it holds, without its `[!NOTE]`.
        let (body, newline) = opened(block, in: text).map { ($0.lines, $0.newline) } ?? lines(of: block, in: text)
        let lines = body.map { line -> String in
            let rest = line.drop { $0 == " " || $0 == "\t" }
            let words = rest.range(of: markerPattern, options: .regularExpression).map { rest[$0.upperBound...] } ?? rest
            // Words opening with ``` would end the fence: their marker stays before them.
            return String(words.hasPrefix("```") ? rest : words)
        }
        return (block, "```\n" + lines.joined(separator: "\n") + "\n```" + (newline ? "\n" : ""))
    }

    /// The edits, in text order, that turn `blocks` (in text order) into code:
    /// neighbours (`runs`) share one fence, a callout gets its own. What holds
    /// a table, a card or code already stays: it would lose what it is.
    static func fenced(from blocks: [NSRange], in text: NSString) -> [Edit] {
        let plain = blocks.filter { block in
            let inside = (opened(block, in: text)?.lines ?? lines(of: block, in: text).lines).joined(separator: "\n") as NSString
            guard BlockModel.fences(in: inside).isEmpty else { return false }
            var line = NSRange(location: 0, length: 0)
            while NSMaxRange(line) < inside.length {
                line = inside.lineRange(for: NSRange(location: NSMaxRange(line), length: 0))
                if BlockModel.atom(at: line, in: inside, fences: []) != nil { return false }
            }
            return true
        }
        let callouts = plain.filter { opened($0, in: text) != nil }
        let others = runs(of: plain, in: text).map { $0.reduce($0[0], NSUnionRange) }
        return (callouts + others).sorted { $0.location < $1.location }.map { fenced($0, in: text) }
    }

    /// The edit that opens the code block `fence` back into its lines, as they are.
    static func unfenced(_ fence: NSRange, in text: NSString) -> Edit {
        var (lines, newline) = self.lines(of: fence, in: text)
        lines.removeFirst()
        // (One still open runs to the note's end, with no fence to drop.)
        if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true { lines.removeLast() }
        return (fence, lines.joined(separator: "\n") + (newline ? "\n" : ""))
    }

    // MARK: Table rows

    /// The table row on `line` swapped with the row above or below, inside
    /// its table (Mario 2026-12-19: a table is one block, its rows reorder
    /// within it). The header and the `|---|` row never move.
    static func moveRow(at line: NSRange, up: Bool, in text: NSString) -> Move? {
        guard let table = EditorSyntax.table(text, line), table.row >= 2 else { return nil }
        let other = up ? table.row - 1 : table.row + 1
        guard other >= 2, other < table.rows.count else { return nil }
        let first = table.rows[min(table.row, other)], second = table.rows[max(table.row, other)]
        var a = text.substring(with: first)
        var b = text.substring(with: second)
        // (Asked of UTF-16: to a String, `\r\n` does not end in `\n`.)
        if b.utf16.last != 10 { b += "\n"; a = a.utf16.last == 10 ? String(a.dropLast()) : a }
        let whole = NSUnionRange(first, second)
        let caret = up ? first.location : first.location + (b as NSString).length
        return Move(range: whole, replacement: b + a, caret: caret, firstNumber: nil)
    }

    // MARK: Numbered lists

    /// Numbered items count by position, as Tauri's ordered lists do: each
    /// depth of the list around `location` counts up from its first item's
    /// number (a nested list from 1). `start` keeps a top-level list's first
    /// number from before a move. The edits run in text order; apply them
    /// last to first.
    static func renumbered(around location: Int, in text: NSString, start: Int? = nil) -> [(range: NSRange, number: String)] {
        guard text.length > 0 else { return [] }
        let isNested = { (t: String) in !BlockModel.isBlank(t) && (t.first == " " || t.first == "\t") }
        let inList = { (t: String) in BlockModel.isItem(t) || isNested(t) }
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
        let top = lines.map { BlockModel.width(of: text.substring(with: $0)) }.min() ?? 0
        var counters: [Int: Int] = [:]
        var edits: [(range: NSRange, number: String)] = []
        var isCode = false
        for l in lines {
            let t = text.substring(with: l)
            // Numbers in an item's code are its own.
            let isFence = t.drop { $0 == " " || $0 == "\t" }.hasPrefix("```")
            if isFence { isCode.toggle() }
            if isFence || isCode { continue }
            let width = BlockModel.width(of: t)
            counters = counters.filter { $0.key <= width }
            guard let m = t.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression) else {
                if BlockModel.isItem(t) { counters[width] = nil }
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

    /// The edits that turn `blocks` (in text order) into items counting from
    /// 1, neighbours (`runs`) in one count, on from the list they join. A
    /// callout opens back into its lines (`turned`); atoms and items with a
    /// number stay.
    static func numbered(_ blocks: [NSRange], in text: NSString) -> [Edit] {
        var places: [Int: Int] = [:]
        for run in runs(of: blocks, in: text) {
            for (index, block) in run.enumerated() { places[block.location] = index + 1 }
        }
        let fences = BlockModel.fences(in: text)
        return blocks.compactMap { block in
            let line = text.lineRange(for: NSRange(location: block.location, length: 0))
            guard text.range(of: #"^[ \t]*\d+\. "#, options: .regularExpression, range: line).location == NSNotFound,
                  BlockModel.atom(at: line, in: text, fences: fences) == nil else { return nil }
            return turned(block, into: "\(places[block.location] ?? 1). ", keepIndent: true, in: text)
        }
    }

    /// `renumbered` for every list the blocks starting at `starts` (in text order) are in.
    static func renumbered(around starts: [Int], in text: NSString) -> [(range: NSRange, number: String)] {
        let fences = BlockModel.fences(in: text)
        var edits: [Int: (range: NSRange, number: String)] = [:]
        // Where the item before ends: one right under it is in its list, counted already.
        var end: Int?
        for start in starts {
            let line = text.lineRange(for: NSRange(location: start, length: 0))
            if start != end { for edit in renumbered(around: start, in: text) { edits[edit.range.location] = edit } }
            end = BlockModel.isItem(text.substring(with: line)) ? NSMaxRange(BlockModel.block(at: line, in: text, fences: fences)) : nil
        }
        return edits.values.sorted { $0.range.location < $1.range.location }
    }
}
