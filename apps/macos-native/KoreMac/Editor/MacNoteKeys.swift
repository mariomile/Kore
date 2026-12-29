import AppKit

/// The keys on the Mac: what each does is `NoteKeys`, the rules the iPhone
/// shares, and in an open page `OpenPage`. Here the text view carries it out.
extension MacNoteTextView {
    /// Carries out what the rules say `key` does; false when the text view
    /// does it by itself.
    @discardableResult
    func press(_ key: NoteKeys.Key) -> Bool {
        let last = substitution
        substitution = nil
        guard isEditable, !hasMarkedText(), let done = outcome(of: key, after: last) else { return false }
        // Each line is a step of Undo: Return starts one, with the words after it.
        if key == .enter { breakUndoCoalescing() }
        asOwnEdit { carryOut(done, isTyped: isTyped(key, done)) }
        substitution = done.substitution
        if case .type = key { return true }
        // Lines that stay selected leave the page where it is read.
        if selectedRange().length == 0 { keepRoom(around: selectedRange().location) }
        return true
    }

    private func outcome(of key: NoteKeys.Key, after last: NoteKeys.Substitution?) -> NoteKeys.Outcome? {
        let text = string as NSString, startsBullet = MacAppearance.bulletAfterHeading
        let shut = key == .tab || key == .backtab ? styler?.shut(in: text) ?? [] : []
        let page = NoteKeys.Page(text: text, selection: selectedRange(), isBulletAfterHeading: startsBullet, joinsDashes: MacAppearance.joinsDashes, substitution: last, shut: shut)
        let open = styler?.openPages ?? .init(), pages = styler?.pages ?? []
        if case .type(let typed) = key, let card = pages.first(where: { !$0.isOpen && $0.block == page.selection }), session?.isAlone(card) == true {
            return typed.isEmpty ? nil : write(typed, under: card.line, on: page, open: open)
        }
        if case .type(let typed) = key, let line = lineToWriteUnder(page.selection, typing: typed) { return write(typed, under: line, on: page, open: open) }
        if key == .enter || key == .lineBreak, let solid = selectedSolid { return write("", under: BlockModel.line(at: NSMaxRange(solid) - 1, in: text), on: page, open: open) }
        guard var done = NoteKeys.press(key, on: page, open: open) else { return nil }
        // The title of a page open where it is is drawn, with no place for a
        // caret: one that a delete leaves there goes to the first words under it.
        if case .delete = key, done.selection.length == 0, let title = pages.first(where: { $0.isOpen && NSLocationInRange(done.selection.location, $0.line) }) {
            let left = done.edits.reduce(text) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString }
            let first = NSMaxRange(title.line)
            if title.body.length > text.length - left.length, first < left.length { done.selection.location = NoteLine(at: first, in: left).words }
        }
        return done
    }

    /// Letters typed on what has no place for them, a page's card or a solid
    /// block, go on a line of their own under `line`.
    private func write(_ typed: String, under line: NSRange, on page: NoteKeys.Page, open: PageBlocks.Open) -> NoteKeys.Outcome? {
        var titled = page
        titled.selection = NSRange(location: NoteLine(line, in: page.text).wordsEnd, length: 0)
        guard var done = NoteKeys.press(.enter, on: titled, open: open) else { return nil }
        if typed.isEmpty { return done }
        let after = done.edits.reduce(page.text) { $0.replacingCharacters(in: $1.range, with: $1.text) as NSString }
        let letters = BlockGaps.change(done.selection, typing: typed, selection: done.selection, in: after)
            ?? .init(range: done.selection, text: typed, caret: done.selection.location + (typed as NSString).length)
        done.edits.append(letters)
        done.selection = NSRange(location: letters.caret, length: 0)
        return done
    }

    /// What AppKit types over by itself, so that the letters after it are one
    /// undo step with it and a word is still corrected: Return at the caret, a
    /// letter over whole blocks. False when the edits are all Kore's own.
    private func isTyped(_ key: NoteKeys.Key, _ done: NoteKeys.Outcome) -> Bool {
        let selection = selectedRange()
        return switch key {
        case .enter: selection.length == 0 && done.edits.first?.range == selection
        case .type(let typed): selection.length > 0 && typed.count == 1 && done.edits.first?.range.location == selection.location
        default: false
        }
    }

    /// One undo step, whatever the number of edits. Each stands on the one
    /// before it, so one the text view refuses is the last. An edit of Kore's
    /// own, or one over a selection, ends the step of the letters typed before
    /// it: AppKit would add it to that step and lose their Undo.
    private func carryOut(_ done: NoteKeys.Outcome, isTyped: Bool) {
        if !isTyped || selectedRange().length > 0 { breakUndoCoalescing() }
        if done.edits.count > 1 { undoManager?.beginUndoGrouping() }
        defer { if done.edits.count > 1 { undoManager?.endUndoGrouping() } }
        var edits = done.edits[...], selection = done.selection
        if isTyped, let first = edits.first {
            // The word before it can be corrected: what comes after moves with
            // a longer or shorter word.
            let length = (string as NSString).length - first.range.length
            insertTextIgnoringPictures(first.text, replacementRange: first.range)
            let grown = (string as NSString).length - length - (first.text as NSString).length
            let moved = { (at: Int) in at >= first.range.location ? at + grown : at }
            edits = edits.dropFirst().map { NoteKeys.Edit(range: NSRange(location: moved($0.range.location), length: $0.range.length), text: $0.text, caret: moved($0.caret)) }[...]
            selection.location = moved(selection.location)
        }
        for edit in edits where !write(edit.text, over: edit.range) { return }
        if selectedRange() != selection { setSelectedRange(selection) }
    }
}
