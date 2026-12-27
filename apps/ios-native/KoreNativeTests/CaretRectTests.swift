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

    /// UIKit places the caret again while the keyboard comes up, or once it is
    /// up: at the note's end, or at another word near the finger. On a slow
    /// device that comes seconds after the tap: the tapped place holds until
    /// the person does something.
    func testTheTappedCaretHoldsHoweverSlowTheKeyboard() throws {
        let (h, tap) = try tappedNote()
        defer { h.tearDown() }
        for offset in [8, h.view.textStorage.length] {
            place(offset, in: h.view)
            XCTAssertEqual(h.view.selectedRange, NSRange(location: 2, length: 0), "CAR-31: the caret stays where it was tapped, not at \(offset)")
        }
        NotificationCenter.default.post(name: UIResponder.keyboardDidShowNotification, object: nil)
        // No turn of the run loop: the device is busy.
        Thread.sleep(forTimeInterval: 0.5)
        place(h.view.textStorage.length, in: h.view)
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 2, length: 0), "CAR-31: nor after the keyboard is up")
        // A new touch is the user's: it counts at once.
        _ = h.view.hitTest(tap, with: TouchEvent())
        place(h.view.textStorage.length, in: h.view)
        XCTAssertEqual(h.view.selectedRange.location, h.view.textStorage.length, "CAR-31: the next touch moves it")
    }

    /// A finger at the very start of a title, whose `# ` is out of sight, put
    /// the caret before it: the next letter made the title plain text.
    func testATapAtTheStartOfALineLandsAtItsWords() throws {
        for (line, words) in [("# Gaps", 2), ("### Gaps", 4), ("> Gaps", 2), ("- Gaps", 2), ("Gaps", 0)] {
            for focused in [false, true] {
                let h = EditorHarness(line + "\n\nLast line.|")
                defer { h.tearDown() }
                let view = h.view, name = "CAR-34: \(line), \(focused ? "writing" : "reading")"
                if !focused {
                    _ = view.resignFirstResponder()
                    EditorHarness.spin(0.1)
                }
                let start = view.caretRect(for: view.beginningOfDocument)
                _ = view.hitTest(CGPoint(x: 5, y: start.midY), with: TouchEvent())
                if focused { place(0, in: view) } else { _ = view.becomeFirstResponder() }
                XCTAssertEqual(view.selectedRange, NSRange(location: words, length: 0), name)
                view.insertText("x")
                XCTAssertTrue(h.text.hasPrefix(line.replacingOccurrences(of: "Gaps", with: "xGaps") + "\n"), "\(name): \(h.text.debugDescription)")
            }
        }
    }

    /// The caret's own line shows its `# `, and the caret can go before it.
    func testATapBeforeAMarkerInSightStaysThere() throws {
        let h = EditorHarness("# Ga|ps\n\nLast line.")
        defer { h.tearDown() }
        let start = h.view.caretRect(for: h.view.beginningOfDocument)
        _ = h.view.hitTest(CGPoint(x: 5, y: start.midY), with: TouchEvent())
        place(0, in: h.view)
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 0, length: 0), "CAR-34: before the `#` in sight")
    }

    /// The keyboard moves the caret itself with its trackpad and after what it writes.
    func testTheKeyboardMovesTheTappedCaret() throws {
        let acts: [(String, (NoteTextView) -> Void)] = [
            ("the trackpad", { $0.beginFloatingCursor(at: .zero); $0.endFloatingCursor() }),
            ("a letter", { $0.insertText("x") }),
            ("a deleted letter", { $0.insertText("x"); $0.deleteBackward() }),
        ]
        for (name, act) in acts {
            let (h, _) = try tappedNote()
            defer { h.tearDown() }
            act(h.view)
            place(8, in: h.view)
            XCTAssertEqual(h.view.selectedRange, NSRange(location: 8, length: 0), "CAR-31: \(name) ends the hold")
        }
    }

    /// A note opened for editing by a tap after its first word, at 2, and where the tap was.
    private func tappedNote() throws -> (EditorHarness, CGPoint) {
        let h = EditorHarness("- Guarda questa riga\n\nLast line.\n|")
        let view = h.view
        _ = view.resignFirstResponder()
        EditorHarness.spin(0.1)
        let word = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: 2))
        let caret = view.caretRect(for: word), tap = CGPoint(x: caret.maxX + 3, y: caret.midY)
        _ = view.hitTest(tap, with: TouchEvent())
        _ = view.becomeFirstResponder()
        XCTAssertEqual(view.selectedRange, NSRange(location: 2, length: 0), "CAR-31: the tap puts the caret at the words, past the hidden marker")
        return (h, tap)
    }

    /// The caret put at `offset` as UIKit puts it.
    private func place(_ offset: Int, in view: NoteTextView) {
        guard let position = view.position(from: view.beginningOfDocument, offset: offset) else { return XCTFail("CAR-31: no place \(offset)") }
        view.selectedTextRange = view.textRange(from: position, to: position)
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
