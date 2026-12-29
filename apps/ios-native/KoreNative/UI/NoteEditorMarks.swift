import UIKit

/// Obsidian's marks under the finger (`NoteMarks`): a tap on a task's box
/// completes or reopens it, a hold offers its five states, a tap on a
/// footnote's number shows its words.
extension NoteEditor.Coordinator {
    /// Ticks the box at `box`, or clears it (an open state, in progress or
    /// deferred, is done). Returns whether it was closed before, nil when the
    /// box stays as it is (`setTask`).
    func setDone(_ box: NSRange, in view: UITextView) -> Bool? {
        let state = taskState(box, in: view)
        return setTask(box, to: state.toggled, in: view) ? state.isClosed : nil
    }

    /// The state the mark at `box` writes.
    func taskState(_ box: NSRange, in view: UITextView) -> NoteMarks.TaskState {
        NoteMarks.TaskState(mark: (view.textStorage.string as NSString).substring(with: box)) ?? .todo
    }

    /// Writes `state`'s mark into the box; done leaves a `@repeat` task's
    /// next occurrence, as a tick does, and approves one that waits for an
    /// ok: its details are right under it. When the file asks for something
    /// else by now, false: the page shows that first, and nothing is written.
    @discardableResult
    func setTask(_ box: NSRange, to state: NoteMarks.TaskState, in view: UITextView) -> Bool {
        let before = view.textStorage.string
        if state == .done, taskState(box, in: view) == .waiting {
            guard isUpToDate || vault.stillSays(of: box.location - 1, in: before, path) else {
                diskChanged()
                Operations.shared.fail("Approving task", "It changed meanwhile. Read it again first.")
                Haptics.notify(.warning)
                return false
            }
            let edit = Vault.approval(at: box.location - 1, in: before)
            view.edit(edit.range, edit.text)
            // At once: a last step that arrives next must find it approved.
            flush()
            return true
        }
        view.edit(box, state.mark)
        if state == .done { addOccurrences(since: before, in: view) }
        return true
    }

    /// The box a hold at `point` is on: its own column only, so the gutter
    /// beside a nested task still lifts it. None while blocks are selected.
    func boxHeld(at point: CGPoint, in view: UITextView) -> NSRange? {
        guard blockSelector?.active != true, let box = checkbox(at: point, in: view),
              let style = view.textStorage.attribute(.paragraphStyle, at: box.location, effectiveRange: nil) as? NSParagraphStyle else { return nil }
        // Where `MarkerFragment` draws it: one line wide, left of the text column.
        let words = view.textContainerInset.left + view.textContainer.lineFragmentPadding + style.firstLineHeadIndent
        return point.x >= words - style.minimumLineHeight - Tokens.space2 && point.x < words + 2 ? box : nil
    }

    /// A hold on a box: opens its states as the box is now.
    func taskMenu(_ box: NSRange, at point: CGPoint, in view: UITextView) -> () -> Void {
        let state = taskState(box, in: view), pick = taskPick(box, in: view)
        return { [weak self] in self?.taskMenu?.show(current: state, at: point, pick: pick) }
    }

    /// Writes a state picked later for the box as it is now, only while its
    /// line, and for an approval what is under it, still reads the same: sync
    /// may change the note under the open menu.
    func taskPick(_ box: NSRange, in view: UITextView) -> (NoteMarks.TaskState) -> Void {
        let now = view.textStorage.string as NSString
        let line = now.lineRange(for: box)
        let words = now.substring(with: line), thread = TaskThread(at: box.location, in: now)
        return { [weak self, weak view] state in
            guard let self, let view else { return }
            let text = view.textStorage.string as NSString
            guard NSMaxRange(line) <= text.length, text.substring(with: line) == words,
                  state != .done || self.taskState(box, in: view) != .waiting || TaskThread(at: box.location, in: text).reads(as: thread) else { return Haptics.notify(.warning) }
            if self.setTask(box, to: state, in: view) { self.scheduleSave() }
        }
    }

    /// A tap on a footnote's number: its words in the preview card; a tap
    /// on the card goes to them, in the list at the note's foot.
    func showFootnote(_ id: String, at point: CGPoint, in view: UITextView) {
        let words = NoteMarks.definitions(in: view.textStorage.string)[id] ?? "No words for this footnote yet."
        guard let window = view.window, let hit = view.closestPosition(to: point) else { return }
        Haptics.selection()
        let anchor = view.convert(view.caretRect(for: hit), to: window)
        WikiLinkPreview.show(title: "Footnote \(id)", markdown: words, near: anchor, in: window) { [weak view] in
            // Read again: a sync can change the note while the card is open.
            guard let view, let line = NoteMarks.definitionRange(id, in: view.textStorage.string as NSString) else { return }
            if !view.isFirstResponder { _ = view.becomeFirstResponder() }
            view.selectedRange = NSRange(location: NSMaxRange(line), length: 0)
            view.scrollRangeToVisible(line)
        }
    }
}
