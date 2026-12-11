import UIKit

extension UITextView {
    /// Replaces text as typing does, undoable: the editor's own edits (a
    /// list carried on with Return, a removed marker, a slash command, a
    /// picked link or tag, a pasted link, the toolbar, block actions) wrote
    /// the text storage directly, so Undo knew nothing of them and undid the
    /// typing around them against text that had moved. Tauri's history
    /// undoes each of them; so does this.
    func edit(_ range: NSRange, _ string: String) {
        let old = (textStorage.string as NSString).substring(with: range)
        let selection = selectedRange
        let whole = range.location == 0 && range.length == textStorage.length
        undoManager?.registerUndo(withTarget: self) { view in
            if whole { (view as? NoteTextView)?.onFullEdit?() }
            view.edit(NSRange(location: range.location, length: (string as NSString).length), old)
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
        textStorage.replaceCharacters(in: range, with: string)
        inputDelegate?.textDidChange(self)
    }
}
