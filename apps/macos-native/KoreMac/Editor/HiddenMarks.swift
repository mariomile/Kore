import AppKit

/// The marks among a line's words that are out of sight (`**`, `[[`, a link's
/// address). They take no room, so a caret before, inside or after a run of
/// them looks the same, and what is typed inside breaks the mark: the caret
/// stands before a run or after it, and one press goes over it with a letter.
extension MacNoteTextView {
    /// The run of marks out of sight around the character at `offset`.
    private func marks(at offset: Int) -> NSRange? {
        guard let textStorage, offset >= 0, offset < textStorage.length else { return nil }
        let line = (string as NSString).lineRange(for: NSRange(location: offset, length: 0))
        var run = NSRange()
        guard textStorage.attribute(.macHiddenMark, at: offset, longestEffectiveRange: &run, in: line) != nil else { return nil }
        return run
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

    /// `caret`, or the end of the marks it stands inside of, the way it goes.
    func outOfMarks(_ caret: Int, back: Bool) -> Int {
        guard let run = marks(at: caret), caret > run.location else { return caret }
        return back ? run.location : NSMaxRange(run)
    }

    /// Whether a step from `offset` to `next` goes over marks, or up to some:
    /// AppKit, which steps by what is drawn, may stop inside them. A step over
    /// anything else out of sight, as between a table's cells, is AppKit's.
    func passesMarks(forward: Bool, from offset: Int, to next: Int?) -> Bool {
        guard let textStorage else { return false }
        let end = next ?? offset, passed = NSRange(location: min(offset, end), length: abs(end - offset))
        guard marks(at: forward ? end : end - 1) != nil || holdsMarks(passed) else { return false }
        // A line's `^id` belongs to its end, as its newline does.
        let id = styler?.hiddenIdTail(at: passed.location, in: string as NSString)
        var isDrawn = true
        textStorage.enumerateAttributes(in: passed) { attributes, run, stop in
            guard attributes[.macHiddenMark] == nil, let font = attributes[.font] as? NSFont, font.pointSize <= 1,
                  id.map({ NSLocationInRange(run.location, $0) }) != true,
                  !(string as NSString).substring(with: run).allSatisfy(\.isNewline) else { return }
            isDrawn = false
            stop.pointee = true
        }
        return isDrawn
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
