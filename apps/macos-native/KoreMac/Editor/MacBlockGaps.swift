import AppKit

/// The keys that would move the lines around the caret (BlockGaps, the rule
/// the iPhone shares): what each writes on the page.
extension MacNoteTextView {
    /// Whether the caret stands on a block break, which opens to a line of its
    /// own while it does.
    var isCaretOnBreak: Bool { breakLine(at: selectedRange()) != nil }

    /// Where a press puts the caret: never on a closed block break, which would
    /// open under the pointer, but at the end of the block above it, or at the
    /// start of the one below when the first is a post. Between two posts it
    /// opens, the one way to write there.
    func outOfBreak(_ proposed: NSRange) -> NSRange {
        let text = string as NSString
        guard let line = breakLine(at: proposed), text.lineRange(for: selectedRange()) != line else { return proposed }
        let beside = [line.location - 1, NSMaxRange(line)].map { NSRange(location: $0, length: 0) }
        return beside.first { !closesPosts || PostBlock.snap($0, previous: $0, in: text, zoom: styler?.zoom) == $0 } ?? proposed
    }

    /// The block break a caret at `caret` stands on.
    private func breakLine(at caret: NSRange) -> NSRange? {
        let text = string as NSString
        guard caret.length == 0, caret.location <= text.length, inFence?(caret.location) != true else { return nil }
        let line = text.lineRange(for: caret)
        return BlockGaps.isBlank(text, line) && BlockGaps.isBreak(line, in: text) ? line : nil
    }

    /// The first letter of an empty line, or a deletion that empties one or
    /// goes over a block break; true when it is done here.
    func changeKeepingLines(_ range: NSRange, _ typed: String) -> Bool {
        // The styler knows code the rule doesn't (`~~~`).
        guard isEditable, !hasMarkedText(), selectedRange().length == 0 || typed.isEmpty,
              ![range.location, NSMaxRange(range)].contains(where: { inFence?($0) == true }),
              let rule = BlockGaps.change(range, typing: typed, selection: selectedRange(), in: string as NSString),
              let edit = onPage(rule) else { return false }
        write(edit)
        return true
    }

    /// Backspace at the start of an open page's `line`, whose first `lead`
    /// characters are hidden, next to a block break; true when it is done here.
    func deleteBreak(above line: NSRange, lead: Int) -> Bool {
        guard lead > 0, line.location > 0,
              let rule = BlockGaps.change(NSRange(location: line.location - 1, length: 1), typing: "",
                                          selection: NSRange(location: line.location, length: 0), in: string as NSString) else { return false }
        // Joined to the block above, the line leaves its hidden whitespace.
        let joins = rule.range.length > 0 && rule.range.location == rule.caret
        let range = NSRange(location: rule.range.location, length: rule.range.length + (joins ? lead : 0))
        guard let edit = onPage(BlockGaps.Edit(range: range, text: rule.text, caret: rule.caret)) else { return false }
        write(edit)
        return true
    }

    /// Takes a block's marker off its line; a line left empty stays one.
    func removeMarker(_ marker: NSRange) {
        let rule = BlockGaps.emptying(marker, marker: true, in: string as NSString)
        write(onPage(rule) ?? BlockGaps.Edit(range: marker, text: "", caret: marker.location))
    }

    /// A plain Return at the caret.
    func returnKeepingLines() {
        let text = string as NSString, caret = selectedRange().location
        let (line, content, _, _) = shownLine(at: caret)
        // Before a page line's first word the hidden whitespace is no word.
        let hidden = caret == content.location ? caret - line.location : 0
        let rule = BlockGaps.returning(at: caret - hidden, in: text)
        let here = NSRange(location: caret, length: 0)
        let edit = onPage(BlockGaps.Edit(range: here, text: rule.text, caret: rule.caret + hidden))
            ?? nested(BlockGaps.Edit(range: here, text: "\n", caret: caret + 1))
        // AppKit's own typing, so the word before is still corrected: the caret
        // is counted from the note's end, which a longer word leaves alone.
        let after = text.length - edit.range.length + (edit.text as NSString).length - edit.caret
        insertText(edit.text, replacementRange: edit.range)
        setSelectedRange(NSRange(location: max(0, (string as NSString).length - after), length: 0))
    }

    private func write(_ edit: BlockGaps.Edit) {
        asOwnEdit { apply(edit) }
        scrollRangeToVisible(selectedRange())
    }

    /// `edit` as an open page takes it; nil when it would change what the
    /// page keeps out of sight.
    private func onPage(_ edit: BlockGaps.Edit) -> BlockGaps.Edit? {
        let edit = nested(edit)
        return session?.editStaysInZoom(edit.range) == false ? nil : edit
    }

    /// `edit` on an open page: the line the caret goes down to starts with
    /// the whitespace the page hides.
    private func nested(_ edit: BlockGaps.Edit) -> BlockGaps.Edit {
        let nest = shownLine(at: edit.range.location).nest
        let passed = NSRange(location: NSMaxRange(edit.range), length: edit.caret - edit.range.location - (edit.text as NSString).length)
        guard !nest.isEmpty, passed.length >= 0 else { return edit }
        let text = string as NSString
        let written = edit.text + text.substring(with: passed), caret = edit.caret + (nest as NSString).length
        guard written.hasSuffix("\n") else { return edit }
        let under = NSRange(location: NSMaxRange(passed), length: text.length - NSMaxRange(passed))
        if passed.length > 0, text.range(of: nest, options: .anchored, range: under).location != NSNotFound {
            return BlockGaps.Edit(range: edit.range, text: edit.text, caret: caret)
        }
        return BlockGaps.Edit(range: NSUnionRange(edit.range, passed), text: written + nest, caret: caret)
    }
}
