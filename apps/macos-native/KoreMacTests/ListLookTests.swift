import AppKit
import XCTest
@testable import Kore_Native

/// Lists on the Mac's page. The iPhone checks the same table on its own.
@MainActor
final class ListLookTests: XCTestCase {
    private var root: URL!
    private var editors: NoteEditors?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-list-look-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        editors?.close()
        try? FileManager.default.removeItem(at: root)
    }

    func testEveryLineStartsUnderWhatHoldsIt() throws {
        for note in ListLook.notes {
            let view = try open(ListLook.text(note))
            try look(view).check(note, in: view.string as NSString)
        }
    }

    /// In an open page or item, the lines start from its own edge.
    func testAnOpenItemStartsAtThePagesEdge() throws {
        let view = try open("- Trip\n  - Bags\n    1. Shoes\n\n       Two pairs\n- Next")
        let text = view.string as NSString
        view.session?.zoom(into: try XCTUnwrap(BlockZoomPath.zoomRange(in: text, at: text.range(of: "- Bags").location)))
        view.layoutColumn()
        let look = look(view)
        XCTAssertEqual(try look.letter(text.range(of: "1. Shoes").location), 0, accuracy: 1, "its first list is at the edge")
        XCTAssertEqual(try look.letter(text.range(of: "Shoes").location), look.step, accuracy: 1)
        XCTAssertEqual(try look.letter(text.range(of: "Two pairs").location), look.step, accuracy: 1)
    }

    /// The words of a list go right together when its numbers get longer, with
    /// what they hold, and back.
    func testATenthNumberMovesTheWholeList() throws {
        let view = try open((1...9).map { "\($0). item" }.joined(separator: "\n") + "\n   - held\nend")
        let look = look(view), text = view.string as NSString, words = 3, dot = text.range(of: "   - held")
        XCTAssertEqual(try look.letter(words), look.step, accuracy: 1)
        view.setSelectedRange(NSRange(location: text.range(of: "end").location, length: 0))
        for letter in ["1", "0", ".", " "] { view.insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        let wide = try look.letter(words)
        XCTAssertGreaterThan(wide, look.step + 1, "the first item's words make room for the tenth's")
        XCTAssertEqual(try look.letter((view.string as NSString).range(of: "end").location), wide, accuracy: 1, "one place for all of them")
        XCTAssertEqual(try XCTUnwrap(look.mark(dot)), wide + 3, accuracy: 0.5, "what an item holds is still under its words")
        for _ in 0..<4 { view.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        XCTAssertEqual(try look.letter(words), look.step, accuracy: 1, "and back")
    }

    /// The spaces that only nest a line are no place for the caret.
    func testTheCaretSkipsTheSpacesThatNestALine() throws {
        let view = try open("- a\n\n  held\n- b"), held = (view.string as NSString).range(of: "held").location
        view.setSelectedRange(NSRange(location: held, length: 0))
        view.doCommand(by: #selector(NSResponder.moveLeft(_:)))
        XCTAssertEqual(view.selectedRange().location, 3, "Left from the first letter goes to the end of the item's words, over the room between")
        view.doCommand(by: #selector(NSResponder.moveRight(_:)))
        XCTAssertEqual(view.selectedRange().location, held, "and Right comes back to it")
    }

    private func open(_ text: String) throws -> MacNoteTextView {
        editors?.close()
        let vault = Vault(root: root), path = "Made up \(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let opened = NoteEditors([EditorSession(path: path, vault: vault)]), view = opened.views[0]
        editors = opened
        XCTAssertTrue(try XCTUnwrap(view.window).makeFirstResponder(view))
        view.layoutColumn()
        return view
    }

    private func look(_ view: MacNoteTextView) -> ListLook {
        let padding = view.textContainer?.lineFragmentPadding ?? 0
        return ListLook(step: view.styler?.listStep ?? 0, codeInset: MacBlock.padding) { at in
            try XCTUnwrap(view.glyphRect(for: NSRange(location: at, length: 1))).minX - view.textContainerOrigin.x - padding
        } mark: { line in
            guard let layout = view.textLayoutManager, let start = layout.location(layout.documentRange.location, offsetBy: line.location) else { return nil }
            layout.ensureLayout(for: NSTextRange(location: start))
            guard let fragment = layout.textLayoutFragment(for: start) as? MacMarkerFragment, let frame = fragment.markerFrame else { return nil }
            return fragment.layoutFragmentFrame.minX + frame.minX - padding
        }
    }
}
