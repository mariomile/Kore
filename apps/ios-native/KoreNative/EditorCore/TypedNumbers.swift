import Foundation

/// A number written in the words of a line (`**2. Two**`, `2) Two`), as an
/// answer pasted from elsewhere has them, or the one of a numbered item.
/// Numbered list makes real items of such lines. Foundation only.
struct TypedNumber {
    let value: Int
    /// The whitespace the line starts with.
    let lead: String
    /// From the line's start to its words: what an item's marker replaces.
    let head: NSRange
    /// The mark the words open with, the number inside it.
    let opener: String
    /// Its number is its marker already.
    let isItem: Bool
    /// Whether its words, or its number, are bold: one list has one look.
    let isBold: Bool
    /// The line had a marker, so its text was set in.
    let isMarked: Bool

    private static let pattern = try! NSRegularExpression(
        pattern: #"^([ \t]*)(#{1,6} |[-*+] (?:\#(TaskMarks.box) )?|\d+\. |> ?)?(?:(\*\*|__)(\d{1,3})[.)]\3|(\*\*|__|\*|_)?(\d{1,3})([.)])) +(?=\S)"#)

    init?(_ line: NSRange, in text: NSString) {
        let raw = text.substring(with: line) as NSString
        guard let found = Self.pattern.firstMatch(in: raw as String, range: NSRange(location: 0, length: raw.length)) else { return nil }
        let part = { (index: Int) in found.range(at: index).location == NSNotFound ? "" : raw.substring(with: found.range(at: index)) }
        guard let value = Int(part(4) + part(6)) else { return nil }
        self.value = value
        lead = part(1)
        head = NSRange(location: line.location, length: found.range.length)
        opener = part(5)
        isItem = part(2).isEmpty && opener.isEmpty && part(7) == "."
        isMarked = !part(2).isEmpty || isItem
        let words = raw.substring(from: found.range.length)
        isBold = [part(3), opener].contains { $0.count == 2 } || words.hasPrefix("**") || words.hasPrefix("__")
    }
}

extension BlockOps {
    /// The edits that make items of the `lines` (in text order) with a number
    /// written in their words, and of what is under each its text. They go on
    /// from the item above with the number before theirs, which comes along.
    /// Nil when none of them has one, or the first is in the middle of a count.
    /// What is under them ends at `limit`, or where the last one's block does.
    static func typedNumbers(_ lines: [NSRange], upTo limit: Int? = nil, in text: NSString) -> [Edit]? {
        guard let first = lines.first(where: { TypedNumber($0, in: text)?.isItem == false }), let opening = TypedNumber(first, in: text),
              opening.value == 1 || first == lines[0] || TypedNumbers.previous(first, to: opening, in: text) != nil else { return nil }
        let fences = BlockModel.fences(in: text)
        var heads = Set(lines.map(\.location)), start = lines[0].location, line = first
        while let number = TypedNumber(line, in: text), let above = TypedNumbers.previous(line, to: number, in: text) {
            heads.insert(above.location)
            start = min(start, above.location)
            line = above
        }
        // What an item has under its text goes with it.
        let holder = BlockModel.isItem(text.substring(with: first)) ? nil : BlockModel.item(over: first, in: text)
        let end = limit ?? (lines + [holder].compactMap { $0 }).map { NSMaxRange(BlockModel.block(at: $0, in: text, fences: fences)) }.max() ?? start
        var list = TypedNumbers(heads: heads)
        return BlockModel.blocks(in: NSRange(location: start, length: end - start), of: text) { line in
            fences.first { $0.location == line.location } ?? line
        }.flatMap { list.edits($0, in: text) }
    }

    /// Where what is pasted over `selection` starts to be lines of its own:
    /// the line's start when it opens the words there, else the caret.
    static func pasteStart(_ selection: NSRange, in text: NSString) -> Int {
        let line = NoteLine(at: selection.location, in: text)
        return line.words >= selection.location ? line.range.location : selection.location
    }

