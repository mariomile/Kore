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

    /// `drawn` holds the places in `shown` where a date or a picture starts.
    init(_ words: NSRange, shown: NSAttributedString, drawn: [Int]) {
        (self.words, self.shown) = (words, shown)
        things = drawn.compactMap { start in
            // Its room is on its last letter, the only one to have any.
            var at = start
            while at < shown.length, Self.isHidden(at, in: shown) {
                if (shown.attribute(.kern, at: at, effectiveRange: nil) as? CGFloat ?? 0) > 1 { return NSRange(location: words.location + start, length: at + 1 - start) }
                at += 1
            }
            return nil
        }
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

/// The marks and links in a cell, each with the words it goes around.
private struct CellPairs {
    private let pairs: [InlinePairs.Pair]

    init(in cell: NSRange, of text: NSString) {
        let found = InlinePairs(in: cell, of: text)
        let names = EditorSyntax.wiki.matches(in: text as String, range: cell).map { name in
            InlinePairs.Pair(whole: name.range, words: name.range(at: name.range(at: 2).location == NSNotFound ? 1 : 2))
        }
        pairs = found.links + found.marks.values.joined() + names
    }

    /// The place outside the marks that `offset` is right inside of.
    func out(of offset: Int) -> Int {
        var place = offset
        while let pair = pairs.first(where: { NSMaxRange($0.words) == place && $0.words.length > 0 }) { place = NSMaxRange(pair.whole) }
        guard place == offset else { return place }
        while let pair = pairs.first(where: { $0.words.location == place && $0.words.length > 0 }) { place = pair.whole.location }
        return place
    }

    /// The delete of `range`: marks go with the last of their words, and one
    /// whose words are not all deleted stays.
    func deleting(_ range: NSRange, in text: NSString) -> TableKeys.Edit {
        var gone = range
        while let pair = pairs.first(where: { gone.holds($0.words) && !gone.holds($0.whole) }) { gone = NSUnionRange(gone, pair.whole) }
        let kept = pairs.filter { !gone.holds($0.whole) }
        let closing = kept.map { NSRange(location: NSMaxRange($0.words), length: NSMaxRange($0.whole) - NSMaxRange($0.words)) }
        let opening = kept.map { NSRange(location: $0.whole.location, length: $0.words.location - $0.whole.location) }
        func written(_ marks: [NSRange]) -> String {
            marks.filter { gone.holds($0) }.sorted { $0.location < $1.location }.map(text.substring).joined()
        }
        let closes = written(closing), opens = written(opening)
        return TableKeys.Edit(range: gone, text: closes + opens, caret: gone.location + (closes as NSString).length)
    }
}

extension NoteTextView {
    /// The cells of the table row at `line`, each with its words: up to
    /// `caret`, the spaces just typed too. Nil for the row of dashes.
    func cellsOnLine(_ line: NSRange, caret: Int?) -> [(cell: NSRange, words: NSRange)]? {
        let text = textStorage.mutableString
        guard let card = MarkdownStyler.tableRow(at: line.location, in: textStorage), !card.columns.isEmpty else { return nil }
        let cells = EditorSyntax.tableCells(text.substring(with: ImageAtoms.content(of: line, in: text))).cells.map { cell in
            let cell = NSRange(location: line.location + cell.location, length: cell.length)
            return (cell, EditorSyntax.words(ofCell: cell, in: text, caret: caret))
        }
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
            return (cells, index, CellWords(words, shown: shown, drawn: Self.drawn(in: shown)))
        }
        let shown = textStorage.attributedSubstring(from: words)
        return (cells, index, CellWords(words, shown: shown, drawn: Self.drawn(in: shown).map { $0 - start }.filter { $0 >= 0 }))
    }

    /// Where the dates and the pictures of `shown` start, from its paragraph's start.
    private static func drawn(in shown: NSAttributedString) -> [Int] {
        guard shown.length > 0 else { return [] }
        let chips = (shown.attribute(.koreChips, at: 0, effectiveRange: nil) as? DateChips)?.chips ?? []
        let pictures = (shown.attribute(.koreImages, at: 0, effectiveRange: nil) as? EmbedImages)?.inline ?? []
        return chips.filter { $0.tone != .tag && $0.tone != .mention }.map(\.index) + pictures.map(\.index)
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
        guard let line = tableLine(at: offset), let cells = cellsOnLine(line, caret: nil)?.map(\.words),
              !cells.contains(where: { offset >= $0.location && offset <= NSMaxRange($0) }) else { return offset }
        return isForward ? cells.first { $0.location >= offset }?.location ?? cells.last.map(NSMaxRange) ?? offset
            : cells.last { NSMaxRange($0) <= offset }.map(NSMaxRange) ?? cells[0].location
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
        return CellPairs(in: cell.cell, of: textStorage.mutableString).out(of: offset)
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
        let edit = CellPairs(in: cells[index].cell, of: text).deleting(asked, in: text)
        return edit.range == range && edit.text.isEmpty ? nil : edit
    }
}
