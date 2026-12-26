import UIKit

/// How tall each paragraph of a note draws, so the page knows its own height
/// without laying the whole note out. TextKit only guesses the text it has
/// not laid out, and guesses again after every edit: the page swung by tens
/// of screens on a long note. Laying everything out instead makes TextKit
/// move every paragraph below the caret on each key.
///
/// A paragraph starts with a guess from its length and is measured once its
/// style is known (`PageFill`).
struct PageHeights {
    struct Row {
        var length: Int
        var height: CGFloat
        var measured = false
    }

    private(set) var rows: [Row] = []
    /// Resume measuring here instead of summing the same prefix each frame.
    private var next = (index: 0, offset: 0)
    var hasUnmeasured: Bool { next.index < rows.count }

    private mutating func advance() {
        while next.index < rows.count, rows[next.index].measured {
            next.offset += rows[next.index].length
            next.index += 1
        }
    }

    /// The characters the rows cover: the whole text.
    private(set) var length = 0
    /// Every row's height together.
    private(set) var total: CGFloat = 0
    /// A paragraph's height from its length, until it is measured.
    var guess: (Int) -> CGFloat = { _ in 0 }

    /// Starts over on a new text.
    mutating func reset(_ text: NSString) {
        next = (0, 0)
        rows = Self.paragraphs(text, in: NSRange(location: 0, length: text.length)).map { Row(length: $0, height: guess($0)) }
        length = text.length
        total = rows.reduce(0) { $0 + $1.height }
    }

    /// An edit left `range` new characters, `delta` more than it replaced.
    mutating func edited(_ range: NSRange, delta: Int, in text: NSString) {
        guard length + delta == text.length, !rows.isEmpty else { reset(text); return }
        var lines = text.paragraphRange(for: range)
        var (first, start) = row(at: min(lines.location, max(0, length - 1)))
        // Words typed or taken inside one paragraph, no line break among
        // them: its row only changes length. Reading the paragraph again
        // cost a 10,000-character line a millisecond a key.
        if lines.length > 0, start == lines.location, first < rows.count, rows[first].length + delta == lines.length,
           (text.substring(with: range) as NSString).rangeOfCharacter(from: .newlines).location == NSNotFound {
            rows[first].length += delta
            rows[first].measured = false
            if first <= next.index { next = (first, start) }
            length = text.length
            return
        }
        // A paragraph that joined the one above begins before its old row.
        if start > lines.location { (first, start) = (0, 0) }
        lines = NSRange(location: start, length: NSMaxRange(lines) - start)
        // The old rows the edit covered, to the end of a whole one.
        var last = first, end = start
        while last < rows.count, end + delta < NSMaxRange(lines) { end += rows[last].length; last += 1 }
        let new = Self.paragraphs(text, in: NSRange(location: start, length: end + delta - start))
        let old = rows[first..<last]
        // The same paragraphs, some longer or shorter: their height stands until measured.
        let keeps = new.count == old.count
        let replaced = zip(new.indices, new).map { i, count in
            Row(length: count, height: keeps ? old[old.startIndex + i].height : guess(count))
        }
        total += replaced.reduce(0) { $0 + $1.height } - old.reduce(0) { $0 + $1.height }
        rows.replaceSubrange(first..<last, with: replaced)
        if first <= next.index {
            next = (first, start)
            advance()
        }
        length = text.length
    }

    /// The style of `range` changed: its paragraphs are measured again.
    mutating func restyled(_ range: NSRange) {
        guard range.length > 0, range.location < length else { return }
        var (i, at) = row(at: range.location)
        if i < next.index { next = (i, at) }
        while i < rows.count, at < NSMaxRange(range) {
            rows[i].measured = false
            at += rows[i].length
            i += 1
        }
    }

    /// Every line wraps anew (the width changed).
    mutating func invalidate() {
        next = (0, 0)
        for i in rows.indices { rows[i].measured = false }
    }

