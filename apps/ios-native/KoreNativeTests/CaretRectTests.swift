import XCTest
@testable import Kore_Native

/// The caret is as tall as the text it stands in, wherever it lands: on a
/// line that is only Markdown syntax, after a hidden marker, on the empty
/// last line. Found by EditorFuzzTests (0.01 pt carets).
@MainActor
final class CaretRectTests: XCTestCase {
    private func assertFullCaret(_ marked: String, id: String, file: StaticString = #filePath, line: UInt = #line) {
        let h = EditorHarness(marked)
        let body = Tokens.prose(Tokens.bodySize).lineHeight
        let rect = h.caretRect
        XCTAssertGreaterThanOrEqual(rect.height, body * 0.9, "\(id): \(marked.debugDescription) caret \(rect)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(rect.minX, h.view.textContainerInset.left - 1, "\(id): \(marked.debugDescription) caret \(rect)", file: file, line: line)
        h.tearDown()
    }

    /// At the start of a line's words the caret stands just before the first
    /// letter, never on it: TextKit put it halfway through the collapsed
    /// marker's negative kern, over the letter (Mario, 2026-12-17, a bullet).
    func testTheCaretNeverCutsTheFirstLetter() {
        for (id, marked) in [("CAR-30a", "|czqrdg"), ("CAR-30b", "- |czqrdg"), ("CAR-30c", "- [ ] |czqrdg"), ("CAR-30d", "1. |czqrdg"),
                             ("CAR-30e", "> |czqrdg"), ("CAR-30f", "## |czqrdg"), ("CAR-30g", "a\n\t- |czqrdg")] {
            let h = EditorHarness(marked)
            let view = h.view
            let caret = h.caretRect
            let at = view.selectedRange.location
            guard let before = view.position(from: view.beginningOfDocument, offset: at),
                  let after = view.position(from: before, offset: 1), let range = view.textRange(from: before, to: after) else { XCTFail(id); continue }
            // Where the letter is drawn: its end less its width. UIKit's own
            // start edge for it is wrong in the same way as the caret.
            let letter = view.textStorage.attributedSubstring(from: NSRange(location: at, length: 1))
            let start = view.firstRect(for: range).maxX - letter.size().width
            XCTAssertEqual(caret.midX, start, accuracy: 0.7, "\(id): \(marked.debugDescription) caret \(caret), the letter starts at \(start)")
            h.tearDown()
        }
    }

    /// After a heading's last letter the caret is the one that stands between
    /// its letters, with a line under it or none: it was the body's, low.
    func testTheCaretKeepsItsHeightAfterAHeadingsLastLetter() {
        for (id, title) in [("CAR-33a", "# Gaps"), ("CAR-33b", "## Gaps"), ("CAR-33c", "### Gaps")] {
            for rest in ["", "\n", "\n\nBody."] {
                let h = EditorHarness(title + "|" + rest)
                let end = h.caretRect
                h.caret(h.view.selectedRange.location - 1)
                let between = h.caretRect
                XCTAssertEqual(end.minY, between.minY, accuracy: 0.5, "\(id) \(rest.debugDescription): caret \(end), between its letters \(between)")
                XCTAssertEqual(end.height, between.height, accuracy: 0.5, "\(id) \(rest.debugDescription): caret \(end), between its letters \(between)")
                h.tearDown()
            }
        }
        assertFullCaret("### Gaps `x`|\n\nBody.", id: "CAR-33d")
        assertFullCaret("Words[^1]|\n\n[^1]: Note", id: "CAR-33e")
    }

    /// UIKit places the caret again while the keyboard comes up: at the
    /// note's end, or at another word near the finger. The first keyboard
    /// after a launch takes longer than 0.6 s: the tapped place holds until
    /// it is up.
    func testTheTappedCaretHoldsWhileTheKeyboardIsSlow() {
        let h = EditorHarness("- Guarda questa riga\n\nLast line.\n|")
        defer { h.tearDown() }
        let view = h.view
        _ = view.resignFirstResponder()
        EditorHarness.spin(0.1)
        guard let word = view.position(from: view.beginningOfDocument, offset: 2) else { return XCTFail("CAR-31") }
        let place = view.caretRect(for: word)
        _ = view.hitTest(CGPoint(x: place.maxX + 3, y: place.midY), with: TouchEvent())
        _ = view.becomeFirstResponder()
        XCTAssertEqual(view.selectedRange, NSRange(location: 2, length: 0), "CAR-31: the tap puts the caret at the words, past the hidden marker")
        // No turn of the run loop: the keyboard has not come up yet.
        Thread.sleep(forTimeInterval: 0.8)
        for offset in [8, view.textStorage.length] {
            guard let late = view.position(from: view.beginningOfDocument, offset: offset) else { return XCTFail("CAR-31") }
            view.selectedTextRange = view.textRange(from: late, to: late)
            XCTAssertEqual(view.selectedRange, NSRange(location: 2, length: 0), "CAR-31: the caret stays where it was tapped, not at \(offset)")
        }
        // A new touch is the user's: it counts at once.
        _ = view.hitTest(CGPoint(x: place.maxX + 3, y: place.midY), with: TouchEvent())
        view.selectedTextRange = view.textRange(from: view.endOfDocument, to: view.endOfDocument)
        XCTAssertEqual(view.selectedRange.location, view.textStorage.length, "CAR-31: the next touch moves it")
    }

    func testCaretOnSyntaxOnlyLines() {
        assertFullCaret("> |", id: "CAR-16a")
        assertFullCaret("|> ", id: "CAR-16b")
        assertFullCaret("### |", id: "CAR-16c")
        assertFullCaret("- [ ] |", id: "CAR-16d")
        assertFullCaret("- |", id: "CAR-16e")
        assertFullCaret("1. |", id: "CAR-16f")
        assertFullCaret("a\n> |", id: "CAR-16g")
        assertFullCaret("### \t|", id: "CAR-16h")
        assertFullCaret("**|", id: "CAR-16i")
        assertFullCaret("**pasted|- x", id: "CAR-16j")
    }

    /// After edits, the caret line keeps its syntax shown: the marker the
    /// caret stands after is never collapsed under it.
    func testCaretAfterDeletingBackToASyntaxOnlyLine() {
        let body = Tokens.prose(Tokens.bodySize).lineHeight
        for (id, start, n) in [("CAR-16k", "### #> |", 3), ("CAR-16l", "> a|", 1), ("CAR-16m", "- [ ] a|", 1), ("CAR-16n", "## x|", 1)] {
            let h = EditorHarness(start)
            h.backspace(n)
            XCTAssertGreaterThanOrEqual(h.caretRect.height, body * 0.9, "\(id): \(start.debugDescription) backspace \(n) gives \(h.marked.debugDescription), caret \(h.caretRect)")
            h.tearDown()
        }
    }

    /// A list command on the first line under the properties (fuzz seed 831512).
    func testCaretAfterAListCommandUnderTheProperties() {
        let body = Tokens.prose(Tokens.bodySize).lineHeight
        for (id, cmd) in [("CAR-16o", NoteTextView.Command.numbers), ("CAR-16p", .bullets), ("CAR-16q", .checklist)] {
            let h = EditorHarness(raw: "---\ntitle: Note\ntags:\n  - one\n---\nBody after frontmatter\n", selection: NSRange(location: 40, length: 0))
            h.caret(40)
            h.command(cmd)
            XCTAssertGreaterThanOrEqual(h.caretRect.height, body * 0.9, "\(id): gives \(h.marked.debugDescription), caret \(h.caretRect)")
            h.tearDown()
        }
        let h = EditorHarness("- [ ] |\n")
        h.command(.heading(1))
        XCTAssertGreaterThanOrEqual(h.caretRect.height, body * 0.9, "CAR-16r: gives \(h.marked.debugDescription), caret \(h.caretRect)")
        h.tearDown()
    }

    /// The caret moves onto a line next to the empty last line (fuzz seeds 1750116, 2597449, 1084920).
    func testCaretBesideTheEmptyLastLine() {
        let body = Tokens.prose(Tokens.bodySize).lineHeight
        let a = EditorHarness("- [ ] |\n")
        a.command(.heading(1))
        XCTAssertGreaterThanOrEqual(a.caretRect.height, body * 0.9, "CAR-16s: empty heading, gives \(a.marked.debugDescription)")
        a.tearDown()
        let b = EditorHarness(raw: "x", selection: NSRange(location: 1, length: 0))
        b.select(NSRange(location: 0, length: 1))
        b.type("\n")
        b.caret(0)
        XCTAssertGreaterThanOrEqual(b.caretRect.height, body * 0.9, "CAR-16t: blank first line, gives \(b.marked.debugDescription)")
        b.tearDown()
        let c = EditorHarness(raw: "- a\n  1. d", selection: NSRange(location: 10, length: 0))
        c.caret(5)
        XCTAssertEqual(c.view.selectedRange.location, 6, "CAR-16u: the caret leaves a numbered item's collapsed indent")
        XCTAssertGreaterThanOrEqual(c.caretRect.height, body * 0.9, "CAR-16u: gives \(c.marked.debugDescription)")
        c.tearDown()
    }

    /// A command that keeps the caret where it stood (fuzz seeds 5313666, 4474252, 8077397).
    func testCaretAfterACommandThatLeavesTheSelectionInPlace() {
        let body = Tokens.prose(Tokens.bodySize).lineHeight
        let a = EditorHarness("- te\n- [ ] t**b*|*e\n")
        a.command(.toggleDone)
        XCTAssertGreaterThanOrEqual(a.caretRect.height, body * 0.85, "CAR-16v: ticking keeps the caret, gives \(a.marked.debugDescription)")
        a.tearDown()
        let b = EditorHarness("1. |\n")
        b.command(.heading(2))
        XCTAssertGreaterThanOrEqual(b.caretRect.height, body * 0.85, "CAR-16w: an empty numbered item made a heading, gives \(b.marked.debugDescription)")
        b.tearDown()
        let c = EditorHarness("1. [[pas\n- |\n")
        c.command(.heading(1))
        XCTAssertGreaterThanOrEqual(c.caretRect.height, body * 0.85, "CAR-16x: gives \(c.marked.debugDescription)")
        c.tearDown()
    }
}
