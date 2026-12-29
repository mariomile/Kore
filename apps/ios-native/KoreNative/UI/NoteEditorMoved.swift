import UIKit

/// A note that another device moves while it is open here. Its editor saves at
/// the new path from then on, and the page opened there (`NoteDestination`)
/// goes on from it: the words, the caret, the keyboard.
extension NoteEditor.Coordinator {
    /// The editors whose note moved, by its new path, until a page takes over.
    private static let moved = NSMapTable<NSString, NoteEditor.Coordinator>.strongToWeakObjects()

    /// The note is at `new` now. The page of a day stays, empty again.
    func noteMoved(to new: String) {
        guard !retired, outside == nil else { return }
        let old = path, file = vault.url(for: new)
        settleWords()
        path = new
        flush()
        // The page there holds the name now.
        if chrome.isPage { draft = nil }
        // Whoever waits for this note's saves waits for the last one too.
        NoteWrites.shared.began(file)
        afterSaves { [self] in
            // A save on its way as the note left made the old file again.
            if saves.hasRemade { flush(remade: true) }
            let landed = saves.kept == nil
            NoteWrites.shared.ended(file, landed: landed)
            guard landed else { return }
            guard !chrome.isPage else {
                if !closed { Self.moved.setObject(self, forKey: new as NSString) }
                return
            }
            afterSaves { [self] in
                guard path == new, saves.kept == nil else { return }
                settleWords()
                flush()
                path = old
                load()
            }
        }
    }

    /// Reads the note into the page. When it was open at another path as
    /// another device moved it, the page goes on from the editor there.
    func open() {
        let left = Self.moved.object(forKey: path as NSString)
        Self.moved.removeObject(forKey: path as NSString)
        guard let left, left.vault.root == vault.root, let from = left.textView as? NoteTextView, let view = textView as? NoteTextView else {
            load()
            return
        }
        // Keys typed since its last save: on disk before the file is read.
        left.settleWords()
        left.flush()
        left.io.sync {}
        load()
        // Nothing written there: this page starts as its own.
        guard left.seedText == nil else { return }
        let typed = from.textStorage.string, shown = view.textStorage.string
        // A title changed there and not settled yet is this page's to settle.
        if TitleRename.title(of: typed) != left.titleAtOpen { titleAtOpen = left.titleAtOpen }
        left.onTitleSettled = nil
        let start = TextChange.caret(from.selectedRange.location, from: typed, to: shown)
        let end = TextChange.caret(NSMaxRange(from.selectedRange), from: typed, to: shown)
        view.selectedRange = NSRange(location: start, length: max(0, end - start))
        let typing = from.isFirstResponder
        var place = from.place()
        let offset = TextChange.caret(place?.offset ?? 0, from: typed, to: shown)
        place?.offset = offset
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            view.layoutIfNeeded()
            if let place { view.go(to: place) }
            if typing { view.becomeFirstResponder() }
        }
    }

    /// A word still being composed, and those of a post open for editing, are
    /// the note's text now.
    private func settleWords() {
        if textView?.markedTextRange != nil { textView?.unmarkText() }
        closePostWords()
    }

    /// Runs `body` once the saves queued so far are over: the queue is serial.
    private func afterSaves(_ body: @escaping () -> Void) {
        io.async { DispatchQueue.main.async(execute: body) }
    }
}
