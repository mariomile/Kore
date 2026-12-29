import AppKit
import XCTest
@testable import Kore_Native

/// Two notes open in one window: each has its own Undo, and an edit made
/// while the keys are elsewhere is undone from where they are.
@MainActor final class EditorHistoryTests: XCTestCase {
    private var root: URL!
    private var editors: NoteEditors!
    private var window: NSWindow!
    private var one: EditorSession!
    private var two: EditorSession!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("editor-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        (one, two) = (try note("One.md"), try note("Two.md"))
        editors = NoteEditors([one, two])
        window = editors.window
        // A whole test runs inside one event, and a manager keeps one group for
        // an event: `step` stands for the event here.
        for manager in [window.undoManager, one.history.manager, two.history.manager] { manager?.groupsByEvent = false }
    }

    override func tearDown() async throws {
        for session in [one, two] { session?.flush(); session?.history.dropSteps() }
        editors?.close()
        (one, two, window, editors) = (nil, nil, nil, nil)
        try? FileManager.default.removeItem(at: root)
    }

    private func note(_ name: String, _ text: String = "- [ ] task\n\n") throws -> EditorSession {
        let vault = Vault(root: root)
        try text.write(to: vault.url(for: name), atomically: true, encoding: .utf8)
        return EditorSession(path: name, vault: vault)
    }

    /// One event with an edit in it: a group on each manager the edit leaves
    /// something on, its note's own and, made without the keys, `keys`.
    private func step(_ managers: UndoManager?..., edit: () -> Void) {
        let managers = managers.compactMap { $0 }
        managers.forEach { $0.beginUndoGrouping() }
        edit()
        managers.forEach { $0.endUndoGrouping() }
    }

