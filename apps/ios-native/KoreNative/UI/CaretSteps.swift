import UIKit

/// A hardware keyboard's arrow that UIKit carries out: the way it moves the
/// caret. A class, as the text view that keeps it starts zeroed (see `turns`).
final class Arrow {
    enum Reach { case letter, paragraph, end }

    let isForward: Bool
    let reach: Reach
    /// With ⌥ left and right go by word.
    let isByWord: Bool
    /// The selection it found.
    var start: NSRange

    /// Nil for one with Shift, and for up and down alone (`goToRow`).
    init?(_ key: UIKey?, from start: NSRange) {
        guard let key, !key.modifierFlags.contains(.shift) else { return nil }
        let isVertical = [.keyboardUpArrow, .keyboardDownArrow].contains(key.keyCode)
        guard isVertical || [.keyboardLeftArrow, .keyboardRightArrow].contains(key.keyCode) else { return nil }
        isForward = [.keyboardDownArrow, .keyboardRightArrow].contains(key.keyCode)
        isByWord = !isVertical && key.modifierFlags.contains(.alternate)
        if key.modifierFlags.contains(.command) { reach = .end }
        else if !isVertical { reach = .letter }
        else if key.modifierFlags.contains(.alternate) { reach = .paragraph }
        else { return nil }
        self.start = start
    }
}

/// The column that up and down came with, and where they left the caret.
final class KeptColumn {
    let selection: NSRange, x: CGFloat
    init(selection: NSRange, x: CGFloat) { (self.selection, self.x) = (selection, x) }
}

/// Where an arrow leaves the caret: never on a line out of sight, and a
/// divider, a picture or a card is selected whole (`CaretMap`).
extension NoteEditor.Coordinator {
    /// Up and down, a row at a time. UIKit counts its rows from where it left
    /// the caret itself, not from where the last step went on to.
    func goToRow(isDown: Bool, in view: NoteTextView) {
        let text = view.textStorage.string as NSString, selection = view.selectedRange, map = caretMap(of: text, in: view)
        let column = view.column(of: selection)
        let caret = isDown && !map.isThing(selection) ? NSMaxRange(selection) : selection.location
        let next: NSRange
        if !map.isThing(selection), let place = view.row(from: caret, isDown: isDown, at: column, in: text) {
            next = NSRange(location: place, length: 0)
        } else if let stop = map.isThing(selection) ? map.stop(at: caret, from: selection, forward: isDown) : map.stop(beyond: NSRange(location: caret, length: 0), forward: isDown) {
            next = stop.isThing ? stop.range : NSRange(location: view.place(on: stop.range, at: column, first: isDown), length: 0)
        } else {
            let line = ImageAtoms.content(of: text.lineRange(for: NSRange(location: caret, length: 0)), in: text)
            next = NSRange(location: isDown ? NSMaxRange(line) : line.location, length: 0)
        }
        view.selectedRange = next
        view.keptColumn = KeptColumn(selection: view.selectedRange, x: column)
        view.revealCaret()
    }

    /// True when the caret an arrow just moved went on from where it was.
    func goOn(in textView: UITextView) -> Bool {
        guard let view = textView as? NoteTextView, let arrow = view.arrow, view.markedTextRange == nil,
              view.selectedRange.length == 0, view.selectedRange != arrow.start else { return false }
        let start = arrow.reach == .end ? NSRange() : arrow.start
        let place = view.selectedRange.location
        let map = caretMap(of: view.textStorage.string as NSString, in: view)
        var next = view.selectedRange
        if let inTable = view.step(arrow, on: map) {
            next = inTable
        } else if let stop = map.stop(at: place, from: start, forward: arrow.isForward) {
            let isAtEnd = arrow.reach == .paragraph ? arrow.isForward : stop.range.location < place
            next = stop.isThing ? stop.range : NSRange(location: isAtEnd ? NSMaxRange(stop.range) : stop.range.location, length: 0)
        }
        if next.length == 0 { next.location = view.placeInWords(next.location, isForward: arrow.isForward) }
        guard next != view.selectedRange else {
            arrow.start = next
            return false
        }
        view.selectedRange = next
        // A held key moves on from where this step ends.
        arrow.start = view.selectedRange
        view.arrow = arrow
        view.revealCaret()
        return true
    }