    /// The height of the paragraphs that start before `offset`.
    func above(_ offset: Int) -> CGFloat {
        if offset >= length { return total }
        var sum: CGFloat = 0, at = 0
        rows.withUnsafeBufferPointer { rows in
            var i = 0
            while i < rows.count, at < offset {
                sum += rows[i].height
                at += rows[i].length
                i += 1
            }
        }
        return sum
    }

    /// The first paragraphs not measured yet, about `limit` characters of them.
    func unmeasured(_ limit: Int) -> (rows: Range<Int>, characters: NSRange)? {
        guard hasUnmeasured else { return nil }
        let (first, start) = next
        var last = first, count = 0
        while last < rows.count, !rows[last].measured, count < limit { count += rows[last].length; last += 1 }
        return (first..<last, NSRange(location: start, length: count))
    }

    /// The paragraphs from `offset` to the text's end that wait to be measured,
    /// with any between them; nil when none does, or when the end is more than
    /// `limit` characters on.
    func unmeasured(after offset: Int, within limit: Int) -> (rows: Range<Int>, characters: NSRange)? {
        guard hasUnmeasured, length - offset <= limit else { return nil }
        var index = rows.count, start = length
        var first: (row: Int, start: Int)?, last: (row: Int, end: Int)?
        while index > 0, start - rows[index - 1].length >= offset {
            index -= 1
            start -= rows[index].length
            guard !rows[index].measured else { continue }
            first = (index, start)
            if last == nil { last = (index + 1, start + rows[index].length) }
        }
        guard let first, let last else { return nil }
        return (first.row..<last.row, NSRange(location: first.start, length: last.end - first.start))
    }

    mutating func measured(_ range: Range<Int>, _ heights: [CGFloat]) {
        for (i, height) in zip(range, heights) {
            total += height - rows[i].height
            rows[i].height = height
        }
        for i in range { rows[i].measured = true }
        advance()
    }

    /// The row holding the character at `offset`, and where it starts.
    private func row(at offset: Int) -> (index: Int, start: Int) {
        var start = 0
        for (i, row) in rows.enumerated() {
            if offset < start + row.length || i == rows.count - 1 { return (i, start) }
            start += row.length
        }
        return (0, 0)
    }

    /// The lengths of the paragraphs in `range`, as TextKit splits them.
    private static func paragraphs(_ text: NSString, in range: NSRange) -> [Int] {
        guard range.length > 0 else { return [] }
        var characters = [unichar](repeating: 0, count: range.length)
        text.getCharacters(&characters, range: range)
        var lengths: [Int] = []
        var start = 0
        for (i, c) in characters.enumerated() {
            let ends = c == 10 || c == 0x2029 || (c == 13 && !(i + 1 < characters.count && characters[i + 1] == 10))
            if ends { lengths.append(i + 1 - start); start = i + 1 }
        }
        if start < characters.count { lengths.append(characters.count - start) }
        return lengths
    }
}

/// Measures the page's paragraphs away from it: the heights are the ones it will have.
final class ParagraphRuler {
    private let page = ParagraphSetter()

    /// The heights of the `count` paragraphs in `range` of `text`.
    func heights(of range: NSRange, count: Int, in text: NSTextStorage, width: CGFloat, padding: CGFloat) -> [CGFloat] {
        let ns = text.string as NSString
        // With a neighbour on each side: a first paragraph without a card
        // leaves out the room above it, a last one adds the empty line after its newline.
        var around = range
        if range.location > 0 { around = NSUnionRange(around, ns.paragraphRange(for: NSRange(location: range.location - 1, length: 0))) }
        if NSMaxRange(range) < ns.length { around = NSUnionRange(around, ns.paragraphRange(for: NSRange(location: NSMaxRange(range), length: 0))) }
        return page.paragraphs(of: text.attributedSubstring(from: around), width: width, padding: padding)
            .filter { $0.start >= range.location - around.location }.prefix(count)
            .map { NoteTextView.bottom(of: $0.fragment) }
    }
}
