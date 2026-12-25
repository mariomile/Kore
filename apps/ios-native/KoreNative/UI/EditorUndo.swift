import UIKit

/// The editor's text view: its Undo and Redo are its own (`EditorUndo`),
/// not the window's list, which other fields and UIKit's typing write in.
class HistoryTextView: UITextView {
    private lazy var undoing = EditorUndo(self)
    override var undoManager: UndoManager? { undoing }

    /// Undo or Redo is about to put this change in the text.
    var onUndo: ((TextHistory.Change) -> Void)?
    /// And is done, the selection set.
    var onUndone: (() -> Void)?

    // Cut, a corrected word, an answer from the AI: a step of its own that
    // gives the selection back.
    override func replace(_ range: UITextRange, withText text: String) {
        let start = offset(from: beginningOfDocument, to: range.start)
        undoing.willReplace(NSRange(location: start, length: offset(from: range.start, to: range.end)))
        super.replace(range, withText: text)
    }

    override func paste(_ sender: Any?) {
        undoing.seal()
        super.paste(sender)
        undoing.seal()
    }
}

/// What a shake, three fingers and ⌘Z ask for Undo, over the note's
/// `TextHistory`. UIKit registers a step for each run of typing, which holds
/// places in the text; the editor's own edits between two of them moved
/// those places, and Undo gave back the wrong letters. So UIKit registers
/// nothing here: the history hears of every change from the text itself.
final class EditorUndo: UndoManager {
    private enum Way { case undo, redo }
    /// Where a key is: with the delegate, which may write what it does, or
    /// left to UIKit, which writes over `left`.
    private enum Key: Equatable { case deciding, left(NSRange) }

    let history = TextHistory("")
    private weak var view: HistoryTextView?
    /// What is running now.
    private var way: Way?
    private var key: Key?
    private var willClose = false

    init(_ view: HistoryTextView) {
        self.view = view
        super.init()
        disableUndoRegistration()
        history.onStep = { [weak self] in MainActor.assumeIsolated {
            self?.share(.undo)
            self?.closeLater()
        } }
    }

    // MARK: What the text view tells

    /// A key, as `shouldChangeTextIn` hears of it. `decide` writes what the
    /// key does and returns false, or leaves it to UIKit and returns true:
    /// the key then ends with `textViewDidChange`.
    @MainActor
    fileprivate func key(_ letters: String, over range: NSRange, decide: () -> Bool) -> Bool {
        guard let view, way == nil else { return decide() }
        history.willType(letters, over: range, selection: view.selectedRange, isComposing: isComposing)
        key = .deciding
        let isLeft = decide()
        key = .left(range)
        if !isLeft { endTurn() }
        return isLeft
    }

    /// `textViewDidChange`: a key left to UIKit is written.
    @MainActor
    func textChanged() {
        if case .left = key { endTurn() }
    }

    /// An edit of the editor's own comes next; what one event edits is one step.
    @MainActor
    func willEdit() {
        guard let view, way == nil, key != .deciding else { return }
        // What nobody announced (a composed word settled) was an event before this one.
        if !willClose { endTurn() }
        key = nil
        history.willEdit(selection: view.selectedRange)
        closeLater()
    }

    /// UIKit replaces words: by a key it told the delegate of, or by itself.
    @MainActor
    fileprivate func willReplace(_ range: NSRange) {
        if key != .left(range) { willEdit() }
    }

    /// What was written before and what comes next are two steps, also when both read as typing.
    @MainActor
    func seal() {
        endTurn()
        history.seal()
    }

    /// Letters UIKit has not settled: marked text, dictation, Writing Tools at work.
    @MainActor
    private var isComposing: Bool {
        guard let view else { return false }
        return view.markedTextRange != nil || view.isWritingToolsActive || view.textInputMode?.primaryLanguage == "dictation"
    }

    @MainActor
    private func endTurn() {
        guard let view, way == nil else { return }
        key = nil
        history.endTurn(selection: view.selectedRange, isComposing: isComposing)
    }

