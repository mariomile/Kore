import AppKit

/// One editor's own Undo. Editors in a window shared the window's: opening a
/// note emptied it for all of them, and ⌘Z in one note could change another.
///
/// An edit made while the keys are elsewhere (a click on a task's box, a
/// property, a block dragged out into another note) also leaves a step where
/// ⌘Z goes then: the editor that has the keys, else the window. That step
/// undoes the edit here, and stands only while the edit is this note's last.
final class EditorHistory {
    let manager = UndoManager()
    /// Where the steps for edits made without the keys stand.
    private weak var elsewhere: UndoManager?
    /// The open group has its step already: a group is one step of Undo.
    private var stepped = false
    private var stepping = false
    private var groups: NSObjectProtocol?

    init() {
        groups = NotificationCenter.default.addObserver(forName: .NSUndoManagerDidOpenUndoGroup, object: manager, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.manager.groupingLevel == 1 else { return }
                self.stepped = false
            }
        }
    }

    deinit {
        if let groups { NotificationCenter.default.removeObserver(groups) }
    }

    /// Where ⌘Z goes in `window` now, for a step about to be left there: the
    /// note with the keys, else the window. The step becomes that note's last,
    /// so the ones it left elsewhere no longer stand for its last edit.
    static func reached(in window: NSWindow) -> UndoManager? {
        guard let note = (window.firstResponder as? MacNoteTextView)?.session?.history else { return window.undoManager }
        note.dropSteps()
        return note.manager
    }

    /// The text of `view`, this history's editor, changed.
    func changed(in view: NSView) {
        if stepping { return }
        guard let window = view.window, window.firstResponder !== view, !manager.isUndoing, !manager.isRedoing else { return dropSteps() }
        guard !stepped, let keys = Self.reached(in: window) else { return }
        if keys !== elsewhere { dropSteps() }
        elsewhere = keys
        stepped = true
        leaveStep(on: keys)
    }

    /// The text was read again from disk: no step fits it any more.
    func clear() {
        dropSteps()
        manager.removeAllActions()
    }

    /// The steps left elsewhere go. An undo manager does not hold its
    /// targets, so the editor calls this as it closes too.
    func dropSteps() {
        elsewhere?.removeAllActions(withTarget: self)
        elsewhere = nil
    }

    /// Undone, the step leaves its redo in the same place, and back.
    private func leaveStep(on keys: UndoManager) {
        keys.registerUndo(withTarget: self) { [weak keys] history in
            guard let keys else { return }
            let undoing = keys.isUndoing
            guard undoing ? history.manager.canUndo : history.manager.canRedo else { return }
            history.stepping = true
            if undoing { history.manager.undo() } else { history.manager.redo() }
            history.stepping = false
            history.leaveStep(on: keys)
        }
    }
}
