import AppKit

/// Where the caret stands on a line: its column, and never before the words.
extension MacNoteTextView {
    /// The column up and down keep from the caret at `caret`: its own, or the
    /// one they came with over a shorter line.
    func columnForArrows(from caret: Int) -> CGFloat? {
        if let known = arrowColumn, known.caret == caret { return known.x }
        return glyphRect(for: NSRange(location: caret, length: 0))?.minX
    }

    /// The place nearest to `column` on the last row of the line ending at
    /// `edge`, or on the first row of the one starting there.
    func place(at column: CGFloat, _ edge: Int) -> Int {
        if let place = placeInCells(at: column, edge) { return place }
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
        if isPressing, proposed.length > 0 { return wordsPressed(proposed) }
        guard isRestoring || (proposed.length == 0 && (isPressing || arrow != nil)),
              let words = firstWord(after: proposed.location), NSMaxRange(proposed) <= words else { return seen(proposed) }
        return NSRange(location: words, length: 0)
    }

    /// What a double click or a drag takes of a line: never the marker out of
    /// sight before its words, nor a mark without the one it goes with.
    func wordsPressed(_ proposed: NSRange) -> NSRange {
        guard !(string as NSString).substring(with: proposed).contains(where: \.isNewline) else { return proposed }
        let start = firstWord(after: proposed.location) ?? proposed.location
        guard start < NSMaxRange(proposed) else { return NSRange(location: start, length: 0) }
        let taken = wholePairs(in: NSRange(location: start, length: NSMaxRange(proposed) - start))
        return taken.length > 0 ? taken : NSRange(location: seenPlace(start), length: 0)
    }

    /// Where an arrow or a press puts the caret among marks out of sight.
    private func seen(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0, isPressing || arrow != nil else { return proposed }
        return NSRange(location: seenPlace(proposed.location), length: 0)
    }
}
