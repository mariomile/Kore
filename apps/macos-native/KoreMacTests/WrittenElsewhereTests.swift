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
}
