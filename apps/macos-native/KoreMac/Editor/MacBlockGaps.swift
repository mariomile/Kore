import AppKit

/// Where the caret stands around the room between two blocks (`BlockGaps`).
extension MacNoteTextView {
    /// An arrow never stops on a line out of sight, which would open under it:
    /// a key has just carried the caret from `before`, and it goes on until it
    /// is off one. Up and down keep their `column`, which such a line, with no
    /// words, would lose, and so would a table's row: the room between its
    /// cells hangs on a hidden pipe, and AppKit steps over it to the next cell.
    func passUnseenLines(from before: NSRange, column: CGFloat?) {
        let back = selectedRange().location <= before.location
        var last = before
        while selectedRange() != last, let line = unseenLine(at: selectedRange()), !waysOut(of: line).isEmpty {
            last = selectedRange()
            let edge = back ? line.location - 1 : NSMaxRange(line)
            setSelectedRange(NSRange(location: column.map { place(at: $0, edge) } ?? edge, length: 0))
        }
        let text = string as NSString, caret = selectedRange(), line = text.lineRange(for: caret)
        guard let column, caret.length == 0, line != text.lineRange(for: before), styler?.marks == .hide,
              inFence?(caret.location) != true, EditorSyntax.table(text, line) != nil else { return }
        setSelectedRange(NSRange(location: place(at: column, back ? MacMarkdownStyler.trimmingNewline(line, text).upperBound : line.location), length: 0))
    }

