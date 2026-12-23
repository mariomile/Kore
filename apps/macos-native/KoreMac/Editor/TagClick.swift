import AppKit

/// A click on a `#tag` (Tauri's use-tag-actions.ts): it opens the tag. On a
/// day's note it asks first, since the line may be a note of its own.
extension EditorSession {
    func clickTag(_ tag: String, at point: NSPoint) {
        guard vault.naming.daily.date(of: path) != nil, let view = textView, view.isEditable else { return showTag(tag) }
        let text = view.string as NSString
        guard text.length > 0 else { return }
        let index = min(view.characterIndexForInsertion(at: point), text.length - 1)
        let line = MacMarkdownStyler.trimmingNewline(text.lineRange(for: NSRange(location: index, length: 0)), text)
        let words = text.substring(with: line)
        let menu = NSMenu()
        menu.addItem(BlockMenuItem("Open #\(tag)", icon: "Hash") { [weak self] in self?.showTag(tag) })
        menu.addItem(BlockMenuItem("Turn this line into a #\(tag) note", icon: "NotePlus") { [weak self] in
            self?.makeNote(of: line, reading: words, tagged: tag)
        })
        let chip = view.linkRect(at: point, .macTag)
        menu.popUp(positioning: nil, at: NSPoint(x: chip.minX, y: chip.maxY + MacTokens.space1), in: view)
    }

    private func showTag(_ tag: String) {
        flush()
        MainActor.assumeIsolated { MacSession.current?.go(.tag(tag)) }
    }

    /// The line's words name a new note of the tag's type; the line becomes a
    /// link to it and keeps the tag, so the day stays among the tag's notes.
    /// Nothing happens when the line changed under the open menu.
    private func makeNote(of line: NSRange, reading words: String, tagged tag: String) {
        guard let text = textView.map({ $0.string as NSString }), NSMaxRange(line) <= text.length, text.substring(with: line) == words else { return }
        let converted = TagLineConversion.convert(line: words, tag: tag)
        let made: String? = MainActor.assumeIsolated {
            guard let session = MacSession.current, let store = session.store else { return nil }
            let note = if let type = store.type(NoteType.fold(tag)) {
                store.newNote(of: type, titled: converted.title)
            } else {
                store.newNote(titled: converted.title, in: vault.newNoteFolder, values: [:], tags: [tag])
            }
            if note == nil { session.notify("Couldn\u{2019}t make a note from this line.", failed: true) }
            return note?.path
        }
        guard let made, replace(line, with: TagLineConversion.link(converted, to: made).line) else { return }
        flush()
        MainActor.assumeIsolated { MacSession.current?.go(.note(made)) }
    }
}
