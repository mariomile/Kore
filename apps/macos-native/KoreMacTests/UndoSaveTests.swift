import AppKit
import XCTest
@testable import Kore_Native

/// What typing, ⌘Z and ⇧⌘Z leave on disk.
@MainActor
final class UndoSaveTests: XCTestCase {
    /// AppKit says nothing of an undo: the note is saved all the same, with no
    /// key after it.
    func testUndoAndRedoReachTheFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("undo-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "One\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session]), view = editors.views[0]
        settle()

        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText(" more", replacementRange: view.selectedRange())
        settle()
        XCTAssertEqual(try vault.read("Note.md"), "One more\n")
        view.undoManager?.undo()
        settle()
        XCTAssertEqual(view.string, "One\n")
        XCTAssertEqual(try vault.read("Note.md"), "One\n", "the undo is saved")
        view.undoManager?.redo()
        settle()
        XCTAssertEqual(try vault.read("Note.md"), "One more\n", "and so is the redo")
        editors.close()
    }

    /// Keys that never pause are on disk too, two seconds after the first.
    func testTypingWithoutAPauseIsSavedMeanwhile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("typing-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "One\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let editors = NoteEditors([EditorSession(path: "Note.md", vault: vault)]), view = editors.views[0]
        settle()
        view.setSelectedRange(NSRange(location: 3, length: 0))
        for _ in 0..<30 {
            view.insertText("a", replacementRange: view.selectedRange())
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(try vault.read("Note.md").hasPrefix("Oneaaaaa"), "saved between the keys")
        settle()
        XCTAssertEqual(try vault.read("Note.md"), view.string, "and whole once they stop")
        editors.close()
    }

    /// An agent writes above the caret as a word is typed: the next letters
    /// go on with that word.
    func testTypingGoesOnInItsWordWhenAnotherWriterAddsALineAbove() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("merge-caret-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = vault.url(for: "Note.md")
        try "One\n\nTwo\n".write(to: file, atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session]), view = editors.views[0]
        settle()

        // With the keys, as when someone types: without them AppKit ends the
        // edit at once, and the note is saved before the other writer comes.
        editors.window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 8, length: 0))
        view.insertText(" mo", replacementRange: view.selectedRange())
        try "New \u{1F600}\n\nOne\n\nTwo\n".write(to: file, atomically: true, encoding: .utf8)
        settle()
        XCTAssertEqual(view.string, "New \u{1F600}\n\nOne\n\nTwo mo\n", "both landed")
        view.insertText("re", replacementRange: view.selectedRange())
        settle()
        XCTAssertEqual(try vault.read("Note.md"), "New \u{1F600}\n\nOne\n\nTwo more\n", "merged as it was saved")

        try "Also\n\nNew \u{1F600}\n\nOne\n\nTwo more\n".write(to: file, atomically: true, encoding: .utf8)
        session.checkDisk()
        view.insertText("!", replacementRange: view.selectedRange())
        XCTAssertEqual(view.string, "Also\n\nNew \u{1F600}\n\nOne\n\nTwo more!\n", "read again with nothing typed")
        editors.close()
    }

    /// An agent writes the instant the note's own save is on disk, before the
    /// page has heard that its save landed: the page still shows its line.
    func testAWriteRightAfterASaveShows() throws {
        try writeRightAfterASave { _ in } after: { $0.checkDisk() }
    }

    /// The same, heard of while the page is still waiting for its save.
    func testAWriteHeardOfWhileASaveIsUnderWayShows() throws {
        try writeRightAfterASave { $0.checkDisk() } after: { _ in }
    }

    /// Whether or not the page showed that write, typing on loses neither
    /// side: on the line above it, or in a new line right there.
    func testTypingAfterAWriteThatFollowedASaveKeepsBoth() throws {
        for (typed, kept) in [(" words", "One more words\n\nTheirs\n"), ("\nMine", "One more\nMine\n\nTheirs\n")] {
            try withAWriteRightAfterASave { vault, session, view in
                settle()
                session.checkDisk()
                view.setSelectedRange(NSRange(location: 8, length: 0))
                view.insertText(typed, replacementRange: view.selectedRange())
                settle()
                XCTAssertEqual(try vault.read("Note.md"), kept)
                XCTAssertEqual(view.string, kept)
            }
        }
    }

    private func writeRightAfterASave(meanwhile: (EditorSession) -> Void, after: (EditorSession) -> Void) throws {
        try withAWriteRightAfterASave { _, session, view in
            meanwhile(session)
            settle()
            after(session)
            XCTAssertEqual(view.string, "One more\n\nTheirs\n")
        }
    }

    /// A note whose save is on disk, with another app's lines written after
    /// it, before the page has heard of its save.
    private func withAWriteRightAfterASave(_ body: (Vault, EditorSession, NSTextView) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("write-after-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = vault.url(for: "Note.md")
        try "One\n".write(to: file, atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session]), view = editors.views[0]
        settle()

        editors.window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.insertText(" more", replacementRange: view.selectedRange())
        session.flush()
        // The save is on disk; its answer waits for this turn to end.
        EditorSession.saves.sync {}
        XCTAssertEqual(try vault.read("Note.md"), "One more\n")
        XCTAssertEqual(session.saving, 1, "the page has not heard yet")
        try "One more\n\nTheirs\n".write(to: file, atomically: true, encoding: .utf8)
        try body(vault, session, view)
        editors.close()
    }

    /// A save's delay, the save, and its answer.
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.6)) }
}

/// Notes open side by side in one window, as splits are.
@MainActor
final class NoteEditors {
    let views: [MacNoteTextView]
    private let sessions: [EditorSession]
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled], backing: .buffered, defer: true)

    init(_ sessions: [EditorSession]) {
        self.sessions = sessions
        views = sessions.map { _ in MacNoteTextView(usingTextLayoutManager: true) }
        window.isReleasedWhenClosed = false
        for (index, (session, view)) in zip(sessions, views).enumerated() {
            view.frame = NSRect(x: index * 400, y: 0, width: 400, height: 400)
            view.allowsUndo = true
            view.delegate = session
            session.textView = view
            session.slash.textView = view
            session.takeFolds(from: view)
            view.textLayoutManager?.delegate = session.layout
            session.layout.host = view
            view.textStorage?.delegate = session.styler
            // Tables and pictures are measured for the page's own width.
            view.onColumnWidth = { [weak session, weak view] width in
                guard let session, let storage = view?.textStorage else { return }
                session.styler.setColumnWidth(width, in: storage)
            }
            window.contentView?.addSubview(view)
            session.load()
        }
    }

    /// Once closed, no write of theirs lands on the file any more: without the
    /// keys AppKit ends each edit at once, and every end is a save.
    func close() {
        sessions.forEach { $0.stopWatching() }
        window.close()
        EditorSession.saves.sync {}
    }
}
