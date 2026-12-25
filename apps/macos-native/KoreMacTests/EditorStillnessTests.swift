import AppKit
import XCTest
@testable import Kore_Native

/// The Mac editor under the stillness rules both apps share (`EditorStillness`).
@MainActor
final class EditorStillnessTests: XCTestCase {
    func testWritingMovesNothingElse() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stillness-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "One\n".write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let editors = NoteEditors([EditorSession(path: "Note.md", vault: vault)])
        defer { editors.close() }
        // Without the keyboard the styler knows no caret, and the caret's own line would fold.
        let view = editors.views[0]
        XCTAssertTrue(try XCTUnwrap(view.window).makeFirstResponder(view))
        try EditorStillness.check(MacStillEditor(view: view))
    }
}

@MainActor
private struct MacStillEditor: StillEditor {
    let view: MacNoteTextView

    var text: String { view.string }

    func open(_ text: String) throws {
        let storage = try XCTUnwrap(view.textStorage)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        settle()
    }

    /// The page takes the room over its first line a turn after the line is laid
    /// out: it is there before the first letter, as for a person. Only here, so
    /// that a letter which changes the room still shows.
    func caret(_ at: Int) {
        view.setSelectedRange(NSRange(location: at, length: 0))
        settle()
        view.layoutColumn()
        settle()
    }
    func letter() { view.insertText("x", replacementRange: view.selectedRange()); settle() }
    /// As the keyboard sends it: the editor asks its rules only for a key.
    func backspace() { view.doCommand(by: #selector(NSResponder.deleteBackward(_:))); settle() }

    func page() throws -> EditorStillness.Page {
        let text = view.string as NSString
        let layout = try XCTUnwrap(view.textLayoutManager), content = try XCTUnwrap(layout.textContentManager)
        layout.ensureLayout(for: layout.documentRange)
        let own = text.lineRange(for: view.selectedRange()).location
        var lines: [(start: Int, text: String, top: CGFloat)] = []
        var start = 0
        while start < text.length {
            let line = text.lineRange(for: NSRange(location: start, length: 0))
            defer { start = NSMaxRange(line) }
            guard line.location != own, !BlockGaps.isBlank(text, line),
                  let begin = content.location(content.documentRange.location, offsetBy: line.location),
                  let fragment = layout.textLayoutFragment(for: begin) else { continue }
            let first = fragment.textLineFragments.first?.typographicBounds.minY ?? 0
            lines.append((line.location, text.substring(with: line).trimmingCharacters(in: .newlines), fragment.layoutFragmentFrame.minY + first))
        }
        // Where the app draws it: TextKit misplaces a note's empty last line.
        return EditorStillness.Page(lines: lines, caret: caretBar())
    }

    /// AppKit takes its bar away and puts it back around a key, now and then a
    /// turn late: wait for it to be there, never for where it is.
    private func caretBar() -> CGFloat? {
        for _ in 0..<50 {
            if let bar = view.caretRect() { return bar.midY }
            settle()
        }
        return nil
    }

    /// One turn of the run loop: the styling a caret move or a key left for later.
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
}