    private func type(_ words: String, in session: EditorSession) throws {
        let view = try XCTUnwrap(session.textView)
        XCTAssertTrue(window.makeFirstResponder(view))
        step(session.history.manager) {
            view.insertText(words, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        }
    }

    private func tick(_ session: EditorSession, keys: UndoManager?) {
        step(session.history.manager, keys) { session.toggleTask(lineStart: 0) }
    }

    private func text(_ session: EditorSession) -> String { session.textView?.string ?? "" }

    func testABoxThatWaitsIsApprovedOnlyAsThePageShowsIt() throws {
        let vault = Vault(root: root)
        try "- [?] Send the offer\n  - Then: write to Ada\n".write(to: vault.url(for: one.path), atomically: true, encoding: .utf8)
        one.checkDisk()
        XCTAssertTrue(text(one).contains("write to Ada"))
        let changed = "- [?] Send the offer\n  - Then: write to everyone\n"
        try changed.write(to: vault.url(for: one.path), atomically: true, encoding: .utf8)
        one.toggleTask(lineStart: 0)
        XCTAssertEqual(try vault.read(one.path), changed, "nothing is written")
        XCTAssertEqual(text(one), changed, "the page shows the new step")
        tick(one, keys: window.undoManager)
        XCTAssertFalse(text(one).contains("[?]"), "once shown, it can be approved")
    }

    func testEachNoteUndoesItsOwnTyping() throws {
        try type("one", in: one)
        try type("two", in: two)
        XCTAssertTrue(one.textView?.undoManager === one.history.manager)
        one.textView?.undoManager?.undo()
        XCTAssertEqual(text(one), "- [ ] task\n\n")
        XCTAssertEqual(text(two), "- [ ] task\n\ntwo")
        two.history.manager.undo()
        XCTAssertEqual([text(one), text(two)], ["- [ ] task\n\n", "- [ ] task\n\n"], "an undo is no edit: it leaves no step here")
    }

    func testReadingANoteAgainLeavesTheOthersUndo() throws {
        try type("one", in: one)
        two.load()
        XCTAssertTrue(one.history.manager.canUndo)
        XCTAssertFalse(two.history.manager.canUndo)
    }

    func testATickWithoutTheKeysIsUndoneAndRedoneFromTheWindow() throws {
        window.makeFirstResponder(nil)
        let keys = try XCTUnwrap(window.undoManager)
        tick(one, keys: keys)
        tick(two, keys: keys)
        tick(two, keys: keys)
        keys.undo()
        XCTAssertEqual([text(one), text(two)], ["- [x] task\n\n", "- [x] task\n\n"], "the last one first")
        keys.undo()
        XCTAssertEqual(text(two), "- [ ] task\n\n")
        keys.undo()
        XCTAssertEqual(text(one), "- [ ] task\n\n", "each tick has a step of its own")
        keys.redo()
        XCTAssertEqual(text(one), "- [x] task\n\n")
    }

    /// A repeating task's tick changes the text twice, in one step.
    func testAnEditInTwoPartsIsOneStepElsewhere() throws {
        try type("a", in: two)
        let view = try XCTUnwrap(one.textView)
        step(one.history.manager, two.history.manager) {
            for words in ["x", "y"] { view.insertText(words, replacementRange: NSRange(location: 0, length: 0)) }
        }
        two.history.manager.undo()
        XCTAssertEqual([text(one), text(two)], ["- [ ] task\n\n", "- [ ] task\n\na"])
        two.history.manager.undo()
        XCTAssertEqual(text(two), "- [ ] task\n\n", "then this note's own")
    }

    /// Return at a title's first letter, undone: the caret is at that letter
    /// again, not before the hidden `# `, where words would end the title.
    func testWordsAfterAnUndoneReturnGoIntoTheTitle() throws {
        let session = try note("Title.md", "# Plan\n\nBody\n"), own = NoteEditors([session]), view = own.views[0]
        defer { own.close() }
        let manager = session.history.manager
        manager.groupsByEvent = false
        XCTAssertTrue(own.window.makeFirstResponder(view))
        view.setSelectedRange(NSRange(location: 2, length: 0))
        step(manager) { view.insertNewline(nil) }
        XCTAssertEqual(view.string, "\n# Plan\n\nBody\n", "the title goes down whole")
        manager.undo()
        step(manager) { view.insertText("My ", replacementRange: view.selectedRange()) }
        XCTAssertEqual(view.string, "# My Plan\n\nBody\n")
    }

    /// A step never undoes another edit than its own.
    func testAStepGoesOnceTheNoteIsTypedInAgain() throws {
        window.makeFirstResponder(nil)
        tick(one, keys: window.undoManager)
        try type("later", in: one)
        window.undoManager?.undo()
        XCTAssertEqual(text(one), "- [x] task\n\nlater")
    }

    /// A block dragged from the note with the keys: it lands there, the keys
    /// follow it, and it leaves here. Undo gives it back before it goes there.
    func testABlockThatMovedGoesBackInTwoSteps() throws {
        try type("x", in: one)
        let view = try XCTUnwrap(two.textView)
        step(two.history.manager, one.history.manager) {
            view.insertText("block\n", replacementRange: NSRange(location: 0, length: 0))
        }
        window.makeFirstResponder(view)
        step(one.history.manager, two.history.manager) {
            one.textView?.insertText("", replacementRange: NSRange(location: 0, length: 12))
        }
        XCTAssertEqual([text(one), text(two)], ["x", "block\n- [ ] task\n\n"])
        two.history.manager.undo()
        XCTAssertEqual([text(one), text(two)], ["- [ ] task\n\nx", "block\n- [ ] task\n\n"])
        two.history.manager.undo()
        XCTAssertEqual(text(two), "- [ ] task\n\n")
    }

    /// Ticked here from the window, then the keys came here and another note
    /// was ticked: the window's step is not that note's.
    func testAStepNeverReachesThroughToAThirdPlace() throws {
        window.makeFirstResponder(nil)
        tick(one, keys: window.undoManager)
        window.makeFirstResponder(one.textView)
        tick(two, keys: one.history.manager)
        window.undoManager?.undo()
        XCTAssertEqual([text(one), text(two)], ["- [x] task\n\n", "- [x] task\n\n"])
        one.history.manager.undo()
        XCTAssertEqual([text(one), text(two)], ["- [x] task\n\n", "- [ ] task\n\n"])
        one.history.manager.undo()
        XCTAssertEqual(text(one), "- [ ] task\n\n")
    }
}
