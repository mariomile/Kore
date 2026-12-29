import AppKit

/// Blocks drawn as one thing, with no letter of theirs in sight: a divider and
/// a link's card. An arrow or a press onto one selects it whole, Backspace
/// under it and Delete over it do too, and a second press takes it out; the
/// arrows go on from it to the lines around, and letters typed on it start a
/// line under it. Pictures (`ImageAtoms`), pages and posts have their own rules.
extension MacNoteTextView {
    /// The block drawn as one thing whose first line is the one at `offset`.
    func solidBlock(at offset: Int) -> NSRange? {
        guard let textStorage, let styler, offset <= textStorage.length else { return nil }
        let text = string as NSString, line = BlockModel.line(at: offset, in: text)
        // A fence with a card for its address opens to be written in, as code does.
        guard line.length > 0, line.location < textStorage.length, !styler.fences.contains(where: { NSLocationInRange(line.location, $0) }),
              isRule(line) || textStorage.attribute(.macCard, at: line.location, effectiveRange: nil) != nil,
              let block = styler.gripBlock(at: line, in: text), block.location == line.location else { return nil }
        return block
    }

    /// The solid block the selection is, exactly.
    var selectedSolid: NSRange? {
        let selection = selectedRange()
        guard selection.length > 0, solidBlock(at: selection.location) == selection else { return nil }
        return selection
    }

    private func isRule(_ line: NSRange) -> Bool {
        guard let textStorage, line.location < textStorage.length else { return false }
        return textStorage.attribute(.macRule, at: line.location, effectiveRange: nil) != nil
    }

    /// Where an arrow or a press goes: onto a solid block, all of it.
    func ontoSolid(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0, isPressing || arrow?.extends == false else { return proposed }
        return solidBlock(at: proposed.location) ?? proposed
    }

    /// An arrow on a selected solid block goes on to the words over or under
    /// it, and stays where there is no such line. True when it was one.
    func stepOffSolid(_ command: Selector) -> Bool {
        guard let solid = selectedSolid, let arrow, !arrow.extends else { return false }
        let isForward: Bool
        switch command {
        case #selector(moveUp(_:)), #selector(moveBackward(_:)), #selector(moveLeft(_:)), #selector(moveWordBackward(_:)), #selector(moveWordLeft(_:)):
            isForward = false
        case #selector(moveDown(_:)), #selector(moveForward(_:)), #selector(moveRight(_:)), #selector(moveWordForward(_:)), #selector(moveWordRight(_:)):
            isForward = true
        // The second half of ⌥↑ and ⌥↓, which the first one brought here.
        case #selector(moveToBeginningOfParagraph(_:)), #selector(moveToEndOfParagraph(_:)):
            return true
        default:
            return false
        }
        leaveSolid(solid, forward: isForward)
        return true
    }

    /// Esc on a selected solid block: the caret under it, or over the note's last.
    func deselectSolid() -> Bool {
        guard let solid = selectedSolid else { return false }
        if !leaveSolid(solid, forward: true) { leaveSolid(solid, forward: false) }
        return true
    }

    @discardableResult private func leaveSolid(_ solid: NSRange, forward: Bool) -> Bool {
        guard let edge = edge(beside: solid, forward: forward) else { return false }
        setSelectedRange(outOfFolds(NSRange(location: arrow?.column.map { place(at: $0, edge) } ?? edge, length: 0)))
        return true
    }

    /// The start of the line under `block`, or the end of the one over it, past
    /// a break; nil at the end of what is shown.
    private func edge(beside block: NSRange, forward: Bool) -> Int? {
        let text = string as NSString
        let first = styler?.zoom?.location ?? styler?.frontmatter.map(NSMaxRange) ?? 0, last = styler?.zoom.map(NSMaxRange) ?? text.length
        guard forward else {
            guard let line = BlockGaps.previousLine(over: block, in: text), line.location >= first else { return nil }
            return NSMaxRange(MacMarkdownStyler.trimmingNewline(line, text))
        }
        if let line = BlockGaps.nextLine(under: NSRange(location: NSMaxRange(block) - 1, length: 0), in: text) { return line.location < last ? line.location : nil }
        // The note's empty last line.
        return last == text.length && text.character(at: last - 1) == 10 ? last : nil
    }

