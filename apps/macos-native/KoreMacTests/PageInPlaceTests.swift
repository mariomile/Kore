import AppKit
import XCTest
@testable import Kore_Native

/// The arrow after a page's title opens the page where it is: a view of the
/// note, never an edit, remembered on this Mac.
@MainActor final class PageInPlaceTests: XCTestCase {
    private static let note = "# T\n\nBefore\n\n- Trip plan ^page-tr1p01\n  - Book the flights\n  - Pack light\n\nAfter\n"
    private var root: URL!
    private var editors: NoteEditors?

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("page-in-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        FoldMemory.write([], for: "Note.md")
    }

    override func tearDownWithError() throws {
        editors?.close()
        FoldMemory.write([], for: "Note.md")
        try? FileManager.default.removeItem(at: root)
    }

    private func editor(_ note: String = note) throws -> (EditorSession, MacNoteTextView) {
        let vault = Vault(root: root)
        try note.write(to: vault.url(for: "Note.md"), atomically: true, encoding: .utf8)
        let session = EditorSession(path: "Note.md", vault: vault)
        let editors = NoteEditors([session])
        self.editors = editors
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        return (session, editors.views[0])
    }

    private func at(_ words: String, _ view: MacNoteTextView) -> Int { (view.string as NSString).range(of: words).location }

    private func isHidden(_ words: String, _ view: MacNoteTextView) -> Bool {
        (view.textStorage?.attribute(.font, at: at(words, view), effectiveRange: nil) as? NSFont).map { $0.pointSize < 1 } ?? true
    }

    func testTheArrowOpensThePageWhereItIsAndClosesIt() throws {
        let (session, view) = try editor()
        XCTAssertEqual(session.styler.pages.map(\.isOpen), [false], "a page starts closed")
        let closed = try XCTUnwrap(view.textStorage?.attribute(.macPage, at: at("- Trip", view), effectiveRange: nil) as? MacPageCard)
        view.onToggleFold?(at("- Trip", view))
        XCTAssertFalse(isHidden("Book the flights", view) || isHidden("Pack light", view))
        XCTAssertTrue(isHidden("^page-tr1p01", view), "its mark stays out of sight")
        XCTAssertNil(session.styler.zoom, "the note around it stays")
        XCTAssertFalse(isHidden("After", view))
        let open = try XCTUnwrap(view.textStorage?.attribute(.macPage, at: at("- Trip", view), effectiveRange: nil) as? MacPageCard)
        XCTAssertEqual([closed.isOpen, open.isOpen], [false, true])
        XCTAssertLessThan(open.height, closed.height, "without the first lines of what it says")
        view.onToggleFold?(at("- Trip", view))
        XCTAssertTrue(isHidden("Book the flights", view))
        XCTAssertEqual(view.string.debugDescription, Self.note.debugDescription)
        XCTAssertFalse(view.undoManager?.canUndo ?? true, "nothing to undo")
    }

    /// ⌥⌘[ from inside closes the page and leaves the caret under its card;
    /// ⌥⌘] on the card opens it.
    func testTheFoldKeysCloseAndOpenIt() throws {
        let (session, view) = try editor()
        session.fold(at: at("Trip", view), open: true)
        XCTAssertFalse(isHidden("Pack light", view))
        view.setSelectedRange(NSRange(location: at("light", view), length: 0))
        session.fold(at: view.selectedRange().location, open: false)
        XCTAssertTrue(isHidden("Pack light", view))
        XCTAssertGreaterThanOrEqual(view.selectedRange().location, at("Pack light\n", view) + "Pack light\n".utf16.count)
    }

    /// What was open is open again the next time the note is, on this Mac alone.
    func testAnOpenPageIsOpenWhenTheNoteComesBack() throws {
        let (first, view) = try editor()
        first.fold(at: at("Trip", view), open: true)
        editors?.close()
        let (again, shown) = try editor()
        XCTAssertEqual(again.styler.pages.map(\.isOpen), [true])
        XCTAssertFalse(isHidden("Book the flights", shown))
    }

    func testAnEmptyPageHasNoArrow() throws {
        let (_, view) = try editor("# T\n\n- Trip plan ^page-tr1p01\n\nAfter\n")
        let card = try XCTUnwrap(view.textStorage?.attribute(.macPage, at: at("- Trip", view), effectiveRange: nil) as? MacPageCard)
        XCTAssertNil(card.isOpen)
        XCTAssertNil(card.arrow(at: .zero))
    }

    /// Words written in it go under the page in the file; one Undo takes them back.
    func testWhatIsWrittenInAnOpenPageStaysInIt() throws {
        let (session, view) = try editor()
        session.fold(at: at("Trip", view), open: true)
        view.setSelectedRange(NSRange(location: at("Pack light", view) + "Pack light".utf16.count, length: 0))
        view.insertText(" and warm", replacementRange: view.selectedRange())
        XCTAssertEqual(view.string.debugDescription, Self.note.replacingOccurrences(of: "Pack light", with: "Pack light and warm").debugDescription)
        XCTAssertEqual(session.styler.pages.map(\.isOpen), [true])
        view.undoManager?.undo()
        XCTAssertEqual(view.string.debugDescription, Self.note.debugDescription)
        XCTAssertFalse(isHidden("Book the flights", view), "Undo leaves it open")
    }
}
