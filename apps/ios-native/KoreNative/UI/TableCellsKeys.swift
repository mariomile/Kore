import UIKit

/// The words of a table's cell for the keys: its marks (`**`, a link's
/// address) are out of sight, also with the caret among them, so a step and a
/// delete go by what shows.
struct CellWords {
    /// Where they stand in the text, marks and the spaces just typed included.
    let words: NSRange
    /// The same as they are drawn.
    private let shown: NSAttributedString
    /// The dates and the pictures drawn in the place of what is written.
    private let things: [NSRange]

    init(_ words: NSRange, shown: NSAttributedString, things: [NSRange]) {
        (self.words, self.shown, self.things) = (words, shown, things)
    }

    /// The letter, the date or the picture a caret at `offset` has beside it;
    /// nil at the edge of the words.
    func unit(beside offset: Int, isForward: Bool) -> NSRange? {
        var at = min(max(offset, words.location), NSMaxRange(words))
        while isForward ? at < NSMaxRange(words) : at > words.location {
            let next = isForward ? at : at - 1
            if let thing = things.first(where: { NSLocationInRange(next, $0) }) { return thing }
            guard Self.isHidden(next - words.location, in: shown) else {
                let letters = shown.string as NSString, letter = letters.rangeOfComposedCharacterSequence(at: next - words.location)
                var start = letter.location
                // A `<br>` is the one new line it draws.
                if letters.character(at: start) == 0x2028 { while start > 0, letters.character(at: start - 1) == 0x200B { start -= 1 } }
                return NSRange(location: words.location + start, length: NSMaxRange(letter) - start)
            }
            at += isForward ? 1 : -1
        }
        return nil
    }

    private static func isHidden(_ place: Int, in shown: NSAttributedString) -> Bool {
        (shown.string as NSString).character(at: place) == 0x200B || (shown.attribute(.font, at: place, effectiveRange: nil) as? UIFont)?.pointSize ?? 99 <= 1
    }
}

extension NoteTextView {
    /// The cells of the table row at `line`, each with its words: up to
    /// `caret`, the spaces just typed too. Nil for the row of dashes.
    func cellsOnLine(_ line: NSRange, caret: Int?) -> [(cell: NSRange, words: NSRange)]? {
        let text = textStorage.mutableString
        guard let card = MarkdownStyler.tableRow(at: line.location, in: textStorage), !card.columns.isEmpty else { return nil }
        let cells = EditorSyntax.cellWords(in: ImageAtoms.content(of: line, in: text), of: text, caret: caret)
        return cells.isEmpty ? nil : cells
    }

    /// The cell that holds a caret at `offset`, as it is drawn.
    private func cell(at offset: Int) -> (cells: [(cell: NSRange, words: NSRange)], index: Int, drawn: CellWords)? {
        guard let line = tableLine(at: offset), let cells = cellsOnLine(line, caret: offset) else { return nil }
        let index = cells.lastIndex { $0.cell.location <= offset } ?? 0, words = cells[index].words
        let row = MarkdownStyler.tableRow(at: line.location, in: textStorage)?.cells
        let start = words.location - line.location
        if let row, index < row.cells.count, case let own = row.cells[index], own.range.location == start, own.range.length >= words.length {
            let shown = own.text.attributedSubstring(from: NSRange(location: 0, length: words.length))
            return (cells, index, CellWords(words, shown: shown, things: Self.things(in: shown, from: words.location)))
        }
        let shown = textStorage.attributedSubstring(from: words)
        return (cells, index, CellWords(words, shown: shown, things: Self.things(in: shown, from: line.location)))
    }

    /// The dates and the pictures of `shown`, whose paragraph starts at `start`.
    private static func things(in shown: NSAttributedString, from start: Int) -> [NSRange] {
        guard shown.length > 0 else { return [] }
        let chips = (shown.attribute(.koreChips, at: 0, effectiveRange: nil) as? DateChips)?.chips ?? []
        let pictures = (shown.attribute(.koreImages, at: 0, effectiveRange: nil) as? EmbedImages)?.inline ?? []
        return (chips.filter(\.hidesText).map { NSRange(location: $0.index, length: $0.length) } + pictures.map { NSRange(location: $0.index, length: $0.length) })
            .map { NSRange(location: start + $0.location, length: $0.length) }
    }

