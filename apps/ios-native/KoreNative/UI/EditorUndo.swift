import UIKit

extension UITextView {
    /// Replaces text as typing does, undoable: the editor's own edits (a
    /// list carried on with Return, a removed marker, a slash command, a
    /// picked link or tag, a pasted link, the toolbar, block actions) wrote
    /// the text storage directly, so Undo knew nothing of them and undid the
    /// typing around them against text that had moved. Tauri's history
    /// undoes each of them; so does this.
    ///
    /// `selecting` is where the selection stands after it: told together, the
    /// keyboard reads the note once, not twice.
    func edit(_ range: NSRange, _ string: String, whole: Bool = false, selecting: NSRange? = nil) {
        let old = (textStorage.string as NSString).substring(with: range)
        let selection = selectedRange
        undoManager?.registerUndo(withTarget: self) { view in
            if whole { (view as? NoteTextView)?.onFullEdit?() }
            view.edit(NSRange(location: range.location, length: (string as NSString).length), old, whole: whole)
            let length = view.textStorage.length
            let location = min(selection.location, length)
            view.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
            view.delegate?.textViewDidChange?(view)
            (view as? NoteTextView)?.revealCaret()
        }
        // The text system hears of it as of typing: UIKit's own typing undo
        // and the keyboard otherwise keep a stale picture of the text, and
        // a later Backspace's undo restored text this edit had removed.
        inputDelegate?.textWillChange(self)
        if selecting != nil { inputDelegate?.selectionWillChange(self) }
        textStorage.replaceCharacters(in: range, with: string)
        (self as? NoteTextView)?.ownText = NSRange(location: range.location, length: (string as NSString).length)
        if let selecting {
            selectedRange = selecting
            inputDelegate?.selectionDidChange(self)
        }
        inputDelegate?.textDidChange(self)
    }

    /// Makes the whole text read `next`, undoable: only the lines that
    /// differ are replaced, so the rest of the page keeps its place.
    func editWhole(_ next: String) {
        let change = TextChange(from: textStorage.string, to: next)
        edit(change.range, change.string, whole: true)
    }

    /// `editWhole` that Undo doesn't take back: what it writes is already
    /// true elsewhere (a published link). UIKit's typing steps hold places in
    /// the text as it was and this moves them, so Undo starts over, as after
    /// a change from disk.
    func settleWhole(_ next: String) {
        let change = TextChange(from: textStorage.string, to: next)
        inputDelegate?.textWillChange(self)
        textStorage.replaceCharacters(in: change.range, with: change.string)
        inputDelegate?.textDidChange(self)
        undoManager?.removeAllActions()
    }
}

/// The one stretch of whole lines that turns a text into another.
struct TextChange {
    let range: NSRange
    let string: String

    init(from old: String, to new: String) {
        let a = old as NSString, b = new as NSString
        let x = Array(old.utf16), y = Array(new.utf16)
        let most = min(x.count, y.count)
        var start = 0
        while start < most, x[start] == y[start] { start += 1 }
        // Back to where that line starts, in both texts alike.
        while start > 0, x[start - 1] != 10 { start -= 1 }
        var tail = 0
        while tail < most - start, x[x.count - 1 - tail] == y[y.count - 1 - tail] { tail += 1 }
        // And what stays after it starts a line, again in both.
        let startsLine = { (text: [UInt16], at: Int) in at == 0 || text[at - 1] == 10 }
        while tail > 0, !(startsLine(x, x.count - tail) && startsLine(y, y.count - tail)) { tail -= 1 }
        range = NSRange(location: start, length: a.length - tail - start)
        string = b.substring(with: NSRange(location: start, length: b.length - tail - start))
    }

    /// Where a place in the old text is in the new one.
    func moved(_ offset: Int) -> Int {
        let grown = (string as NSString).length - range.length
        return offset >= NSMaxRange(range) ? offset + grown : min(offset, NSMaxRange(range) + grown)
    }
}