    /// Backspace under a solid block, or Delete over one, selects it; so does
    /// Backspace on a divider just typed. An empty line between them goes first.
    func selectSolidBeside(forward: Bool) -> Bool {
        let caret = selectedRange(), text = string as NSString, line = BlockModel.line(at: caret.location, in: text)
        guard caret.length == 0, !hasMarkedText() else { return false }
        if !forward, isRule(line), let solid = solidBlock(at: line.location) { return take(solid) }
        let isEmpty = BlockGaps.isBlank(text, line)
        guard forward ? !isEmpty && afterMarks(caret.location) >= wordsEnd(of: line) : caret.location == line.location,
              let beside = forward ? BlockGaps.nextLine(under: line, in: text) : BlockGaps.previousLine(over: line, in: text),
              let solid = solidBlock(at: beside.location), session?.editStaysInZoom(solid) != false else { return false }
        if isEmpty, line.length > 0 || caret.location == text.length { deletePlainly() }
        return take(solid)
    }

    private func take(_ solid: NSRange) -> Bool {
        session?.blockMode = true
        setSelectedRange(NSRange(location: solid.location, length: min(solid.length, (string as NSString).length - solid.location)))
        scrollRangeToVisible(selectedRange())
        return true
    }

    /// The end of a line's words, before a hidden `^id`.
    func wordsEnd(of line: NSRange) -> Int {
        let text = string as NSString, end = NSMaxRange(MacMarkdownStyler.trimmingNewline(line, text))
        return min(end, styler?.hiddenIdTail(at: line.location, in: text)?.location ?? end)
    }

    // MARK: Code

    /// The closing line of a code block, when `offset` is on it.
    private func codeCloser(at offset: Int) -> NSRange? {
        guard let styler, styler.marks != .show else { return nil }
        let text = string as NSString, line = BlockModel.line(at: offset, in: text)
        guard line.length > 0, let fence = styler.fences.first(where: { NSLocationInRange(line.location, $0) }), NSMaxRange(fence) == NSMaxRange(line),
              fence.location != line.location, BlockModel.isClosed(fence, in: text) else { return nil }
        return line
    }

    /// The end of the last line of code over the closing line the caret is on.
    var codeEndOverCaret: Int? {
        let caret = selectedRange()
        guard caret.length == 0 else { return nil }
        return codeCloser(at: caret.location).map { $0.location - 1 }
    }

    /// Where an arrow or a press goes: never into the line that closes a code
    /// block, where a letter would leave it open, but past it, or back to the
    /// code. With nothing under the block its end is the place to go on from.
    func outOfCloser(_ proposed: NSRange) -> NSRange {
        guard proposed.length == 0, isPressing || arrow?.extends == false, let closer = codeCloser(at: proposed.location) else { return proposed }
        let caret = selectedRange(), isBack = !isPressing && proposed.location < caret.location
        let under = edge(beside: closer, forward: true)
        if isBack || (isPressing && under != nil) {
            let edge = closer.location - 1
            return NSRange(location: arrow?.column.map { place(at: $0, edge) } ?? edge, length: 0)
        }
        guard let under else { return NSRange(location: NSMaxRange(MacMarkdownStyler.trimmingNewline(closer, string as NSString)), length: 0) }
        return ontoSolid(NSRange(location: arrow?.column.map { place(at: $0, under) } ?? under, length: 0))
    }

    /// The line letters typed at `selection` go under: a solid block's last,
    /// the divider or the end of a code block the caret is on.
    func lineToWriteUnder(_ selection: NSRange, typing typed: String) -> NSRange? {
        let text = string as NSString
        guard !typed.contains(where: \.isNewline), selection.location < text.length || selection.length == 0 else { return nil }
        if selection.length > 0 {
            guard let solid = selectedSolid, solid == selection else { return nil }
            return BlockModel.line(at: NSMaxRange(solid) - 1, in: text)
        }
        // More of the same marks go on with the line they are on, and so does a table's rule.
        guard let first = typed.first, !"-*_`~|: ".contains(first) else { return nil }
        let line = BlockModel.line(at: selection.location, in: text)
        guard selection.location == NSMaxRange(MacMarkdownStyler.trimmingNewline(line, text)) else { return nil }
        return isRule(line) || codeCloser(at: selection.location) != nil ? line : nil
    }

    /// Return on a selected link's card opens it, as on a picture.
    func openSelectedSolid() -> Bool {
        guard let solid = selectedSolid, let address = textStorage?.attribute(.macCard, at: solid.location, effectiveRange: nil) as? String,
              let url = URL(string: address) else { return false }
        openAddress(url, flip: false)
        return true
    }
}
