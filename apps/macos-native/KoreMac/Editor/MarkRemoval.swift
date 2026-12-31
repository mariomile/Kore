import AppKit

/// A delete among the marks the page keeps out of sight (`InlineMark`).
extension MacNoteTextView {
    /// Nil where no mark is out of sight on the line of `range`, over more than
    /// one line, where blocks go whole, and over several cells (`TableKeys`).
    func markRemoval(of range: NSRange) -> BlockGaps.Edit? {
        let text = string as NSString, letters = withoutMarks(range)
        guard hidesMarks(at: range.location), session?.blockMode != true, letters.length > 0, TableKeys.clearing(range, in: text) == nil,
              !text.substring(with: letters).contains(where: \.isNewline) else { return nil }
        let marks = pairs(in: text.lineRange(for: letters)).map { InlineMark(range: $0.mark, whole: $0.whole, closes: $0.closes) }
        return marks.isEmpty ? nil : InlineMark.deleting(range, among: marks, in: text)
    }

    /// Before a delete key does its work: the caret goes past the marks beside
    /// it, and what goes with them is selected for the key. True when marks
    /// stay in between, and all of it is done here.
    func takeMarks(toDelete command: String) -> Bool {
        guard command.hasPrefix("delete"), isEditable, hidesMarks(at: selectedRange().location), substitution == nil, !hasMarkedText() else { return false }
        let selected = selectedRange()
        if selected.length > 0 {
            guard let removal = markRemoval(of: selected) else { return false }
            return take(removal)
        }
        let forward = command == "deleteForward:" || command == "deleteWordForward:", byWord = command.hasPrefix("deleteWord")
        guard forward || byWord || ["deleteBackward:", "deleteBackwardByDecomposingPreviousCharacter:"].contains(command) else { return false }
        let from = forward ? afterMarks(selected.location) : beforeMarks(selected.location)
        if let end = place(forward: forward, from: from, by: byWord ? .word : .letter) {
            let asked = NSRange(location: min(from, end), length: abs(end - from))
            // The marks past a table cell's edge are another cell's.
            let deleted = TableKeys.deleting(asked, from: from, in: string as NSString)?.range ?? asked
            if deleted == lineBreakInCell(beside: from, forward: forward) {
                setSelectedRange(deleted)
                return false
            }
            if let removal = markRemoval(of: deleted), removal.range != deleted || !removal.text.isEmpty || holdsMarks(deleted) { return take(removal) }
        }
        if from != selected.location { setSelectedRange(NSRange(location: from, length: 0)) }
        return false
    }

    private func take(_ removal: BlockGaps.Edit) -> Bool {
        guard !removal.text.isEmpty else {
            if removal.range != selectedRange() { setSelectedRange(removal.range) }
            return false
        }
        type(removal.text, in: removal.range, caret: removal.caret)
        return true
    }
}
