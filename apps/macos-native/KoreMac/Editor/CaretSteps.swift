import AppKit

/// Where an arrow or a press leaves the caret (`CaretMap`): never on a line out
/// of sight, and a divider, a card or a picture is selected whole.
extension MacNoteTextView {
    /// What the page shows, line by line; nil before it has a style.
    var caretMap: CaretMap? {
        guard let styler else { return nil }
        let text = string as NSString, start = styler.frontmatter.map(NSMaxRange) ?? 0
        return CaretMap(text: text, fences: styler.fences, shown: styler.zoom ?? NSRange(location: start, length: max(text.length - start, 0)),
                        hidesFences: styler.marks != .show, hidesDashes: styler.marks != .show,
                        thing: { [unowned self] in thing($0) }, fold: { styler.fold(hiding: $0, in: text) })
    }

    private func thing(_ line: NSRange) -> CaretMap.Line? {
        let text = string as NSString
        if closesPosts, let post = PostBlock.at(line.location, in: text) { return .closed(post.range) }
        if let solid = solidBlock(holding: line.location) { return .things([solid]) }
        // A press beside a picture stands after it, to write under it.
        guard picturesAreBlocks, !isPressing, inFence?(line.location) != true,
              let pictures = ImageAtoms.pictureLine(ImageAtoms.content(of: line, in: text), in: text) else { return nil }
        return .things(pictures.map(\.range))
    }

    /// The selection a key or a press makes of the place it found.
    func goneOn(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0 else { return proposed }
        guard let arrow else {
            guard isPressing else { return proposed }
            let place = pressed(proposed)
            return place.length == 0 ? NSRange(location: placePressed(place.location), length: 0) : place
        }
        guard !arrow.extends, let map = caretMap else { return proposed }
        if arrow.column != nil, let row = rowStep(from: arrow.isForward ? NSMaxRange(arrow.start) : arrow.start.location, on: map) { return row }
        guard let stop = staysOnRow(proposed.location) ? map.stop(beyond: arrow.start, forward: arrow.isForward)
                  : map.stop(at: proposed.location, from: arrow.isStep ? arrow.start : NSRange(), forward: arrow.isForward) else {
            return arrow.isStep ? proposed : NSRange(location: placeInWords(proposed.location, forward: !arrow.isForward), length: 0)
        }
        return stop.isThing ? stop.range : NSRange(location: place(on: stop, forward: stop.range.location >= proposed.location), length: 0)
    }

    /// Where up or down goes from `offset` among words drawn in a table's cells:
    /// a line on in the same cell, then the next row in the same column. AppKit
    /// knows only the row's folded line, and goes from there. Nil elsewhere.
    func rowStep(from offset: Int, on map: CaretMap) -> NSRange? {
        guard let arrow, let column = arrow.column, !cellRects(for: NSRange(location: offset, length: 0)).isEmpty else { return nil }
        if let place = placeInCell(from: offset, isDown: arrow.isForward, at: column) { return NSRange(location: seenPlace(place), length: 0) }
        guard let stop = map.stop(beyond: NSRange(location: offset, length: 0), forward: arrow.isForward) else { return NSRange(location: offset, length: 0) }
        return stop.isThing ? stop.range : NSRange(location: place(on: stop, forward: arrow.isForward), length: 0)
    }

    /// Whether up or down only went along the table's row it was on, as AppKit's
    /// do from its words to the room beside them.
    private func staysOnRow(_ place: Int) -> Bool {
        let text = string as NSString
        guard let arrow, arrow.column != nil, arrow.start.length == 0, styler?.marks != .show, inFence?(place) != true else { return false }
        let line = text.lineRange(for: arrow.start)
        return line == text.lineRange(for: NSRange(location: place, length: 0)) && EditorSyntax.table(text, line) != nil
    }

    /// Where a press leaves the caret. A line that opened for it stays open.
    func pressed(_ proposed: NSRange) -> NSRange {
        let text = string as NSString
        guard let map = caretMap, map.line(at: proposed.location) != .unseen || text.lineRange(for: selectedRange()) != text.lineRange(for: proposed),
              let stop = map.stop(pressedAt: proposed.location) else { return proposed }
        return stop.range.length == 0 || stop.isThing ? stop.range : NSRange(location: stop.range.location < proposed.location ? NSMaxRange(stop.range) : stop.range.location, length: 0)
    }

    /// Where the caret stands on a line it went on to: in the column that up
    /// and down keep, else at the end it came to first.
    func place(on stop: CaretMap.Stop, forward: Bool) -> Int {
        let edge = forward ? stop.range.location : NSMaxRange(stop.range)
        guard stop.range.length > 0, let column = arrow?.column else { return placeInWords(edge, forward: forward) }
        return place(at: column, edge)
    }

    /// `place`, past a marker out of sight.
    func words(on stop: CaretMap.Stop, forward: Bool) -> Int {
        let place = place(on: stop, forward: forward)
        return firstWord(after: place) ?? place
    }

    /// The end of the last line of code over the closing line the caret is on.
    var codeEndOverCaret: Int? {
        let caret = selectedRange()
        guard caret.length == 0 else { return nil }
        return caretMap?.closingLine(at: caret.location).map { $0.location - 1 }
    }

    /// Up and down keep their column in a table's row too: the room between its
    /// cells hangs on a hidden pipe, and AppKit steps over it to the next cell.
    /// The caret stands downstream: AppKit's default draws one at the start of
    /// a row that wrapped at the end of the row above.
    func keepColumnInTable(from before: NSRange) {
        let text = string as NSString, caret = selectedRange(), line = text.lineRange(for: caret)
        guard let arrow, let column = arrow.column, caret.length == 0, line != text.lineRange(for: before), styler?.marks != .show,
              inFence?(caret.location) != true, EditorSyntax.table(text, line) != nil else { return }
        let edge = arrow.isForward ? line.location : NSMaxRange(MacMarkdownStyler.trimmingNewline(line, text))
        setSelectedRange(NSRange(location: place(at: column, edge), length: 0), affinity: .downstream, stillSelecting: false)
    }

    /// A step may end where a page hides something, or beside it on a line out
    /// of sight (`aroundPages`): it goes on once more.
    func goOnPastPages(from before: NSRange) {
        let caret = selectedRange()
        guard let arrow, !arrow.extends, caret.length == 0, caret != before, caretMap?.line(at: caret.location) == .unseen else { return }
        setSelectedRange(caret, affinity: .downstream, stillSelecting: false)
    }
}

extension MacNoteTextView.Arrow {
    /// The key AppKit names `command`; nil when it moves no caret. `right` is
    /// back on a line that runs from the right.
    init?(_ command: String, from start: NSRange, column: CGFloat?, isRightToLeft: Bool) {
        guard command.hasPrefix("move") else { return nil }
        let isSideways = command.contains("Left") || command.contains("Right")
        let goesOn = ["Down", "Forward", "Right", "End"].contains { command.contains($0) } && !command.contains("LeftEnd")
        self.init(start: start, column: column, extends: command.hasSuffix("AndModifySelection:"), isForward: isSideways && isRightToLeft ? !goesOn : goesOn,
                  isStep: !command.contains("To"))
    }
}
