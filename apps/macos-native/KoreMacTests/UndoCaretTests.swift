import AppKit
import XCTest
@testable import Kore_Native

/// Where Undo and Redo leave the caret: never before a line's words, in the
/// marker Kore hides, where the next key would break the title or the item.
@MainActor final class UndoCaretTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("undo-caret-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func testTheCaretStaysOutOfHiddenMarkers() throws {
        let edits: [(name: String, text: String, caret: Int, edit: (MacNoteTextView, EditorSession) -> Void)] = [
            ("Return over a title", "# Plan\n\nBody\n", 2, { view, _ in view.insertNewline(nil) }),
            ("Return over a heading", "Words\n\n## Plan\n", 10, { view, _ in view.insertNewline(nil) }),
            ("Backspace at a title", "# Plan\n\nBody\n", 2, { view, _ in view.deleteBackward(nil) }),
            ("Backspace at an item", "- one\n- two\n", 8, { view, _ in view.deleteBackward(nil) }),
            ("Tab in an item", "- one\n- two\n", 10, { view, _ in view.insertTab(nil) }),
            ("Shift-Tab in an item", "- one\n  - two\n", 12, { view, _ in view.insertBacktab(nil) }),
            ("Return in an item", "- one two\n", 6, { view, _ in view.insertNewline(nil) }),
            ("a tick elsewhere", "- [ ] one\n\nBody\n", 13, { _, session in session.toggleTask(lineStart: 0) }),
        ]
        for (index, (name, text, caret, edit)) in edits.enumerated() {
            let vault = Vault(root: root), file = "Note \(index).md"
            try text.write(to: vault.url(for: file), atomically: true, encoding: .utf8)
            let session = EditorSession(path: file, vault: vault), own = NoteEditors([session]), view = own.views[0]
            defer { own.close() }
            let manager = session.history.manager
            manager.groupsByEvent = false
            XCTAssertTrue(own.window.makeFirstResponder(view))
            view.setSelectedRange(NSRange(location: caret, length: 0))
            manager.beginUndoGrouping()
            edit(view, session)
            manager.endUndoGrouping()
            let edited = view.string, after = view.selectedRange()
            XCTAssertNotEqual(edited, text, name)
            manager.undo()
            XCTAssertEqual(view.string, text, name)
            let undone = view.selectedRange()
            expectOutOfMarker(view, "\(name), undone")
            manager.redo()
            XCTAssertEqual(view.string, edited, name)
            expectOutOfMarker(view, "\(name), made again")
            print("[undo caret] \(name): \(caret), edited \(after), undone \(undone), redone \(view.selectedRange())")
        }
    }

    private func expectOutOfMarker(_ view: MacNoteTextView, _ step: String) {
        let caret = view.selectedRange()
        XCTAssertGreaterThanOrEqual(caret.location, NoteLine(at: caret.location, in: view.string as NSString).words, step)
    }

    /// PROBE: what AppKit does by itself, with no Kore code around it.
    func testProbePlainTextView() {
        print("[undo caret] \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let edits: [(String, Int, NSRange, String)] = [
            ("insert before the caret's word", 2, NSRange(location: 0, length: 0), "\n"),
            ("replace above the caret", 9, NSRange(location: 0, length: 2), "## "),
            ("replace below the caret", 2, NSRange(location: 8, length: 4), "Other"),
        ]
        for (name, caret, range, string) in edits {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let view = NSTextView(usingTextLayoutManager: true)
            view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
            view.allowsUndo = true
            window.contentView?.addSubview(view)
            window.makeFirstResponder(view)
            view.string = "# Plan\n\nBody\n"
            view.setSelectedRange(NSRange(location: caret, length: 0))
            guard let manager = view.undoManager else { return XCTFail("no undo manager") }
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            if view.shouldChangeText(in: range, replacementString: string) {
                view.textStorage?.replaceCharacters(in: range, with: string)
                view.didChangeText()
            }
            manager.endUndoGrouping()
            let edited = view.selectedRange()
            manager.undo()
            let undone = view.selectedRange()
            manager.redo()
            print("[undo caret] plain, \(name): \(caret), edited \(edited), undone \(undone), redone \(view.selectedRange())")
            window.close()
        }
    }
}
