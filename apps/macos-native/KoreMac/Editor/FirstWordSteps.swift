import AppKit

/// A step left or right from a line's first word, a letter or a word long.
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

    func isRightToLeft(at offset: Int) -> Bool { NoteLine(at: offset, in: string as NSString).isRightToLeft }

    /// Whether `offset` is where the words start after a marker out of sight.
    func isFirstWord(_ offset: Int) -> Bool { offset > 0 && firstWord(after: offset - 1) == offset }

    /// False when the caret is not at the first word after a marker out of
    /// sight: AppKit takes that step.
    private func step(forward: Bool, by reach: Reach) -> Bool {
        let caret = selectedRange()
        guard caret.length == 0, isFirstWord(caret.location) else { return false }
        if let next = place(forward: forward, from: caret.location, by: reach) {
            setSelectedRange(NSRange(location: next, length: 0))
            scrollRangeToVisible(selectedRange())
        }
        return true
    }

    /// Where a step from the first word at `offset` goes; none where the
    /// text ends, or before the first line of the note or of its zoom.
    func place(forward: Bool, from offset: Int, by reach: Reach) -> Int? {
        forward ? place(after: offset, by: reach) : place(above: offset, by: reach)
    }

    private func place(after offset: Int, by reach: Reach) -> Int? {
        let text = string as NSString
        guard offset < text.length else { return nil }
        guard reach == .word else { return NSMaxRange(text.rangeOfComposedCharacterSequence(at: offset)) }
        return word(in: NSRange(location: offset, length: text.length - offset)).map(NSMaxRange) ?? text.length
    }

    /// None on the first line of the note, or of the block it is zoomed into.
    private func place(above offset: Int, by reach: Reach) -> Int? {
        let line = BlockModel.line(at: offset, in: string as NSString)
        let first = styler?.zoom?.location ?? styler?.frontmatter.map(NSMaxRange) ?? 0
        guard line.location > first else { return nil }
        guard reach == .word else { return line.location - 1 }
        return word(in: NSRange(location: first, length: line.location - first), last: true)?.location ?? first
    }

    /// The first word in `range`, or its last.
    private func word(in range: NSRange, last: Bool = false) -> NSRange? {
        var found: NSRange?
        (string as NSString).enumerateSubstrings(in: range, options: last ? [.byWords, .substringNotRequired, .reverse] : [.byWords, .substringNotRequired]) { _, word, _, stop in
            found = word
            stop.pointee = true
        }
        return found
    }
}
