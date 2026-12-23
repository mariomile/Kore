import AppKit
import XCTest
@testable import Kore_Native

/// Two notes open in one window: each has its own Undo, and an edit made
/// while the keys are elsewhere is undone from where they are.
@MainActor final class EditorHistoryTests: XCTestCase {
    private var root: URL!
    private var window: NSWindow!
    private var one: EditorSession!
    private var two: EditorSession!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("editor-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        one = try open("One.md", at: 0)
        two = try open("Two.md", at: 400)
    }

    override func tearDown() async throws {
        for session in [one, two] { session?.flush(); session?.stopWatching(); session?.history.dropSteps() }
        (one, two, window) = (nil, nil, nil)
        try? FileManager.default.removeItem(at: root)
    }

    private func open(_ name: String, at x: CGFloat) throws -> EditorSession {
        let vault = Vault(root: root)
        try "- [ ] task\n".write(to: vault.url(for: name), atomically: true, encoding: .utf8)
        let session = EditorSession(path: name, vault: vault)
        let view = MacNoteTextView(usingTextLayoutManager: true)
        view.frame = NSRect(x: x, y: 0, width: 400, height: 400)
        view.allowsUndo = true
        view.isRichText = false
        view.delegate = session
        view.textStorage?.delegate = session.styler
        session.textView = view
        window.contentView?.addSubview(view)
        session.load()
        turn()
        return session
    }

    /// The end of the event an edit was made in, where its undo group closes.
    private func turn() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    private func type(_ words: String, in session: EditorSession) throws {
        let view = try XCTUnwrap(session.textView)
        XCTAssertTrue(window.makeFirstResponder(view))
        view.insertText(words, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
        turn()
    }

    private func tick(_ session: EditorSession) { session.toggleTask(lineStart: 0); turn() }
    private func text(_ session: EditorSession) -> String { session.textView?.string ?? "" }

    func testEachNoteUndoesItsOwnTyping() throws {
        try type("one", in: one)
        try type("two", in: two)
        XCTAssertTrue(one.textView?.undoManager === one.history.manager)
        one.textView?.undoManager?.undo()
        XCTAssertEqual(text(one), "- [ ] task\n")
        XCTAssertEqual(text(two), "- [ ] task\ntwo")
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
        tick(one)
        tick(two)
        tick(two)
        keys.undo()
        XCTAssertEqual([text(one), text(two)], ["- [x] task\n", "- [x] task\n"], "the last one first")
        keys.undo()
        XCTAssertEqual(text(two), "- [ ] task\n")
        keys.undo()
        XCTAssertEqual(text(one), "- [ ] task\n", "each tick has a step of its own")
        keys.redo()
        XCTAssertEqual(text(one), "- [x] task\n")
    }

    /// A repeating task's tick changes the text twice, in one step.
    func testAnEditInTwoPartsIsOneStepElsewhere() throws {
        try type("a", in: two)
        let view = try XCTUnwrap(one.textView)
        view.undoManager?.beginUndoGrouping()
        for words in ["x", "y"] { view.insertText(words, replacementRange: NSRange(location: 0, length: 0)) }
        view.undoManager?.endUndoGrouping()
        turn()
        two.history.manager.undo()
        XCTAssertEqual([text(one), text(two)], ["- [ ] task\n", "- [ ] task\na"])
        two.history.manager.undo()
        XCTAssertEqual(text(two), "- [ ] task\n", "then this note's own")
    }

    /// A step never undoes another edit than its own.
    func testAStepGoesOnceTheNoteIsTypedInAgain() throws {
        window.makeFirstResponder(nil)
        tick(one)
        try type("later", in: one)
        window.undoManager?.undo()
        XCTAssertEqual(text(one), "- [x] task\nlater")
    }

    /// A block dragged from the note with the keys: it lands there, the keys
    /// follow it, and it leaves here. Undo gives it back before it goes there.
    func testABlockThatMovedGoesBackInTwoSteps() throws {
        try type("x", in: one)
        let view = try XCTUnwrap(two.textView)
        view.insertText("block\n", replacementRange: NSRange(location: 0, length: 0))
        window.makeFirstResponder(view)
        turn()
        one.textView?.insertText("", replacementRange: NSRange(location: 0, length: 11))
        turn()
        XCTAssertEqual([text(one), text(two)], ["x", "block\n- [ ] task\n"])
        two.history.manager.undo()
        XCTAssertEqual([text(one), text(two)], ["- [ ] task\nx", "block\n- [ ] task\n"])
        two.history.manager.undo()
        XCTAssertEqual(text(two), "- [ ] task\n")
    }

    /// Ticked here from the window, then the keys came here and another note
    /// was ticked: the window's step is not that note's.
    func testAStepNeverReachesThroughToAThirdPlace() throws {
        window.makeFirstResponder(nil)
        tick(one)
        window.makeFirstResponder(one.textView)
        tick(two)
        window.undoManager?.undo()
        XCTAssertEqual([text(one), text(two)], ["- [x] task\n", "- [x] task\n"])
        one.history.manager.undo()
        XCTAssertEqual([text(one), text(two)], ["- [x] task\n", "- [ ] task\n"])
        one.history.manager.undo()
        XCTAssertEqual(text(one), "- [ ] task\n")
    }
}
