import AppKit

/// Ends an undo or a redo as any other edit ends. AppKit (macOS 27) puts the
/// text back without `didChangeText`, so nothing heard of it: the file kept
/// the text from before ⌘Z until the next key, and lost the undo when the
/// note closed first.
@MainActor final class UndoWatch: NSObject {
    private weak var view: MacNoteTextView?
    /// The text changed in the step under way, and nobody was told yet.
    private var isOwed = false
    /// The view is being told of a step that just ended.
    private(set) var isTelling = false

    init(_ view: MacNoteTextView) {
        self.view = view
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(textEdited), name: NSTextStorage.didProcessEditingNotification, object: view.textStorage)
        // The view has no undo manager to name before its session: `stepEnded` asks whose it is.
        for name in [Notification.Name.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange] {
            center.addObserver(self, selector: #selector(stepBegins), name: name, object: nil)
        }
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            center.addObserver(self, selector: #selector(stepEnded), name: name, object: nil)
        }
    }

    /// The view said its text changed: nothing is owed.
    func told() { isOwed = false }

    @objc private func textEdited(_ note: Notification) {
        guard let storage = note.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters),
              let undo = view?.undoManager, undo.isUndoing || undo.isRedoing else { return }
        isOwed = true
    }

    @objc private func stepBegins(_ note: Notification) {
        guard let view, let undo = note.object as? UndoManager, undo === view.undoManager else { return }
        view.holdBeforeEdit()
    }

    @objc private func stepEnded(_ note: Notification) {
        guard isOwed, let view, let undo = note.object as? UndoManager, undo === view.undoManager else { return }
        isTelling = true
        defer { isTelling = false }
        view.didChangeText()
    }
}

extension MacNoteTextView {
    /// Undo or redo is putting the text back as it was, so nothing tidies it.
    var isRestoring: Bool {
        undoManager?.isUndoing == true || undoManager?.isRedoing == true || undoWatch?.isTelling == true
    }

    /// Makes an edit away from the caret (a click on a card or a task's box)
    /// whose Undo and Redo leave the caret where the words are written: AppKit
    /// selects what it puts back, and a card with the caret in it turns to its
    /// code. Called in the edit's own undo group.
    func keepingCaret(_ edit: () -> Void) {
        restoreOnUndo(selectedRange())
        edit()
        restoreOnUndo(selectedRange())
    }

    /// Letters typed after a pause of a second are a step of Undo of their own.
    func endStepAfterPause(_ replaced: NSRange) {
        let now = CACurrentMediaTime()
        defer { lastTyped = now }
        if now - lastTyped > 1, replaced.location == NSNotFound, !hasMarkedText() { breakUndoCoalescing() }
    }

    /// Before an edit of whole blocks and after it, in its own undo group:
    /// Undo and Redo leave the same blocks selected.
    func keepBlocksOnUndo() {
        restoreOnUndo(selectedRange(), blocks: session?.blockMode == true)
    }

    /// One on each side of the edit: the last to run, in Undo as in Redo, has
    /// the selection of the text it leaves.
    private func restoreOnUndo(_ selection: NSRange, blocks: Bool = false) {
        undoManager?.registerUndo(withTarget: self) { view in
            MainActor.assumeIsolated {
                view.restoreOnUndo(selection, blocks: blocks)
                guard NSMaxRange(selection) <= (view.string as NSString).length else { return }
                if blocks { view.session?.blockMode = true }
                view.setSelectedRange(selection)
            }
        }
    }
}