    /// What makes real items of the numbers written in the words of a paste
    /// that went in from `start` (`pasteStart`) to the caret at `end`, and
    /// where the caret goes. Only a count does, one number after the other
    /// from 1, in words or items: a numbered title is a title. Of what was
    /// there only the numbers of the list they are in change, to count on.
    /// Nil for any other paste.
    static func pastedNumbers(from start: Int, to end: Int, in text: NSString) -> (edit: Edit, caret: Int)? {
        let protected = BlockModel.protectedRanges(text)
        guard start < end, start >= protected.frontmatter.map(NSMaxRange) ?? 0 else { return nil }
        var values: Set<Int> = [], isWritten = false
        let lines = BlockModel.blocks(in: NSRange(location: start, length: end - start), of: text) { line in
            protected.fences.first { $0.location == line.location } ?? line
        }.filter { line in
            guard line.location >= start, let number = TypedNumber(line, in: text), number.value == 1 || values.contains(number.value - 1) else { return false }
            let read = NoteLine(line, in: text)
            guard read.heading == nil, read.item?.kind != .task, read.item?.kind != .quote else { return false }
            values.insert(number.value)
            if !number.isItem, number.value > 1 { isWritten = true }
            return true
        }
        let last = NSMaxRange(BlockModel.line(at: end - 1, in: text))
        guard isWritten, let edits = typedNumbers(lines, upTo: last, in: text), let edit = merged(edits, in: text) else { return nil }
        let caret = moved(end, by: edits), counted = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        let numbers = renumbered(around: start, in: counted).map { Edit(range: $0.range, replacement: $0.number) }
        guard let count = merged(numbers, in: counted) else { return (edit, caret) }
        // Both as one edit of the text as it is.
        let written = NSRange(location: edit.range.location, length: (edit.replacement as NSString).length), all = NSUnionRange(written, count.range)
        let both = NSMutableString(string: counted.substring(with: all))
        both.replaceCharacters(in: NSRange(location: count.range.location - all.location, length: count.range.length), with: count.replacement)
        return ((NSRange(location: all.location, length: all.length - written.length + edit.range.length), both as String), moved(caret, by: numbers))
    }
}

/// One walk down the lines that become a numbered list.
private struct TypedNumbers {
    private struct Level {
        let value: Int
        let isBold: Bool
        let lead: String
        /// How far it was set in; one with a marker had its text further in.
        let width: Int
        let isMarked: Bool
        /// Where its text goes, and how far that is from where it was.
        let inset: Int
        var step: Int?
    }

    let heads: Set<Int>
    private var levels: [Level] = []

    init(heads: Set<Int>) { self.heads = heads }

    /// The line above, at the same level or the item `line` is under, that has
    /// the number before `number`.
    static func previous(_ line: NSRange, to number: TypedNumber, in text: NSString) -> NSRange? {
        guard number.value > 1, !number.isItem else { return nil }
        let width = BlockModel.width(number.lead[...]), item = BlockModel.item(over: line, in: text)
        var cursor = line.location
        while cursor > 0 {
            let above = text.lineRange(for: NSRange(location: cursor - 1, length: 0))
            cursor = above.location
            guard let inset = BlockModel.width(ofLine: above, in: text), inset <= width else { continue }
            if inset == width || above == item, TypedNumber(above, in: text)?.value == number.value - 1 { return above }
            if inset < width || BlockModel.isHeading(text.substring(with: above)) { return nil }
        }
        return nil
    }

    /// What becomes of `line`, a code block whole.
    mutating func edits(_ line: NSRange, in text: NSString) -> [BlockOps.Edit] {
        guard let width = BlockModel.width(ofLine: line, in: text) else { return [] }
        let isCode = BlockModel.fenceMark(text.substring(with: line)) != nil
        if !isCode, heads.contains(line.location), let number = TypedNumber(line, in: text), let edit = item(number, width) { return [edit] }
        let words = text.substring(with: line), isItem = !isCode && BlockModel.isItem(words)
        while let level = levels.last, width < level.width { levels.removeLast() }
        // The next item of a list whose items had markers.
        if isItem, let level = levels.last, width == level.width, level.isMarked {
            levels.removeLast()
            guard heads.contains(line.location) else { return [] }
            let next = push(level.value + 1, isBold: level.isBold, lead: level.lead, width: width, isMarked: true)
            return [BlockOps.retyped(line, prefix: next, in: text)]
        }
        guard let level = levels.last else { return [] }
        // Set in, a title would be none.
        guard isCode || !BlockModel.isHeading(words) else {
            levels = []
            return []
        }
        let step = level.step ?? max(0, level.inset - width)
        levels[levels.count - 1].step = step
        let gain = max(width + step, level.inset) - width
        guard gain > 0 else { return [] }
        return BlockOps.shifts(ofEachLineIn: line, by: 1, unit: String(repeating: " ", count: gain), in: text)
    }

    /// The item `number` makes, nil when it is only more of the text above.
    private mutating func item(_ number: TypedNumber, _ width: Int) -> BlockOps.Edit? {
        var lead = number.lead
        let before = levels.lastIndex { $0.value == number.value - 1 && (!number.isItem || number.isBold == $0.isBold) }
        // One left out of the count is still the next item.
        let skipped = number.isItem || number.value == 1 ? nil : levels.lastIndex { $0.isBold == number.isBold }
        if let level = before ?? skipped {
            lead = levels[level].lead
            levels.removeSubrange(level...)
        } else if let level = levels.last {
            guard !number.isItem, number.value == 1 else { return nil }
            if width > BlockModel.width(level.lead[...]) {
                lead += String(repeating: " ", count: max(level.step ?? 0, level.inset - width))
            } else {
                levels = []
            }
        }
        let marker = push(number.value, isBold: number.isBold, lead: lead, width: width, isMarked: number.isMarked)
        return (number.head, lead + marker + number.opener)
    }

    /// The marker of an item that what follows is under.
    private mutating func push(_ value: Int, isBold: Bool, lead: String, width: Int, isMarked: Bool) -> String {
        let marker = "\(value). "
        levels.append(Level(value: value, isBold: isBold, lead: lead, width: width, isMarked: isMarked, inset: BlockModel.width(lead[...]) + marker.count))
        return marker
    }
}
