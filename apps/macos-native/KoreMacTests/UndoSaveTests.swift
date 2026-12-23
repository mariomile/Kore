import AppKit
import XCTest
@testable import Kore_Native

/// What ⌘Z and ⇧⌘Z leave on disk.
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

    /// A save's delay, the save, and its answer.
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.6)) }
}

/// Notes open side by side in one window, as splits are: they share its undo.
@MainActor
final class NoteEditors {
    let views: [MacNoteTextView]
    private let sessions: [EditorSession]
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled], backing: .buffered, defer: true)

    init(_ sessions: [EditorSession]) {
        self.sessions = sessions
        views = sessions.map { _ in MacNoteTextView(usingTextLayoutManager: true) }
        window.isReleasedWhenClosed = false
        for (index, (session, view)) in zip(sessions, views).enumerated() {
            view.frame = NSRect(x: index * 400, y: 0, width: 400, height: 400)
            view.allowsUndo = true
            view.delegate = session
            session.textView = view
            view.textLayoutManager?.delegate = session.layout
            session.layout.host = view
            view.textStorage?.delegate = session.styler
            window.contentView?.addSubview(view)
            session.load()
        }
    }

    func close() {
        sessions.forEach { $0.stopWatching() }
        window.close()
    }
}
