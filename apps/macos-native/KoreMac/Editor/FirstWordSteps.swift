import AppKit

/// A step left or right from a line's first word, over marks out of sight
/// (`HiddenMarks`) or between a table's cells (`CellSteps`), a letter or a
/// word long.
///
/// The characters of a marker out of sight stand on top of the line's first
/// letters, so the place AppKit finds next to that word, by where it is drawn,
/// is often one inside the marker, and the caret never left it. From there the
/// step follows the text instead: forward into the words, back to the end of
/// the line above or, by a word, to the last word before this line.
extension MacNoteTextView {
    enum Reach { case letter, word }

    override func moveForward(_ sender: Any?) {
        if !step(forward: true, by: .letter) { super.moveForward(sender) }
    }

    override func moveBackward(_ sender: Any?) {
        if !step(forward: false, by: .letter) { super.moveBackward(sender) }
    }

    override func moveRight(_ sender: Any?) {
        if !step(forward: !isOnRightToLeftLine, by: .letter) { super.moveRight(sender) }
    }

    override func moveLeft(_ sender: Any?) {
        if !step(forward: isOnRightToLeftLine, by: .letter) { super.moveLeft(sender) }
    }

    override func moveWordForward(_ sender: Any?) {
        if !step(forward: true, by: .word) { super.moveWordForward(sender) }
    }

    override func moveWordBackward(_ sender: Any?) {
        if !step(forward: false, by: .word) { super.moveWordBackward(sender) }
    }

    override func moveWordRight(_ sender: Any?) {
        if !step(forward: !isOnRightToLeftLine, by: .word) { super.moveWordRight(sender) }
    }

    override func moveWordLeft(_ sender: Any?) {
        if !step(forward: isOnRightToLeftLine, by: .word) { super.moveWordLeft(sender) }
    }

    private var isOnRightToLeftLine: Bool { isRightToLeft(at: selectedRange().location) }

    /// A table's row runs from the left, whatever its words are.
    func isRightToLeft(at offset: Int) -> Bool {
        let line = NoteLine(at: offset, in: string as NSString)
        guard line.isRightToLeft, let textStorage, offset < textStorage.length else { return line.isRightToLeft }
        return textStorage.attribute(.macTable, at: offset, effectiveRange: nil) == nil
    }

    /// Whether `offset` is where the words start after a marker out of sight.
    func isFirstWord(_ offset: Int) -> Bool { offset > 0 && firstWord(after: offset - 1) == offset }

    /// False when nothing is out of sight where the caret goes: AppKit takes
    /// that step.
    private func step(forward: Bool, by reach: Reach) -> Bool {
        let caret = selectedRange()
        guard caret.length == 0 else { return false }
        let next: Int?
        if let cell = placeInCells(forward: forward, from: caret.location) {
            next = reach == .letter || cell == caret.location ? cell : wordShown(forward: forward, from: caret.location) ?? cell
            // Onto a picture's line the picture is selected, as from beside it.
            if forward, picturesAreBlocks, let next, let picture = ImageAtoms.pictureLine(at: next, in: string as NSString)?.atoms.first {
                setSelectedRange(picture.range)
                scrollRangeToVisible(picture.range)
                return true
            }
        } else {
            next = place(forward: forward, from: caret.location, by: reach)
            guard isOwnStep(from: caret.location, to: next) else { return false }
        }
        if let next {
            setSelectedRange(NSRange(location: next, length: 0))
            scrollRangeToVisible(selectedRange())
        }
        return true
    }

    /// The end of the next word in the part of the note shown, or the start of
    /// the one before.
    private func wordShown(forward: Bool, from offset: Int) -> Int? {
        let first = styler?.zoom?.location ?? styler?.frontmatter.map(NSMaxRange) ?? 0, last = styler?.zoom.map(NSMaxRange) ?? (string as NSString).length
        return forward ? word(in: NSRange(location: offset, length: max(last - offset, 0))).map(NSMaxRange)
            : word(in: NSRange(location: first, length: max(offset - first, 0)), last: true)?.location
    }

    /// Whether the step from `offset` to `next` (`place`) follows the text,
    /// not what is drawn.
    func isOwnStep(from offset: Int, to next: Int?) -> Bool {
        isFirstWord(offset) || isFirstWord(beforeMarks(offset)) || passesMarks(from: offset, to: next)
    }

    /// Where a step from `offset` goes by the text; none where the text ends,
    /// or before the first line of the note or of its zoom.
    func place(forward: Bool, from offset: Int, by reach: Reach) -> Int? {
        forward ? place(after: offset, by: reach) : place(before: offset, by: reach)
    }

    private func place(after offset: Int, by reach: Reach) -> Int? {
        let text = string as NSString
        guard offset < text.length else { return nil }
        if reach == .word { return word(in: NSRange(location: offset, length: text.length - offset)).map(NSMaxRange) ?? text.length }
        var letter = afterMarks(offset)
        // A line's `^id` is out of sight too: its words end before it.
        if let id = styler?.hiddenIdTail(at: letter, in: text), id.location == letter {
            guard NSMaxRange(id) < text.length else { return letter }
            letter = NSMaxRange(id)
        }
        return letter < text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: letter)) : letter
    }

    private func place(before offset: Int, by reach: Reach) -> Int? {
        let text = string as NSString, line = BlockModel.line(at: offset, in: text)
        let words = firstWord(after: line.location) ?? line.location, end = beforeMarks(offset)
        guard end > words else { return place(above: offset, by: reach) }
        guard reach == .word else { return text.rangeOfComposedCharacterSequence(at: end - 1).location }
        return word(in: NSRange(location: words, length: end - words), last: true)?.location ?? place(above: offset, by: reach) ?? words
    }

    /// None on the first line of the note, or of the block it is zoomed into.
    private func place(above offset: Int, by reach: Reach) -> Int? {
        let line = BlockModel.line(at: offset, in: string as NSString)
        let first = styler?.zoom?.location ?? styler?.frontmatter.map(NSMaxRange) ?? 0
        guard line.location > first else { return nil }
        guard reach == .word else { return line.location - 1 }
        return word(in: NSRange(location: first, length: line.location - first), last: true)?.location ?? first
    }

    /// The first word in `range`, or its last: one that can be seen, without
    /// the marks around it, and no line's `^id`.
    private func word(in range: NSRange, last: Bool = false) -> NSRange? {
        var found: NSRange?
        (string as NSString).enumerateSubstrings(in: range, options: last ? [.byWords, .substringNotRequired, .reverse] : [.byWords, .substringNotRequired]) { _, word, _, stop in
            let seen = self.withoutMarks(word)
            guard seen.length > 0, self.styler?.hiddenIdTail(at: word.location, in: self.string as NSString)?.contains(word.location) != true else { return }
            found = seen
            stop.pointee = true
        }
        return found
    }
}
