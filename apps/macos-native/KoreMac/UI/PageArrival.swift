import AppKit

/// A page that comes on screen in the pane in use gives its note the keys, so
/// what is typed next is written in it with no click first (Tauri's
/// `autoFocus`). The page, its note and the end of what covers them (the
/// palette the note was picked in) come in any order.
struct PageArrival {
    /// The pane a page came on screen in, until its note has the keys.
    var pane: MacPane.ID?
    /// That page's note, once built and in use.
    weak var note: MacNoteTextView?
    /// Something over the pages has the keyboard.
    var covered = false
}

extension PaneArea {
    func pageArrived(in pane: MacPane.ID) {
        arrival.pane = pane
        // The last page's, or this one's from before what may cover it now.
        arrival.note = nil
    }

    func noteArrived(_ note: MacNoteTextView) {
        arrival.note = note
        settleArrival()
    }

    /// A field of the page that took the keys itself keeps them.
    func settleArrival() {
        guard !arrival.covered, let box = focusedBox, box.pane == arrival.pane,
              let note = arrival.note, note.window != nil, note.isDescendant(of: box) else { return }
        arrival.pane = nil
        if !box.hasKeys { note.takeKeysOnArrival() }
    }
}

extension EditorHandle {
    /// The note's page is the one in use.
    func arrive() {
        guard let note = session?.textView else { return }
        sequence(first: note as NSView, next: \.superview).lazy.compactMap { $0 as? PaneArea }.first?.noteArrived(note)
    }
}

extension MacNoteTextView {
    /// A note with no line of words has none to go on with: a caret in a card
    /// turns it to its code, so the keys wait for a click.
    fileprivate func takeKeysOnArrival() {
        guard let caret = arrivalCaret else { return }
        setSelectedRange(caret)
        window?.makeFirstResponder(self)
    }

    /// Where the caret was left; in a note opened now the end of its title, or
    /// its first words when it has none (Tauri's note-pane).
    var arrivalCaret: NSRange? {
        guard let styler, let storage = textStorage else { return nil }
        let text = string as NSString, start = styler.frontmatter.map(NSMaxRange) ?? 0
        guard selectedRange() == NSRange(location: start, length: 0) else { return selectedRange() }
        if let title = MacMarkdownStyler.titleLine(text, after: styler.frontmatter) {
            return NSRange(location: NSMaxRange(MacMarkdownStyler.trimmingNewline(title, text)), length: 0)
        }
        var line = NSRange(location: start, length: 0), isEmpty = true
        while NSMaxRange(line) < text.length {
            line = text.lineRange(for: NSRange(location: NSMaxRange(line), length: 0))
            if BlockModel.isBlank(text.substring(with: line)) { continue }
            isEmpty = false
            guard styler.isWords(line, in: storage), PostBlock.at(line.location, in: text) == nil else { continue }
            return NSRange(location: firstWord(after: line.location) ?? line.location, length: 0)
        }
        return isEmpty ? NSRange(location: start, length: 0) : nil
    }
}
