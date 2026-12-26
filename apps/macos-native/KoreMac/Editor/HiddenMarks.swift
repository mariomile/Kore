import AppKit

/// The mark on the other side of the same words, as each of the two knows it.
final class MarkPair: NSObject {
    /// Characters in this mark.
    let length: Int
    /// Characters from the start of the opening mark to the end of the closing one.
    let whole: Int
    let closes: Bool

    init(length: Int, whole: Int, closes: Bool) {
        self.length = length
        self.whole = whole
        self.closes = closes
    }
}

/// The marks among a line's words that are out of sight (`**`, `[[`, a link's
/// address). They take no room, so a caret before, inside or after a run of
/// them looks the same: it has one place there, whichever side it comes from
/// (`seenPlace`), and one press goes over the run with a letter.
extension MacNoteTextView {
    /// The run of marks out of sight around the character at `offset`.
    private func marks(at offset: Int) -> NSRange? {
        guard styler?.marks == .hide, let textStorage, offset >= 0, offset < textStorage.length else { return nil }
        let line = (string as NSString).lineRange(for: NSRange(location: offset, length: 0))
        var run = NSRange()
        guard textStorage.attribute(.macHiddenMark, at: offset, longestEffectiveRange: &run, in: line) != nil else { return nil }
        return run
    }

    /// Each mark in `run`, and the words with both their marks.
    private func pairs(in run: NSRange?) -> [(mark: NSRange, whole: NSRange, closes: Bool)] {
        var found: [(mark: NSRange, whole: NSRange, closes: Bool)] = []
        guard let run else { return found }
        textStorage?.enumerateAttribute(.macMarkPair, in: run) { value, place, _ in
            guard let pair = value as? MarkPair else { return }
            let mark = NSRange(location: place.location, length: pair.length)
            found.append((mark, NSRange(location: pair.closes ? NSMaxRange(mark) - pair.whole : mark.location, length: pair.whole), pair.closes))
        }
        return found
    }

    private func pair(openingBefore offset: Int) -> NSRange? {
        pairs(in: marks(at: offset - 1)).first { !$0.closes && NSMaxRange($0.mark) == offset }?.whole
    }

    private func pair(closingAt offset: Int) -> NSRange? {
        pairs(in: marks(at: offset)).first { $0.closes && $0.mark.location == offset }?.whole
    }

    /// Where the letters go on after the marks that follow `offset`.
    func afterMarks(_ offset: Int) -> Int { marks(at: offset).map(NSMaxRange) ?? offset }

    /// Where the letters end before the marks that stand before `offset`.
    func beforeMarks(_ offset: Int) -> Int { marks(at: offset - 1)?.location ?? offset }

    /// `range` without the marks at its ends: empty when it holds nothing else.
    func withoutMarks(_ range: NSRange) -> NSRange {
        let start = min(afterMarks(range.location), NSMaxRange(range))
        return NSRange(location: start, length: max(beforeMarks(NSMaxRange(range)), start) - start)
    }

    /// The letters of `range` with the marks at its ends, each only with the
    /// one it goes with; just the letters when they are all the marks are around.
    func wholePairs(in range: NSRange) -> NSRange {
        var taken = withoutMarks(range)
        while taken.length > 0 {
            let opened = pair(openingBefore: taken.location), closed = pair(closingAt: NSMaxRange(taken))
            if opened != nil, opened == closed { break }
            if let opened, NSMaxRange(opened) <= afterMarks(NSMaxRange(taken)) { taken = NSUnionRange(taken, opened) }
            else if let closed, closed.location >= beforeMarks(taken.location) { taken = NSUnionRange(taken, closed) }
            else { break }
        }
        return taken
    }

    /// The one place of a caret among marks: outside the words they are
    /// around, after a mark that closes and before one that opens, where no
    /// letter, space or Return typed comes between a mark and its words.
    func seenPlace(_ caret: Int) -> Int {
        guard let run = marks(at: caret) ?? marks(at: caret - 1) else { return caret }
        return pairs(in: run).last { $0.closes }.map { NSMaxRange($0.mark) } ?? run.location
    }