    /// The event ends with this pass of the run loop. Not for a key left to
    /// UIKit and not written yet: the on-screen keyboard asks the delegate in
    /// one pass and writes in a later one.
    @MainActor
    private func closeLater() {
        guard !willClose else { return }
        willClose = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.willClose = false
                if case .left = self.key { return }
                self.endTurn()
            }
        }
    }

    // MARK: Undo and Redo

    override var canUndo: Bool { history.canUndo }
    override var canRedo: Bool { history.canRedo }
    override var isUndoing: Bool { way == .undo }
    override var isRedoing: Bool { way == .redo }
    override var undoActionName: String { history.undoesTyping ? "Typing" : "" }
    override var redoActionName: String { "" }
    override func undo() { MainActor.assumeIsolated { run(.undo) } }
    override func undoNestedGroup() { undo() }
    override func redo() { MainActor.assumeIsolated { run(.redo) } }

    override func removeAllActions() {
        MainActor.assumeIsolated {
            guard let view else { return }
            history.clear(view.textStorage.string as NSString)
            view.window?.undoManager?.removeAllActions(withTarget: view)
        }
    }

    @MainActor
    private func run(_ way: Way) {
        guard let view, self.way == nil else { return }
        if view.markedTextRange != nil { view.unmarkText() }
        endTurn()
        self.way = way
        defer { self.way = nil }
        let write = { (change: TextHistory.Change) in
            view.onUndo?(change)
            view.write(change.range, change.string)
        }
        let settle = { (selection: NSRange) in
            let length = view.textStorage.length, location = min(selection.location, length)
            view.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
            view.delegate?.textViewDidChange?(view)
            view.onUndone?()
        }
        switch way {
        case .undo: history.undo(write: write, settle: settle)
        case .redo: history.redo(write: write, settle: settle)
        }
    }

    /// The window's list gets one entry for each step: with the keyboard
    /// down (a box ticked while reading) a shake asks the window, not the
    /// note. Each takes back whatever step is last by then, so one left over
    /// after an Undo in the note does nothing.
    @MainActor
    private func share(_ way: Way) {
        guard let view else { return }
        view.window?.undoManager?.registerUndo(withTarget: view) { view in
            view.editorUndo?.share(way == .undo ? .redo : .undo)
            view.editorUndo?.run(way)
        }
    }
}

extension UITextView {
    /// The editor's own Undo; nil in any other field.
    var editorUndo: EditorUndo? { undoManager as? EditorUndo }

    /// `shouldChangeTextIn`, for a text that keeps its Undo: `decide` as in `EditorUndo.key`.
    func undoableKey(_ letters: String, over range: NSRange, decide: () -> Bool) -> Bool {
        editorUndo?.key(letters, over: range, decide: decide) ?? decide()
    }

    /// Replaces text as typing does, undoable: the editor's own edits (a
    /// list carried on with Return, a removed marker, a slash command, a
    /// picked link or tag, a pasted link, the toolbar, block actions).
    ///
    /// `selecting` is where the selection stands after it: told together, the
    /// keyboard reads the note once, not twice.
    func edit(_ range: NSRange, _ string: String, selecting: NSRange? = nil) {
        editorUndo?.willEdit()
        write(range, string, selecting: selecting)
    }

    /// The text system hears of it as of typing: the keyboard otherwise
    /// keeps a stale picture of the text.
    fileprivate func write(_ range: NSRange, _ string: String, selecting: NSRange? = nil) {
        inputDelegate?.textWillChange(self)
        if selecting != nil { inputDelegate?.selectionWillChange(self) }
        textStorage.replaceCharacters(in: range, with: string)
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
        edit(change.range, change.string)
    }

    /// `editWhole` that Undo doesn't take back: what it writes is already
    /// true elsewhere (a published link). Undo starts over, as after a
    /// change from disk.
    func settleWhole(_ next: String) {
        let change = TextChange(from: textStorage.string, to: next)
        write(change.range, change.string)
        undoManager?.removeAllActions()
    }
}
