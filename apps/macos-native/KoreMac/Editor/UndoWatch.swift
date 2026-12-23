import AppKit

/// Ends an undo or a redo as any other edit ends. AppKit (macOS 27) puts the
/// text back without `didChangeText`, so nothing heard of it: the file kept
/// the text from before ⌘Z until the next key, and lost the undo when the
/// note closed first.
@MainActor final class UndoWatch: NSObject {
    private weak var view: NSTextView?
    /// The text changed in the step under way, and nobody was told yet.
    private var isOwed = false
    /// The view is being told of a step that just ended.
    private(set) var isTelling = false

    init(_ view: NSTextView) {
        self.view = view
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(textEdited), name: NSTextStorage.didProcessEditingNotification, object: view.textStorage)
        // The window's undo manager is not the view's to name yet: `stepEnded` asks whose it is.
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
}
