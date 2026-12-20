import UIKit

/// Obsidian's marks under the finger (`NoteMarks`): a tap on a task's box
/// completes or reopens it, a hold offers its five states, a tap on a
/// footnote's number shows its words.
extension NoteEditor.Coordinator {
    /// Ticks the box at `box`, or clears it (an open state, in progress or
    /// deferred, is done). Returns whether it was closed before.
    func setDone(_ box: NSRange, in view: UITextView) -> Bool {
        let state = taskState(box, in: view)
        setTask(box, to: state.toggled, in: view)
        return state.isClosed
    }

    /// The state the mark at `box` writes.
    func taskState(_ box: NSRange, in view: UITextView) -> NoteMarks.TaskState {
        NoteMarks.TaskState(mark: (view.textStorage.string as NSString).substring(with: box)) ?? .todo
    }

    /// Writes `state`'s mark into the box; done leaves a `@repeat` task's
    /// next occurrence, as a tick does.
    func setTask(_ box: NSRange, to state: NoteMarks.TaskState, in view: UITextView) {
        let before = view.textStorage.string
        view.edit(box, state.mark)
        if state == .done { addOccurrences(since: before, in: view) }
    }

    /// A hold on a box: its states, the current one ticked.
    func showTaskMenu(_ box: NSRange, at point: CGPoint, in view: UITextView) {
        Haptics.impact(.medium)
        taskMenu?.show(current: taskState(box, in: view), at: point) { [weak self, weak view] state in
            guard let self, let view else { return }
            self.setTask(box, to: state, in: view)
            self.scheduleSave()
        }
    }

    /// A tap on a footnote's number: its words in the preview card; a tap
    /// on the card goes to them, in the list at the note's foot.
    func showFootnote(_ id: String, at point: CGPoint, in view: UITextView) {
        let text = view.textStorage.string
        let words = NoteMarks.definitions(in: text)[id] ?? "No words for this footnote yet."
        guard let window = view.window, let hit = view.closestPosition(to: point) else { return }
        Haptics.selection()
        let anchor = view.convert(view.caretRect(for: hit), to: window)
        WikiLinkPreview.show(title: "Footnote \(id)", markdown: words, near: anchor, in: window) { [weak view] in
            guard let view, let line = NoteMarks.definitionRange(id, in: text as NSString) else { return }
            if !view.isFirstResponder { _ = view.becomeFirstResponder() }
            view.selectedRange = NSRange(location: NSMaxRange(line), length: 0)
            view.scrollRangeToVisible(line)
        }
    }
}
