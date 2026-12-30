import AppKit

/// A table row whose words wrap inside their columns (`TableCells`): TextKit
/// knows only the folded line under them, so a click, a link's frame, the
/// caret and the selection's tone find them here.
extension MacNoteTextView {
    /// The row's fragment at `point`, and where its cells start in this view.
    private func cells(at point: NSPoint) -> (row: TableCells, start: Int, origin: CGPoint)? {
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let line = self.fragment(at: local) as? MacMarkerFragment, local.y >= line.drawnFrame.minY, local.y < line.drawnFrame.maxY else { return nil }
        return cells(of: line)
    }

    private func cells(of fragment: MacMarkerFragment) -> (row: TableCells, start: Int, origin: CGPoint)? {
        guard let row = fragment.cells, let origin = fragment.cellsOrigin, let content = textLayoutManager?.textContentManager else { return nil }
        let frame = fragment.layoutFragmentFrame
        return (row, content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location),
                CGPoint(x: textContainerOrigin.x + frame.minX + origin.x, y: textContainerOrigin.y + frame.minY + origin.y))
    }

    override func characterIndexForInsertion(at point: NSPoint) -> Int {
        guard let (row, start, origin) = cells(at: point),
              let offset = row.offset(at: CGPoint(x: point.x - origin.x, y: point.y - origin.y)) else { return super.characterIndexForInsertion(at: point) }
        return start + offset
    }

    /// The cells of the row at `location`, as it is styled: nothing is laid out to answer.
    func tableCells(at location: Int) -> TableCells? {
        tableRow(at: location)?.cells
    }

    /// The row holding `range`, when it is drawn in cells.
    private func cells(holding range: NSRange) -> (row: TableCells, start: Int, origin: CGPoint)? {
        guard range.location <= (string as NSString).length else { return nil }
        // A caret at the end of the note's last line is on it too.
        let start = BlockModel.line(at: range.location, in: string as NSString).location
        guard tableCells(at: start) != nil,
              let layout = textLayoutManager, let content = layout.textContentManager,
              let place = content.location(content.documentRange.location, offsetBy: start) else { return nil }
        layout.ensureLayout(for: NSTextRange(location: place))
        guard let line = layout.textLayoutFragment(for: place) as? MacMarkerFragment else { return nil }
        return cells(of: line)
    }

    /// A caret at `offset` among words drawn in a cell, with no width; at the
    /// page's edge when its table is scrolled away from it.
    private func cellCaret(at offset: Int) -> (rect: NSRect, isInSight: Bool)? {
        guard let (row, start, origin) = cells(holding: NSRange(location: offset, length: 0)) else { return nil }
        var caret = row.caret(at: offset - start), isInSight = true
        if let scroll = row.scroll {
            let left = caret.minX - scroll.offset
            isInSight = left > -1 && left < scroll.width + 1
            caret.origin.x = min(max(0, left), scroll.width)
        }
        return (caret.offsetBy(dx: origin.x, dy: origin.y), isInSight)
    }

    /// The caret among words drawn in a cell: with no height where its table is
    /// scrolled away from it, for no caret to show.
    func caretInCells() -> NSRect? {
        guard let (rect, isInSight) = cellCaret(at: selectedRange().location) else { return nil }
        return NSRect(x: rect.minX, y: rect.minY, width: 1, height: isInSight ? rect.height : 0)
    }

    /// The place a line over or under the one at `offset`, inside its own cell.
    func placeInCell(from offset: Int, isDown: Bool, at column: CGFloat) -> Int? {
        guard let (row, start, origin) = cells(holding: NSRange(location: offset, length: 0)) else { return nil }
        return row.place(from: offset - start, isDown: isDown, at: column - origin.x).map { start + $0 }
    }

    /// The place nearest to `column` on the last line of the cells of the row
    /// ending at `edge`, or on the first line of those of the one starting there.
    func placeInCells(at column: CGFloat, _ edge: Int) -> Int? {
        guard let (row, start, origin) = cells(holding: NSRange(location: edge, length: 0)) else { return nil }
        return row.offset(at: CGPoint(x: column - origin.x, y: edge == start ? 0 : row.height)).map { start + $0 }
    }

    /// Where an input method's window, the bar over a selection and AppKit's
    /// own caret look for the words.
    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let window, let rect = cellRects(for: range).first else { return super.firstRect(forCharacterRange: range, actualRange: actualRange) }
        actualRange?.pointee = range
        return window.convertToScreen(convert(rect, to: nil))
    }

    /// A box for each line of the words in `range`, when they are drawn in a
    /// cell; the caret's place when it holds none.
    func cellRects(for range: NSRange) -> [NSRect] {
        if range.length == 0 { return cellCaret(at: range.location).map { [$0.rect] } ?? [] }
        guard let (row, start, origin) = cells(holding: range) else { return [] }
        return row.rects(of: NSRange(location: range.location - start, length: range.length)).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }

    /// The words of `range` in one row drawn in cells, cell by cell: a box
    /// per line, as tall as the letters. Nil in any other line.
    func cellBoxes(for range: NSRange) -> [NSRect]? {
        guard let (row, start, origin) = cells(holding: range) else { return nil }
        return row.letterRects(of: NSRange(location: range.location - start, length: range.length)).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }

    /// A press on a cell's words puts the caret among them, two take the word
    /// and three the row; a drag selects on from there, and with ⇧ the
    /// selection reaches the press. TextKit would answer with the folded
    /// line's end.
    func pressInCells(_ event: NSEvent, at point: NSPoint) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control]), cells(at: point) != nil else { return false }
        window?.makeFirstResponder(self)
        let granularity: NSSelectionGranularity = switch event.clickCount {
        case 1: .selectByCharacter
        case 2: .selectByWord
        default: .selectByParagraph
        }
        let reached = { (index: Int) in self.selectionRange(forProposedRange: NSRange(location: index, length: 0), granularity: granularity) }
        let place = characterIndexForInsertion(at: point), old = selectedRange()
        let held = event.modifierFlags.contains(.shift)
            ? NSRange(location: place < old.location ? NSMaxRange(old) : old.location, length: 0)
            : reached(place)
        var selection = NSUnionRange(held, reached(place))
        setSelectedRange(selection)
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type == .leftMouseDragged {
            let now = convert(next.locationInWindow, from: nil)
            guard hypot(now.x - point.x, now.y - point.y) > 3 else { continue }
            autoscroll(with: next)
            selection = NSUnionRange(held, reached(characterIndexForInsertion(at: now)))
            setSelectedRange(selection, affinity: .downstream, stillSelecting: true)
        }
        // Only a selection that is done brings up its bar.
        setSelectedRange(selection)
        return true
    }

    /// Whether the selection reaches a row drawn in cells.
    var selectsCells: Bool {
        let selected = selectedRange()
        guard selected.length > 0, let storage = textStorage, NSMaxRange(selected) <= storage.length else { return false }
        var found = false
        storage.enumerateAttribute(.macTable, in: selected) { value, _, stop in
            found = (value as? MacTableRow)?.cells != nil
            stop.pointee = ObjCBool(found)
        }
        return found
    }

    /// The selection's tone under the cells it reaches: the words inside one
    /// row, whole rows for a longer selection.
    func drawSelectedCells(in rect: NSRect) {
        guard selectsCells, let layout = textLayoutManager, let content = layout.textContentManager else { return }
        let selected = selectedRange()
        let isActive = window?.isKeyWindow == true && window?.firstResponder === self
        (isActive ? selectedTextAttributes[.backgroundColor] as? NSColor ?? .selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor).setFill()
        let top = self.fragment(at: CGPoint(x: 0, y: max(0, rect.minY - textContainerOrigin.y)))?.rangeInElement.location ?? content.documentRange.location
        layout.enumerateTextLayoutFragments(from: top, options: []) { fragment in
            let frame = fragment.drawnFrame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            guard frame.minY < rect.maxY else { return false }
            guard let line = fragment as? MacMarkerFragment, let (row, start, origin) = cells(of: line) else { return true }
            let paragraph = NSRange(location: start, length: content.offset(from: fragment.rangeInElement.location, to: fragment.rangeInElement.endLocation))
            let reached = NSIntersectionRange(selected, paragraph)
            guard reached.length > 0 else { return true }
            if reached == selected, reached.length < paragraph.length {
                for words in row.rects(of: NSRange(location: reached.location - start, length: reached.length)) { words.offsetBy(dx: origin.x, dy: origin.y).fill() }
            } else {
                NSRect(x: origin.x, y: frame.minY, width: styler?.columnWidth ?? frame.width, height: frame.height).fill()
            }
            return true
        }
    }
}
