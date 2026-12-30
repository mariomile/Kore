import UIKit

extension NoteTextView {
    /// A table row drawn as cells: where it starts in the text, and its cells'
    /// top-left in this view.
    struct RowInCells {
        let cells: TableCells
        let start: Int
        let origin: CGPoint
    }

    /// The row that holds a caret at `offset`, when its words wrap.
    func rowInCells(at offset: Int) -> RowInCells? {
        guard let line = tableLine(at: offset), MarkdownStyler.tableRow(at: line.location, in: textStorage)?.cells != nil,
              let manager = textLayoutManager, let place = manager.location(manager.documentRange.location, offsetBy: line.location) else { return nil }
        return (manager.textLayoutFragment(for: place) as? MarkerFragment).flatMap(rowInCells)
    }

    private func rowInCells(_ fragment: MarkerFragment) -> RowInCells? {
        guard let manager = textLayoutManager, let cells = fragment.card?.cells, let origin = fragment.cellsOrigin else { return nil }
        let frame = fragment.layoutFragmentFrame
        return RowInCells(cells: cells, start: manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location),
                          origin: CGPoint(x: textContainerInset.left + frame.minX + origin.x, y: textContainerInset.top + frame.minY + origin.y))
    }

    /// The table row whose line holds a caret at `offset`.
    func tableLine(at offset: Int) -> NSRange? {
        let text = textStorage.mutableString
        // At the end of a note with no last newline the caret is on its last line.
        let isAtEnd = offset == text.length && offset > 0 && text.character(at: offset - 1) != 10
        let place = isAtEnd ? offset - 1 : offset
        guard place >= 0, MarkdownStyler.tableRow(at: place, in: textStorage) != nil else { return nil }
        return text.paragraphRange(for: NSRange(location: place, length: 0))
    }

    /// The caret at `offset` of a row whose words wrap, on the words drawn
    /// there; with no width when its table is scrolled away from it.
    func caretInCells(at offset: Int, width: CGFloat) -> CGRect? {
        guard let row = rowInCells(at: offset) else { return nil }
        var caret = row.cells.caret(at: offset - row.start)
        caret.size.width = width
        if let scroll = row.cells.scroll {
            caret.origin.x -= scroll.offset
            if caret.minX < -1 || caret.minX > scroll.width + 1 {
                caret.origin.x = min(max(0, caret.minX), scroll.width)
                caret.size.width = 0
            }
        }
        return caret.offsetBy(dx: row.origin.x, dy: row.origin.y)
    }

    /// The first line of the words in `range`, drawn in a cell, for the bars
    /// and the input methods that stand beside them.
    func firstRectInCells(_ range: UITextRange) -> CGRect? {
        let start = offset(from: beginningOfDocument, to: range.start), length = offset(from: range.start, to: range.end)
        guard length > 0 else { return caretInCells(at: start, width: 0) }
        guard let row = rowInCells(at: start) else { return nil }
        return row.cells.rects(of: NSRange(location: start - row.start, length: length)).first?.offsetBy(dx: row.origin.x, dy: row.origin.y)
    }

    /// The place in the text of what is drawn at `point` in a table row whose
    /// words wrap; nil anywhere else.
    func placeInCells(at point: CGPoint) -> UITextPosition? {
        guard let manager = textLayoutManager else { return nil }
        let inText = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        guard let fragment = manager.textLayoutFragment(for: inText) as? MarkerFragment, let row = rowInCells(fragment) else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard inText.y >= frame.minY, inText.y < frame.maxY,
              let offset = row.cells.offset(at: CGPoint(x: point.x - row.origin.x, y: point.y - row.origin.y)) else { return nil }
        return position(from: beginningOfDocument, offset: outOfMarks(row.start + offset))
    }

    /// `position`, found at `point`, among the words of the cell that `point`
    /// is in: a row whose cells fit on one line is text, with the pipes and the
    /// spaces of its cells out of sight. Nil anywhere else.
    func placeInRow(_ position: UITextPosition, at point: CGPoint) -> UITextPosition? {
        let offset = offset(from: beginningOfDocument, to: position)
        guard let line = tableLine(at: offset), let card = MarkdownStyler.tableRow(at: line.location, in: textStorage), card.cells == nil,
              let cells = cellsOnLine(line, caret: nil), !card.columns.isEmpty else { return nil }
        let x = point.x - textContainerInset.left - textContainer.lineFragmentPadding
        let column = card.columns.dropLast().lastIndex { $0 <= x } ?? 0
        // In a column the row has no cell for, past its last pipe: a letter opens one there.
        let end = NSMaxRange(cells[cells.count - 1].cell), text = textStorage.mutableString
        if column >= cells.count, end < NSMaxRange(line), text.character(at: end) == 124 { return self.position(from: beginningOfDocument, offset: end + 1) }
        let words = cells[min(column, cells.count - 1)].words
        return self.position(from: beginningOfDocument, offset: outOfMarks(min(max(offset, words.location), NSMaxRange(words))))
    }

    /// `rects` with the table rows whose words wrap: words inside one row
    /// where they are drawn, a longer selection over each row it reaches whole.
    /// TextKit only knows the folded line under them.
    func overCells(_ rects: [UITextSelectionRect], for range: UITextRange) -> [UITextSelectionRect] {
        let start = offset(from: beginningOfDocument, to: range.start)
        let selected = NSRange(location: start, length: offset(from: range.start, to: range.end))
        var rows: [Int] = []
        textStorage.enumerateAttribute(.koreCard, in: selected) { value, run, _ in
            if (value as? CardPart)?.cells != nil { rows.append(run.location) }
        }
        guard !rows.isEmpty, let manager = textLayoutManager else { return rects }
        let text = textStorage.string as NSString
        var rects = rects
        // The folded lines, down the page as the rows are.
        var folded = rects.indices.filter { rects[$0].rect.height < 1 }.sorted { rects[$0].rect.midY < rects[$1].rect.midY }[...]
        for row in rows {
            let paragraph = text.paragraphRange(for: NSRange(location: row, length: 0))
            guard let place = manager.location(manager.documentRange.location, offsetBy: paragraph.location),
                  let fragment = manager.textLayoutFragment(for: place) as? MarkerFragment, let cells = fragment.card?.cells, let origin = fragment.cellsOrigin else { continue }
            let corner = CGPoint(x: fragment.layoutFragmentFrame.minX + textContainerInset.left, y: fragment.layoutFragmentFrame.minY + textContainerInset.top)
            if NSMaxRange(selected) < NSMaxRange(paragraph), selected.location >= paragraph.location {
                let words = cells.rects(of: NSRange(location: selected.location - paragraph.location, length: selected.length))
                    .map { $0.offsetBy(dx: corner.x + origin.x, dy: corner.y + origin.y) }
                // An end scrolled off the page has no handle there.
                let last = selected.length - 1, start = selected.location - paragraph.location
                let isStartShown = cells.scroll == nil || !cells.rects(of: NSRange(location: start, length: 1)).isEmpty
                let isEndShown = cells.scroll == nil || !cells.rects(of: NSRange(location: start + last, length: 1)).isEmpty
                if words.isEmpty { return cells.scroll == nil ? rects : [] }
                return words.enumerated().map { DrawnSelectionRect($1, isFirst: $0 == 0 && isStartShown, isLast: $0 == words.count - 1 && isEndShown) }
            }
            guard let grid = fragment.gridFrame?.offsetBy(dx: corner.x, dy: corner.y) else { continue }
            folded = folded.drop { rects[$0].rect.midY <= grid.minY }
            if let own = folded.first, rects[own].rect.midY < grid.maxY {
                rects[own] = MovedSelectionRect(rects[own], frame: grid)
            } else {
                rects.append(DrawnSelectionRect(grid))
            }
        }
        return rects
    }
}

/// A stretch of a selection drawn where TextKit has no line of its own.
final class DrawnSelectionRect: UITextSelectionRect {
    private let frame: CGRect
    private let isFirst: Bool
    private let isLast: Bool

    init(_ frame: CGRect, isFirst: Bool = false, isLast: Bool = false) {
        self.frame = frame
        self.isFirst = isFirst
        self.isLast = isLast
        super.init()
    }

    override var rect: CGRect { frame }
    override var writingDirection: NSWritingDirection { .natural }
    override var containsStart: Bool { isFirst }
    override var containsEnd: Bool { isLast }
    override var isVertical: Bool { false }
}