    /// Up from under a line that wraps, at `before`, goes on its last row. That
    /// row's start is also the end of the one above, where a caret with the
    /// wrong affinity is drawn.
    func standOnLastRow(from before: NSRange) {
        guard let arrow, !arrow.extends, let column = arrow.column, selectedRange().length == 0 else { return }
        let text = string as NSString, caret = selectedRange().location, line = text.lineRange(for: selectedRange())
        guard NSMaxRange(line) <= before.location, let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: line.location),
              let rows = manager.textLayoutFragment(for: start)?.textLineFragments, rows.count > 1, let last = rows.last else { return }
        let first = line.location + last.characterRange.location
        guard caret < first || caret == first && selectionAffinity == .upstream else { return }
        let end = MacMarkdownStyler.trimmingNewline(line, text).upperBound
        setSelectedRange(NSRange(location: place(at: column, end), length: 0), affinity: .downstream, stillSelecting: false)
    }

    /// The column up and down keep from the caret at `caret`: its own, or the
    /// one they came with over a shorter line.
    func columnForArrows(from caret: Int) -> CGFloat? {
        if let known = arrowColumn, known.caret == caret { return known.x }
        return glyphRect(for: NSRange(location: caret, length: 0))?.minX
    }

    /// The place nearest to `column` on the last row of the line ending at
    /// `edge`, or on the first row of the one starting there.
    func place(at column: CGFloat, _ edge: Int) -> Int {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: edge) else { return edge }
        manager.ensureLayout(for: NSTextRange(location: start))
        let text = string as NSString, line = text.lineRange(for: NSRange(location: edge, length: 0))
        guard let fragment = manager.textLayoutFragment(for: start), let last = fragment.textLineFragments.last,
              let row = edge == line.location ? fragment.textLineFragments.first : last else { return edge }
        // The end of a row that wraps is the start of the next one.
        let end = row === last ? MacMarkdownStyler.trimmingNewline(line, text).length : row.characterRange.upperBound - 1
        let left = textContainerOrigin.x + fragment.layoutFragmentFrame.minX + row.typographicBounds.minX
        var nearest = (place: edge, distance: CGFloat.infinity)
        for offset in stride(from: row.characterRange.location, through: end, by: 1) {
            let place = line.location + offset
            guard place == text.length || text.rangeOfComposedCharacterSequence(at: place).location == place else { continue }
            let distance = abs(left + row.locationForCharacter(at: offset).x - column)
            if distance < nearest.distance { nearest = (place, distance) }
        }
        return nearest.place
    }

    /// Where a press puts the caret: never on a line out of sight, which would
    /// open under the pointer, but at the end of the block above it, or at the
    /// start of the one below when the first is a post. Between two posts it
    /// opens, the one way to write there.
    func outOfBreak(_ proposed: NSRange) -> NSRange {
        guard let line = unseenLine(at: proposed), (string as NSString).lineRange(for: selectedRange()) != line else { return proposed }
        return waysOut(of: line).first ?? proposed
    }

    /// Where the words of the line at `offset` start, when `offset` is before
    /// them: in the spaces that only nest the line, or in a marker drawn as a
    /// dot, a box or a title, where a letter would break the block. With the
    /// syntax shown the marker is text like any other.
    func firstWord(after offset: Int) -> Int? {
        guard let styler else { return nil }
        let text = string as NSString, line = BlockModel.line(at: offset, in: text)
        let lead = line.location + styler.hiddenLead(of: line, in: text)
        let words = styler.marks == .hide && inFence?(offset) != true ? max(lead, NoteLine(at: offset, in: text).words) : lead
        return offset < words && (!closesPosts || PostBlock.at(offset, in: text) == nil) ? words : nil
    }

    /// Where an arrow, a press or an Undo puts the caret: never before a line's
    /// words, but at the first of them (`FirstWordSteps` goes on from there).
    /// Undo selects what it puts back: a marker alone is not selected either,
    /// or the next key would type over it, unseen.
    func outOfMarker(_ proposed: NSRange) -> NSRange {
        guard isRestoring || (proposed.length == 0 && (isPressing || arrow != nil)),
              let words = firstWord(after: proposed.location), NSMaxRange(proposed) <= words else { return seen(proposed) }
        return NSRange(location: words, length: 0)
    }

    /// Where an arrow or a press puts the caret among marks out of sight.
    private func seen(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0, isPressing || arrow != nil else { return proposed }
        return NSRange(location: seenPlace(proposed.location), length: 0)
    }

    /// Where an arrow or a press puts the caret: never in a folded section,
    /// which would open under it, but past it the way the arrow goes, or at
    /// the end of its title (a press, or a section that ends the note).
    func outOfFolds(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0 else { return proposed }
        return NSRange(location: pastFolds(proposed.location, back: isPressing || proposed.location < selectedRange().location), length: 0)
    }

    /// Where `caret` goes on to, back or forward, when a folded section hides it.
    func pastFolds(_ caret: Int, back: Bool) -> Int {
        guard let styler else { return caret }
        let text = string as NSString
        var caret = caret
        while let fold = styler.fold(hiding: caret, in: text) {
            let edge = back || fold.holds(caret: NSMaxRange(fold), in: text) ? fold.location - 1 : NSMaxRange(fold)
            caret = arrow?.column.map { place(at: $0, edge) } ?? edge
        }
        return caret
    }

    /// The end of the line above the unseen `line` and the start of the one
    /// below, but a post, which takes no caret.
    private func waysOut(of line: NSRange) -> [NSRange] {
        let text = string as NSString
        return [line.location - 1, NSMaxRange(line)].map { NSRange(location: $0, length: 0) }
            .filter { !closesPosts || PostBlock.snap($0, previous: $0, in: text, zoom: styler?.zoom) == $0 }
    }

    /// The line drawn with no height until the caret is on it, where a caret at
    /// `caret` stands: a block break or a table's `|---|` row, out of a folded section.
    func unseenLine(at caret: NSRange) -> NSRange? {
        let text = string as NSString
        guard caret.length == 0, caret.location <= text.length, inFence?(caret.location) != true,
              styler?.fold(hiding: caret.location, in: text) == nil else { return nil }
        let line = text.lineRange(for: caret)
        if BlockGaps.isBlank(text, line) { return BlockGaps.isBreak(line, in: text) ? line : nil }
        return styler?.marks == .hide && EditorSyntax.table(text, line)?.row == 1 ? line : nil
    }
}
