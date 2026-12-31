import AppKit
import XCTest
@testable import Kore_Native

/// Another writer changes the note on the page: its few new words change what
/// the lines around them are.
@MainActor final class WrittenElsewhereTests: XCTestCase {
    /// Opens `old`, lets another writer make it `new`, and hands over the page.
    private func rewritten(_ old: String, as new: String, _ check: (EditorSession, NSTextStorage) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-elsewhere-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root), file = vault.url(for: "Note.md")
        try old.write(to: file, atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault), editors = NoteEditors([session])
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        try new.write(to: file, atomically: true, encoding: .utf8)
        session.checkDisk()
        XCTAssertEqual(editors.views[0].string, new)
        try check(session, XCTUnwrap(editors.views[0].textStorage))
        editors.close()
    }

    /// `private: true` lands under a line of dashes that was already there:
    /// nothing in the note asks the web for a preview any more.
    func testANoteMadePrivateIsPrivateAtOnce() throws {
        let words = String(repeating: "The tide turns.\n\n", count: 600)
        try rewritten("---\ntitle: Tides\n\n" + words, as: "---\ntitle: Tides\nprivate: true\n---\n\n" + words) { session, _ in
            XCTAssertFalse(session.styler.previewsAllowed)
        }
        // The same lines, pasted.
        try rewritten("---\ntitle: Tides\n\n" + words, as: "---\ntitle: Harbour\n\n" + words) { session, storage in
            XCTAssertTrue(session.styler.previewsAllowed)
            session.textView?.insertText("private: true\n---\n", replacementRange: NSRange(location: ("---\ntitle: Harbour\n" as NSString).length, length: 0))
            XCTAssertFalse(session.styler.previewsAllowed, storage.string.prefix(60).description)
        }
    }

    /// One line in the middle of a long diagram, far down the note: its card
    /// draws the new one.
    func testACardWithANewLineInItsMiddleDrawsIt() throws {
        let words = String(repeating: "The tide turns.\n\n", count: 600)
        func diagram(_ line: String) -> String { "```mermaid\nflowchart LR\n  A --> B\n  B --> C\n  \(line)\n  D --> E\n  E --> F\n```\n" }
        try rewritten(words + diagram("C --> D"), as: words + diagram("C --> Harbour")) { _, storage in
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let at = (storage.string as NSString).range(of: "```mermaid").location
            let card = try XCTUnwrap(storage.attribute(.macEmbed, at: at, effectiveRange: nil) as? MacEmbedBlock)
            XCTAssertTrue(card.body.contains("C --> Harbour"), card.body)
        }
    }

    private func page(_ text: String) throws -> (session: EditorSession, view: MacNoteTextView, file: URL, editors: NoteEditors) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-elsewhere-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let vault = Vault(root: root), file = vault.url(for: "Note.md")
        try text.write(to: file, atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault), editors = NoteEditors([session])
        return (session, editors.views[0], file, editors)
    }

    /// Words selected stay selected, the note written over them and under them.
    func testSelectedWordsStaySelected() throws {
        let (session, view, file, editors) = try page("One\n\nTwo tides turn\n\nThree\n")
        defer { editors.close() }
        view.setSelectedRange((view.string as NSString).range(of: "tides turn"))
        try "a: 1\n\nOne\n\nTwo tides turn\n\nThree\nFour\n".write(to: file, atomically: true, encoding: .utf8)
        session.checkDisk()
        XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), "tides turn")
    }

    /// A word still being composed is not saved, and nothing moves under it:
    /// what another writer wrote meanwhile comes in once it is a word.
    func testAWordBeingComposedIsLeftAlone() throws {
        let wait = { (seconds: TimeInterval) in RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        let (session, view, file, editors) = try page("One\n\nTwo \n\nThree\n")
        defer { editors.close() }
        wait(0.2)
        view.setSelectedRange(NSRange(location: 9, length: 0))
        view.setMarkedText("\u{304B}", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.hasMarkedText())
        wait(0.8)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "One\n\nTwo \n\nThree\n", "half a word is not saved")
        try "Zero\n\nOne\n\nTwo \n\nThree\n".write(to: file, atomically: true, encoding: .utf8)
        session.checkDisk()
        wait(0.6)
        XCTAssertTrue(view.hasMarkedText(), "still being composed")
        XCTAssertEqual(view.string, "One\n\nTwo \u{304B}\n\nThree\n")
        view.insertText("\u{84B2}", replacementRange: view.markedRange())
        XCTAssertFalse(view.hasMarkedText())
        wait(1)
        EditorSession.saves.sync {}
        wait(0.3)
        let both = "Zero\n\nOne\n\nTwo \u{84B2}\n\nThree\n"
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), both)
        XCTAssertEqual(view.string, both)
    }

    /// A block of another note lands between blocks, never inside one, and stands apart.
    func testABlockOfAnotherNoteLandsBetweenBlocks() throws {
        let text = "# Tides\n\nFirst\n\n```\nlet a = 1\nlet b = 2\nlet c = 3\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n\nSecond\n"
        let (session, view, _, editors) = try page(text)
        defer { editors.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        view.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange); $0.textViewportLayoutController.layoutViewport() }
        let ns = view.string as NSString
        let code = session.styler.fences[0], table = NSUnionRange(ns.range(of: "| a | b |\n"), ns.range(of: "| 3 | 4 |\n"))
        for (words, block) in [("let a", code), ("let b", code), ("let c", code), ("| 1 | 2 |", table), ("| 3 | 4 |", table)] {
            let row = try XCTUnwrap(view.firstRectForLine(ns.lineRange(for: ns.range(of: words))))
            let place = try XCTUnwrap(session.dropLocation(for: NSPoint(x: row.midX, y: row.midY)), words)
            XCTAssertTrue(place == block.location || place == NSMaxRange(block), "\(words): \(place), not in \(block)")
        }
        let title = try XCTUnwrap(view.firstRectForLine(ns.lineRange(for: NSRange(location: 0, length: 0))))
        XCTAssertNil(session.dropLocation(for: NSPoint(x: title.midX, y: title.minY + 1)), "over the title")
        XCTAssertTrue(session.setDown("Moved\n", at: ns.range(of: "Second").location))
        XCTAssertTrue(view.string.hasSuffix("| 3 | 4 |\n\nMoved\n\nSecond\n"), view.string)
        view.undoManager?.undo()
        XCTAssertEqual(view.string, text, "one step of Undo")
    }

    func testAnItemOfAnotherNoteCountsInItsNewList() throws {
        let (session, view, _, editors) = try page("1. One\n2. Two\n3. Three\n")
        defer { editors.close() }
        XCTAssertTrue(session.setDown("1. Moved\n", at: 7))
        XCTAssertEqual(view.string, "1. One\n2. Moved\n3. Two\n4. Three\n")
        editors.close()
        // On top of a list, from the number it starts with.
        let (other, page, _, more) = try page("5. One\n6. Two\n")
        defer { more.close() }
        XCTAssertTrue(other.setDown("1. Moved\n", at: 0))
        XCTAssertEqual(page.string, "5. Moved\n6. One\n7. Two\n")
    }
}
