import AppKit

/// Blocks drawn as one thing, with no letter of theirs in sight: a divider, a
/// link's card, a diagram, a formula, a collection, a note or a video in the
/// page. An arrow or a press onto one selects it whole (`CaretMap`), Backspace
/// under it and Delete over it do too, and a second press takes it out; letters
/// typed on it start a line under it, and Return opens it. Pictures
/// (`ImageAtoms`), pages and posts have their own rules.
extension MacNoteTextView {
    /// The block drawn as one thing whose first line is the one at `offset`.
    func solidBlock(at offset: Int) -> NSRange? {
        guard let textStorage, let styler, offset <= textStorage.length else { return nil }
        let text = string as NSString, line = BlockModel.line(at: offset, in: text)
        guard line.length > 0, line.location < textStorage.length,
              isRule(line) || textStorage.attribute(.macCard, at: line.location, effectiveRange: nil) != nil || isEmbed(line),
              let block = BlockModel.reader(of: text, fences: styler.fences)(line), block.location == line.location else { return nil }
        return block
    }

    /// The solid block the line at `offset` is part of.
    func solidBlock(holding offset: Int) -> NSRange? {
        solidBlock(at: styler?.fences.first { NSLocationInRange(offset, $0) }?.location ?? offset)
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

    /// Its card stands alone: with the caret on it a line shows as typed over
    /// the card, and an item's words are the item's.
    private func isEmbed(_ line: NSRange) -> Bool {
        guard let textStorage, textStorage.attribute(.macEmbed, at: line.location, effectiveRange: nil) != nil else { return false }
        return textStorage.attribute(.foregroundColor, at: line.location, effectiveRange: nil) as? NSColor == .clear && NoteLine.onPage(line, in: string as NSString).listItem == nil
    }

    /// Keys that go to the start or the end of a line or a paragraph have
    /// nowhere to go on a block selected as one thing, nor has the second half
    /// of ⌥↑ and ⌥↓, which the first one brought there. True when it was one.
    func staysOnThing(_ command: Selector) -> Bool {
        guard selectedSolid != nil || selectedPicture != nil, let arrow, !arrow.extends, !arrow.isStep else { return false }
        return ["Line", "Paragraph"].contains { NSStringFromSelector(command).contains($0) }
    }

    /// Esc on a selected solid block: the caret under it, or over the note's last.
    func deselectSolid() -> Bool {
        guard let solid = selectedSolid else { return false }
        guard let map = caretMap else { return true }
        for forward in [true, false] {
            var at = solid
            while let stop = map.stop(beyond: at, forward: forward) {
                if !stop.isThing {
                    setSelectedRange(NSRange(location: { firstWord(after: $0) ?? $0 }(place(on: stop, forward: forward)), length: 0))
                    return true
                }
                at = stop.range
            }
        }
        return true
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
              let solid = solidBlock(holding: beside.location), session?.editStaysInZoom(solid) != false else { return false }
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

    /// The line letters typed at `selection` go under: a solid block's last,
    /// the divider or the end of a code block the caret is on.
    func lineToWriteUnder(_ selection: NSRange, typing typed: String) -> NSRange? {
        let text = string as NSString
        guard !typed.contains(where: \.isNewline) else { return nil }
        if selection.length > 0 {
            return selectedSolid == selection ? BlockModel.line(at: NSMaxRange(selection) - 1, in: text) : nil
        }
        // More of the same marks go on with the line they are on, and so does a table's rule.
        guard let first = typed.first, !"-*_`~|: ".contains(first) else { return nil }
        let line = BlockModel.line(at: selection.location, in: text)
        guard selection.location == NSMaxRange(MacMarkdownStyler.trimmingNewline(line, text)) else { return nil }
        return isRule(line) || caretMap?.closingLine(at: selection.location) != nil ? line : nil
    }

    /// Return on a selected link's card opens it, as on a picture; on a
    /// diagram, a formula, a collection or a link's fence it opens what they
    /// are written as.
    func openSelectedSolid() -> Bool {
        if let solid = selectedSolid, styler?.fences.contains(where: { $0.location == solid.location }) == true || isEmbed(BlockModel.line(at: solid.location, in: string as NSString)) {
            editEmbed(startingAt: solid.location)
            return true
        }
        guard let solid = selectedSolid, let address = textStorage?.attribute(.macCard, at: solid.location, effectiveRange: nil) as? String,
              let url = URL(string: address) else { return false }
        openAddress(url, flip: false)
        return true
    }
}
