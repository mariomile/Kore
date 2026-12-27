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
        asOwnEdit { carryOut(done, isTyped: isTyped(key, done)) }
        substitution = done.substitution
        if key == .tab, !done.edits.isEmpty { showNested() }
        if case .type = key { return true }
        // Lines that stay selected leave the page where it is read.
        if selectedRange().length == 0 { scrollRangeToVisible(selectedRange()) }
        return true
    }

    /// What Tab put under a folded bullet stays in sight.
    private func showNested() {
        let selection = selectedRange()
        session?.openBullets(over: selection.location)
        setSelectedRange(selection)
    }

    private func outcome(of key: NoteKeys.Key, after last: NoteKeys.Substitution?) -> NoteKeys.Outcome? {
        let text = string as NSString, startsBullet = MacAppearance.bulletAfterHeading
        if let zoom = styler?.zoom {
            return OpenPage(zoom, in: text)?.press(key, selection: selectedRange(), isBulletAfterHeading: startsBullet, substitution: last)
        }
        return NoteKeys.press(key, on: NoteKeys.Page(text: text, selection: selectedRange(), isBulletAfterHeading: startsBullet, substitution: last))
    }

    /// What AppKit types over by itself, so that the letters after it are one
    /// undo step with it and a word is still corrected: Return at the caret, a
    /// letter over whole blocks. False when the edits are all Kore's own.
    private func isTyped(_ key: NoteKeys.Key, _ done: NoteKeys.Outcome) -> Bool {
        let selection = selectedRange()
        return switch key {
        case .enter: selection.length == 0 && done.edits.first?.range == selection
        case .type(let typed): selection.length > 0 && typed.count == 1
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