    /// The caret goes past the marks beside it before a key deletes a letter or
    /// a word there, and marks left with no letter go too: all of it is
    /// selected then, for the key to delete.
    func takeMarks(toDelete command: String) {
        let forward = command == "deleteForward:" || command == "deleteWordForward:", byWord = command.hasPrefix("deleteWord")
        guard forward || byWord || ["deleteBackward:", "deleteBackwardByDecomposingPreviousCharacter:"].contains(command),
              styler?.marks == .hide, substitution == nil, !hasMarkedText() else { return }
        let selected = selectedRange()
        var gone = selected
        if selected.length == 0 {
            gone.location = forward ? afterMarks(selected.location) : beforeMarks(selected.location)
            if let end = place(forward: forward, from: gone.location, by: byWord ? .word : .letter) {
                let whole = withEmptiedMarks(NSRange(location: min(gone.location, end), length: abs(end - gone.location)))
                if whole.length > abs(end - gone.location) { gone = whole }
            }
        } else {
            gone = withEmptiedMarks(selected)
        }
        if gone != selected { setSelectedRange(gone) }
    }

    /// `range` and the marks that are around nothing else.
    private func withEmptiedMarks(_ range: NSRange) -> NSRange {
        var gone = range
        while gone.length > 0, let pair = self.pair(openingBefore: gone.location), pair == self.pair(closingAt: NSMaxRange(gone)) { gone = pair }
        return gone
    }

    /// Return beside marks: past those that close, never between them and their words.
    func leaveMarks() {
        let caret = selectedRange()
        guard caret.length == 0, !hasMarkedText() else { return }
        let place = seenPlace(caret.location)
        if place != caret.location { setSelectedRange(NSRange(location: place, length: 0)) }
    }

    /// The key that made words bold, pressed at their end: what is typed next
    /// is plain, and a space typed last goes out with the caret, or the marks
    /// would no longer be any. False when the caret is not at such an end.
    func stepOut(of mark: String) -> Bool {
        let caret = selectedRange().location, text = string as NSString, line = text.lineRange(for: NSRange(location: caret, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location))
        let after = text.substring(with: NSRange(location: caret, length: NSMaxRange(line) - caret))
        let runs = before.split { $0 != mark.first }.filter { $0.count == mark.count }
        guard !runs.count.isMultiple(of: 2), after.prefix(while: { $0 == mark.first }).count == mark.count else { return false }
        let spaces = before.reversed().prefix { $0 == " " }.count, end = NSRange(location: caret - spaces, length: spaces + mark.count)
        if spaces > 0 { insertText(mark + String(repeating: " ", count: spaces), replacementRange: end) }
        else { setSelectedRange(NSRange(location: NSMaxRange(end), length: 0)) }
        return true
    }

    /// Whether a step from `offset` to `next` goes over marks, or beside some:
    /// AppKit, which steps by what is drawn, may stop inside them. A step over
    /// anything else out of sight, as between a table's cells, is AppKit's.
    func passesMarks(from offset: Int, to next: Int?) -> Bool {
        guard styler?.marks == .hide, let textStorage else { return false }
        let end = next ?? offset, passed = NSRange(location: min(offset, end), length: abs(end - offset))
        guard marks(at: passed.location - 1) != nil || marks(at: NSMaxRange(passed)) != nil || holdsMarks(passed) || turnsBesideMarks(offset) else { return false }
        // A line's `^id` belongs to its end, as its newline does, and a marker to its start.
        let id = styler?.hiddenIdTail(at: passed.location, in: string as NSString)
        var isDrawn = true
        textStorage.enumerateAttributes(in: passed) { attributes, run, stop in
            guard attributes[.macHiddenMark] == nil, let font = attributes[.font] as? NSFont, font.pointSize <= 1,
                  id.map({ NSLocationInRange(run.location, $0) }) != true, firstWord(after: run.location) == nil,
                  !(string as NSString).substring(with: run).allSatisfy(\.isNewline) else { return }
            isDrawn = false
            stop.pointee = true
        }
        return isDrawn
    }

    /// A line with marks and words from right to left: AppKit's steps go by
    /// sight, and one by the text after one by sight could come back.
    private func turnsBesideMarks(_ offset: Int) -> Bool {
        let line = BlockModel.line(at: offset, in: string as NSString)
        return NoteLine.hasRightToLeftLetters(line, in: string as NSString) && holdsMarks(line)
    }

    private func holdsMarks(_ range: NSRange) -> Bool {
        var found = false
        textStorage?.enumerateAttribute(.macHiddenMark, in: range) { value, _, stop in
            guard value != nil else { return }
            found = true
            stop.pointee = true
        }
        return found
    }
}