    /// Where a caret put on a line out of sight goes: a finger that came down
    /// on one meant the words over it. A thing there keeps the caret at its end,
    /// to write under it. Nil where the caret stands well, and on a table's
    /// dashes while they are written. (No arrow is asked: `goOn` moved it.)
    func offUnseen(_ caret: Int, in view: NoteTextView) -> Int? {
        let text = view.textStorage.string as NSString, line = text.lineRange(for: NSRange(location: caret, length: 0))
        let isWritten = lastSelection.map { NSLocationInRange($0.location, line) || $0.location == NSMaxRange(line) && $0.location == text.length } ?? false
        guard view.markedTextRange == nil, !isWritten, view.isTapped(on: line) || EditorSyntax.table(text, line)?.row == 1 else { return nil }
        let map = caretMap(of: text, in: view)
        guard map.line(at: caret) == .unseen, let stop = map.stop(pressedAt: caret) else { return nil }
        let isAbove = stop.isThing || stop.range.location < caret
        return view.placeInWords(isAbove ? NSMaxRange(stop.range) : stop.range.location, isForward: !isAbove)
    }

    private func caretMap(of text: NSString, in view: NoteTextView) -> CaretMap {
        let start = styler.textStart ?? 0
        return CaretMap(text: text, fences: fences, shown: styler.zoom ?? NSRange(location: start, length: text.length - start),
                        thing: { [weak self] line in self?.thing(line, in: view) }, fold: { [styler] in styler.fold(hiding: $0) })
    }

    /// What `line` draws as one thing; a link only once its card is there.
    private func thing(_ line: NSRange, in view: NoteTextView) -> CaretMap.Line? {
        let text = view.textStorage.string as NSString
        if let post = PostBlock.at(line.location, in: text)?.range { return .closed(post) }
        guard let drawn = CaretMap.Line.drawn(line, in: text), !NoteLine(line, in: text).isLiteral else { return nil }
        let isAddress = EditorSyntax.cardURL(text.substring(with: ImageAtoms.content(of: line, in: text))) != nil
        return isAddress && view.textStorage.attribute(.koreLinkCard, at: line.location, effectiveRange: nil) == nil ? nil : drawn
    }
}

private extension CaretMap {
    /// Whether `selection` is a thing taken whole.
    func isThing(_ selection: NSRange) -> Bool {
        guard selection.length > 0 else { return false }
        return switch line(at: selection.location) {
        case .things(let things): things.contains(selection)
        case .closed(let block): block == selection
        default: false
        }
    }
}

private extension NoteTextView {
    /// The column up and down keep: the one they came with, over a shorter
    /// line or a picture, or the caret's own.
    func column(of selection: NSRange) -> CGFloat {
        if let keptColumn, keptColumn.selection == selection { return keptColumn.x }
        return position(from: beginningOfDocument, offset: selection.location).map { caretRect(for: $0).midX } ?? 0
    }

    /// The place at `column` a row under or over the caret, in a line that wraps.
    func row(from caret: Int, isDown: Bool, at column: CGFloat, in text: NSString) -> Int? {
        if let row = rowInCells(at: caret) {
            return row.cells.place(from: caret - row.start, isDown: isDown, at: column - row.origin.x).map { outOfMarks(row.start + $0) }
        }
        let words = ImageAtoms.content(of: text.lineRange(for: NSRange(location: caret, length: 0)), in: text)
        guard let start = position(from: beginningOfDocument, offset: words.location), let end = position(from: start, offset: words.length),
              let at = position(from: beginningOfDocument, offset: caret), let range = textRange(from: start, to: end) else { return nil }
        let row = caretRect(for: at)
        guard let place = closestPosition(to: CGPoint(x: column, y: isDown ? row.maxY + row.height / 2 : row.minY - row.height / 2), within: range) else { return nil }
        let found = caretRect(for: place)
        return (isDown ? found.minY >= row.maxY - 1 : found.maxY <= row.minY + 1) ? offset(from: beginningOfDocument, to: place) : nil
    }

    /// The place on `line` nearest to `column`, on its first row or its last.
    func place(on line: NSRange, at column: CGFloat, first: Bool) -> Int {
        if let row = rowInCells(at: line.location) {
            return outOfMarks(row.start + (row.cells.offset(at: CGPoint(x: column - row.origin.x, y: first ? 0 : row.cells.height)) ?? 0))
        }
        guard let start = position(from: beginningOfDocument, offset: line.location),
              let end = position(from: start, offset: line.length), let range = textRange(from: start, to: end),
              let place = closestPosition(to: CGPoint(x: column, y: caretRect(for: first ? start : end).midY), within: range) else { return first ? line.location : NSMaxRange(line) }
        if let cell = placeInRow(place, at: CGPoint(x: column, y: caretRect(for: place).midY)) { return offset(from: beginningOfDocument, to: cell) }
        return offset(from: beginningOfDocument, to: place)
    }
}
