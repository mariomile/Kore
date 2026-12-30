import AppKit

/// What goes with letters that are deleted among hidden marks: the marks left
/// around nothing. A mark whose words are not all deleted stays, against them.
struct MarkRemoval {
    let range: NSRange
    /// The marks that stay, in the place of `range`, and the caret after it.
    let kept: String
    let caret: Int
}

extension MacNoteTextView {
    /// Nil where no mark is out of sight in or beside `range`, over more than
    /// one line, where blocks go whole, and over several cells (`TableKeys`).
    func markRemoval(of range: NSRange) -> MarkRemoval? {
        let text = string as NSString, letters = withoutMarks(range)
        guard hidesMarks(at: range.location), session?.blockMode != true, letters.length > 0, TableKeys.clearing(range, in: text) == nil,
              !text.substring(with: letters).contains(where: \.isNewline) else { return nil }
        let start = beforeMarks(letters.location), around = NSRange(location: start, length: afterMarks(NSMaxRange(letters)) - start)
        let found = pairs(in: around)
        guard !found.isEmpty else { return nil }
        var gone = letters, closing: [String] = [], opening: [String] = []
        for pair in found where NSUnionRange(pair.whole, around) == around { gone = NSUnionRange(gone, pair.mark) }
        for pair in found where NSUnionRange(pair.whole, around) != around && NSUnionRange(pair.mark, gone) == gone {
            if pair.closes { closing.append(text.substring(with: pair.mark)) } else { opening.append(text.substring(with: pair.mark)) }
        }
        // Bold up to here and bold from here on are one.
        while let last = closing.last, last == opening.first {
            closing.removeLast()
            opening.removeFirst()
        }
        let closes = closing.joined(), opens = opening.joined()
        // A mark stands against its words: the space between them goes outside.
        var spaces = 0
        if opens.isEmpty, !closes.isEmpty {
            while gone.location > 0, text.character(at: gone.location - 1) == 32 { gone = NSRange(location: gone.location - 1, length: gone.length + 1); spaces += 1 }
        } else if closes.isEmpty, !opens.isEmpty {
            while NSMaxRange(gone) < text.length, text.character(at: NSMaxRange(gone)) == 32 { gone.length += 1; spaces += 1 }
        }
        let room = String(repeating: " ", count: spaces), before = opens.isEmpty ? closes + room : closes
        return MarkRemoval(range: gone, kept: opens.isEmpty ? before : closes + room + opens, caret: gone.location + (before as NSString).length)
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
            if let removal = markRemoval(of: deleted), removal.range != deleted || holdsMarks(deleted) { return take(removal) }
        }
        if from != selected.location { setSelectedRange(NSRange(location: from, length: 0)) }
        return false
    }

    private func take(_ removal: MarkRemoval) -> Bool {
        guard !removal.kept.isEmpty else {
            if removal.range != selectedRange() { setSelectedRange(removal.range) }
            return false
        }
        type(removal.kept, in: removal.range, caret: removal.caret)
        return true
    }
}
