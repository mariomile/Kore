import UIKit
import XCTest
@testable import Kore_Native

/// Lists on the iPhone's page. The Mac checks the same table on its own.
@MainActor
final class ListLookTests: XCTestCase {
    private var harness: EditorHarness!

    override func setUp() async throws { harness = EditorHarness("") }
    /// XCTest keeps every test until the last one: an editor left in it goes
    /// on answering for the note, and took the line a later test asked for.
    override func tearDown() async throws {
        harness.tearDown()
        harness = nil
    }

    func testEveryLineStartsUnderWhatHoldsIt() throws {
        for note in ListLook.notes {
            try harness.open(ListLook.text(note))
            try look.check(note, in: harness.text as NSString)
        }
    }

    /// The words of a list go right together when its numbers get longer, with
    /// what they hold, and back.
    func testATenthNumberMovesTheWholeList() throws {
        try harness.open((1...9).map { "\($0). item" }.joined(separator: "\n") + "\n   - held\nend")
        let text = harness.text as NSString, words = 3, dot = text.range(of: "   - held")
        XCTAssertEqual(try look.letter(words), look.step, accuracy: 1)
        harness.caret(text.range(of: "end").location)
        harness.type("10. ")
        let wide = try look.letter(words)
        XCTAssertGreaterThan(wide, look.step + 1, "the first item's words make room for the tenth's")
        XCTAssertEqual(try look.letter((harness.text as NSString).range(of: "end").location), wide, accuracy: 1, "one place for all of them")
        XCTAssertEqual(try XCTUnwrap(look.mark(dot)), wide + 3, accuracy: 0.5, "what an item holds is still under its words")
        for _ in 0..<4 { harness.backspace() }
        XCTAssertEqual(try look.letter(words), look.step, accuracy: 1, "and back")
    }

    /// The spaces that only nest a line are no place for the caret.
    func testTheCaretSkipsTheSpacesThatNestALine() throws {
        try harness.open("- a\n\n  held\n- b")
        let held = (harness.text as NSString).range(of: "held").location
        harness.caret(held - 1)
        XCTAssertEqual(harness.view.selectedRange.location, held, "put in the spaces, it goes to the words")
        harness.left()
        XCTAssertEqual(harness.view.selectedRange.location, 4, "Left from the first letter goes to the line above")
    }

    /// Above a note's first line are its properties: Left from its words
    /// stays there. It went up, was sent down, and so on until the app closed.
    func testLeftFromTheFirstLineStaysUnderTheProperties() throws {
        for lead in [" ", "\t"] {
            try harness.open("---\ntags: [a]\n---\n\(lead)1. one\n")
            let words = (harness.text as NSString).range(of: "1. one").location
            harness.caret(words)
            harness.left()
            XCTAssertEqual(harness.view.selectedRange, NSRange(location: words, length: 0), "\(lead.debugDescription) before the number")
        }
    }

    private var look: ListLook {
        let view = harness.view, edge = view.textContainerInset.left + view.textContainer.lineFragmentPadding
        return ListLook(step: 26, codeInset: 0) { at in
            let start = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: at))
            let letter = try XCTUnwrap(view.position(from: start, offset: 1).flatMap { view.textRange(from: start, to: $0) })
            return view.firstRect(for: letter).minX - edge
        } mark: { line in
            guard let layout = view.textLayoutManager, let start = layout.location(layout.documentRange.location, offsetBy: line.location) else { return nil }
            layout.ensureLayout(for: NSTextRange(location: start))
            guard let fragment = layout.textLayoutFragment(for: start) as? MarkerFragment, let frame = fragment.markerFrame else { return nil }
            return fragment.layoutFragmentFrame.minX + frame.minX - view.textContainer.lineFragmentPadding
        }
    }
}