    /// Where an arrow that starts in a table goes: a letter on, from the end of
    /// a cell's words to the next cell's, and out of the table past its last.
    /// Nil for the arrows of any other place, and for those by word or by line.
    func step(_ arrow: Arrow, on map: CaretMap) -> NSRange? {
        guard arrow.reach == .letter, !arrow.isByWord, arrow.start.length == 0, let (cells, index, drawn) = cell(at: arrow.start.location) else { return nil }
        let isForward = arrow.isForward, next = index + (isForward ? 1 : -1)
        if let unit = drawn.unit(beside: arrow.start.location, isForward: isForward) {
            return NSRange(location: outOfMarks(isForward ? NSMaxRange(unit) : unit.location), length: 0)
        }
        if cells.indices.contains(next) { return NSRange(location: isForward ? cells[next].words.location : NSMaxRange(cells[next].words), length: 0) }
        guard let stop = map.stop(beyond: arrow.start, forward: isForward) else { return NSRange(location: arrow.start.location, length: 0) }
        return stop.isThing ? stop.range : NSRange(location: isForward ? stop.range.location : NSMaxRange(stop.range), length: 0)
    }

    /// `offset`, or in a table row, off the pipes and spaces between two
    /// cells: the start of the words ahead, or the end of those behind.
    func placeInWords(_ offset: Int, isForward: Bool) -> Int {
        guard let line = tableLine(at: offset), let cells = cellsOnLine(line, caret: nil) else { return offset }
        return EditorSyntax.place(offset, among: cells.map(\.words), forward: isForward)
    }

    /// What is out of sight between two cells' words, around `offset`.
    func gapBetweenCells(around offset: Int) -> NSRange? {
        guard let line = tableLine(at: offset), let cells = cellsOnLine(line, caret: nil)?.map(\.words) else { return nil }
        return zip(cells, cells.dropFirst()).lazy.map { NSRange(location: NSMaxRange($0), length: $1.location - NSMaxRange($0)) }
            .first { offset > $0.location && offset < NSMaxRange($0) }
    }

    /// Off the marks around a cell's words, which are out of sight: what is
    /// written at their edge stands outside them.
    func outOfMarks(_ offset: Int) -> Int {
        guard let line = tableLine(at: offset), let cell = cellsOnLine(line, caret: nil)?.last(where: { $0.cell.location <= offset }) else { return offset }
        return InlinePairs(in: cell.cell, of: textStorage.mutableString).out(of: offset)
    }

    /// The delete of `range` in a cell whose marks are out of sight: the letter
    /// that shows beside the caret, not the mark. Nil when a plain delete does.
    func deletingInCell(_ range: NSRange) -> TableKeys.Edit? {
        let selected = selectedRange, text = textStorage.mutableString
        guard markedTextRange == nil, let (cells, index, drawn) = cell(at: selected.location) else { return nil }
        var asked = range
        if selected.length > 0 {
            guard range == selected, drawn.words.holds(selected) else { return nil }
        } else {
            let isBack = NSMaxRange(range) == selected.location
            guard isBack || range.location == selected.location else { return nil }
            if range.length > 1, range != text.rangeOfComposedCharacterSequences(for: NSRange(location: range.location, length: 1)) {
                asked = NSIntersectionRange(range, drawn.words)
            } else if let unit = drawn.unit(beside: selected.location, isForward: !isBack) {
                asked = unit
            } else {
                // Only marks are left on that side: the edge of the words.
                let edge = isBack ? drawn.words.location : NSMaxRange(drawn.words)
                guard edge != selected.location else { return nil }
                return TableKeys.deleting(NSRange(location: isBack ? edge - 1 : edge, length: 1), from: edge, in: text)
            }
            guard asked.length > 0 else { return nil }
            if let edit = TableKeys.deleting(asked, from: isBack ? NSMaxRange(asked) : asked.location, in: text) {
                // The last words of a row with no pipe at that end get one.
                guard edit.text.isEmpty else { return edit }
                asked = edit.range
            }
        }
        // Of marks alone nothing goes.
        guard let edit = InlinePairs(in: cells[index].cell, of: text).deleting(asked, in: text) else {
            return TableKeys.Edit(range: NSRange(location: selected.location, length: 0), text: "", caret: selected.location)
        }
        return edit.range == range && edit.text.isEmpty ? nil : edit
    }
}
