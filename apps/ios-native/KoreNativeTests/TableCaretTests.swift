import XCTest
import UIKit
@testable import Kore_Native

/// A table that is touched stays a table: its Markdown never shows, and the
/// caret, the keys and the words being composed are on the words of its cells.
@MainActor
final class TableCaretTests: XCTestCase {
    private static let sentence = "for a plain sentence that goes on for much longer than a phone is wide, so it has to wrap"
    /// Its words wrap inside their columns.
    private static let wrapped = "Over it\n\n| Tool | Use it when |\n|---|---|\n| rake | \(sentence) |\n| can | the **tomatoes** look tired |\n| hoe |  |\n\nUnder it"
    /// Every cell fits on its line.
    private static let fitting = "Over it\n\n| Tool | Bed |\n|---|---|\n| rake | **one** |\n| hoe |  |\n\nUnder it"
    private static let months = "Over it\n\n| Bed |" + (1...12).map { " month \($0) |" }.joined() + "\n|" + String(repeating: "---|", count: 13)
        + "\n| first |" + (1...12).map { " b1m\($0)x |" }.joined() + "\n\nUnder it"

    private func opened(_ text: String) -> EditorHarness {
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        addTeardownBlock { @MainActor in h.tearDown() }
        h.view.layoutIfNeeded()
        return h
    }

    private func range(_ words: String, in h: EditorHarness) -> NSRange { (h.text as NSString).range(of: words) }

    private func caret(_ h: EditorHarness, at offset: Int) -> CGRect {
        h.view.caretRect(for: h.view.position(from: h.view.beginningOfDocument, offset: offset)!)
    }

    private func frames(_ words: String, in h: EditorHarness) -> [CGRect] {
        let range = range(words, in: h)
        guard let start = h.view.position(from: h.view.beginningOfDocument, offset: range.location), let end = h.view.position(from: start, offset: range.length),
              let span = h.view.textRange(from: start, to: end) else { return [] }
        return h.view.selectionRects(for: span).map(\.rect).filter { $0.width > 1 && $0.height > 1 }
    }

    private func press(_ key: UIKeyboardHIDUsage, in h: EditorHarness) {
        let isForward = key == .keyboardRightArrow, at = h.view.selectedRange.location
        h.view.arrow = Arrow(PressedKey(key), from: h.view.selectedRange)
        // UIKit moves by what is written, whether it shows or not.
        let place = h.view.position(from: h.view.beginningOfDocument, offset: min(max(0, at + (isForward ? 1 : -1)), h.view.textStorage.length))!
        h.view.selectedTextRange = h.view.textRange(from: place, to: place)
        h.coordinator.textViewDidChangeSelection(h.view)
    }

    /// Every pipe and mark of the table.
    private func shownSyntax(in h: EditorHarness) -> [String] {
        let text = h.text as NSString, table = NSUnionRange(text.range(of: "| "), text.range(of: "|", options: .backwards))
        return (table.location..<NSMaxRange(table)).compactMap { place in
            let letter = text.substring(with: NSRange(location: place, length: 1))
            guard "|*-".contains(letter), (h.view.textStorage.attribute(.font, at: place, effectiveRange: nil) as? UIFont)?.pointSize ?? 99 > 1 else { return nil }
            return "\(letter) at \(place)"
        }
    }

    func testATouchedTableShowsNoMarkdownAndNothingMoves() throws {
        for table in [Self.wrapped, Self.fitting, Self.months] {
            let h = opened(table), cells = ["Over it", "hoe", "first", "rake", "b1m1x"].filter { table.contains($0) }
            let before = cells.map { frames($0, in: h).first }, foot = try XCTUnwrap(frames("Under it", in: h).first)
            for words in cells.dropFirst() + (table == Self.months ? [] : ["Tool"]) {
                h.caret(range(words, in: h).location + 1)
                XCTAssertEqual(shownSyntax(in: h), [], words)
                XCTAssertEqual(cells.map { frames($0, in: h).first }, before, "\(words): the words stay where they are")
                XCTAssertEqual(try XCTUnwrap(frames("Under it", in: h).first), foot, "\(words): and what is under the table")
            }
        }
    }

    func testTheCaretStandsAtTheLettersOfItsCell() throws {
        for table in [Self.wrapped, Self.fitting] {
            let h = opened(table)
            for words in ["rake", "hoe", "Tool"] {
                let own = range(words, in: h), frame = try XCTUnwrap(frames(words, in: h).first)
                h.caret(own.location)
                let start = caret(h, at: own.location), end = caret(h, at: NSMaxRange(own))
                XCTAssertEqual(start.minX, frame.minX, accuracy: 1, words)
                XCTAssertEqual(end.minX, frame.maxX, accuracy: 1, words)
                XCTAssertTrue(start.minY >= frame.minY - 1 && start.maxY <= frame.maxY + 1, "\(words): \(start) in \(frame)")
                XCTAssertGreaterThan(start.height, 15, words)
            }
            // An empty cell has it at the start of its column.
            let empty = range("| hoe |  |", in: h).location + 8, over = try XCTUnwrap(frames(table == Self.wrapped ? "the" : "one", in: h).first)
            h.caret(empty)
            XCTAssertEqual(caret(h, at: empty).minX, over.minX, accuracy: 1.5)
            XCTAssertGreaterThan(caret(h, at: empty).height, 15)
        }
    }

    func testTheCaretGoesDownAWrappedCellLineByLine() throws {
        let h = opened(Self.wrapped), own = range(Self.sentence, in: h), lines = frames(Self.sentence, in: h)
        XCTAssertGreaterThan(lines.count, 2)
        h.caret(own.location + 3)
        for line in lines.dropFirst() {
            h.coordinator.goToRow(isDown: true, in: h.view)
            let caret = caret(h, at: h.view.selectedRange.location)
            XCTAssertTrue(line.minY - 1 <= caret.midY && caret.midY <= line.maxY + 1, "\(caret) is not on \(line)")
        }
        h.coordinator.goToRow(isDown: true, in: h.view)
        XCTAssertTrue(NSLocationInRange(h.view.selectedRange.location, range("the **tomatoes** look tired", in: h)), "then the row under it, same column")
        h.coordinator.goToRow(isDown: false, in: h.view)
        let back = caret(h, at: h.view.selectedRange.location)
        XCTAssertTrue(lines[lines.count - 1].minY - 1 <= back.midY, "and up to the last of its lines")
    }

    func testLeftAndRightGoFromCellToCell() {
        for table in [Self.wrapped, Self.fitting] {
            let h = opened(table), rake = range("rake", in: h), hoe = range("| hoe |  |", in: h)
            h.caret(NSMaxRange(rake))
            press(.keyboardRightArrow, in: h)
            XCTAssertEqual(h.view.selectedRange.location, table == Self.wrapped ? range(Self.sentence, in: h).location : range("**one**", in: h).location)
            press(.keyboardLeftArrow, in: h)
            XCTAssertEqual(h.view.selectedRange.location, NSMaxRange(rake))
            h.caret(hoe.location + 5)
            press(.keyboardRightArrow, in: h)
            XCTAssertEqual(h.view.selectedRange.location, hoe.location + 8, "an empty cell is a stop")
            press(.keyboardRightArrow, in: h)
            XCTAssertEqual(h.view.selectedRange.location, range("Under it", in: h).location, "past the last cell, under the table")
            press(.keyboardLeftArrow, in: h)
            XCTAssertEqual(h.view.selectedRange.location, hoe.location + 8, "and back")
        }
    }

    /// One press, one letter: the marks around it are out of sight.
    func testAnArrowPassesTheMarksInACell() {
        let h = opened(Self.wrapped), bold = range("**tomatoes**", in: h)
        h.caret(bold.location)
        press(.keyboardRightArrow, in: h)
        XCTAssertEqual(h.view.selectedRange.location, bold.location + 3)
        h.caret(NSMaxRange(bold))
        press(.keyboardLeftArrow, in: h)
        XCTAssertEqual(h.view.selectedRange.location, NSMaxRange(bold) - 3)
        press(.keyboardRightArrow, in: h)
        XCTAssertEqual(h.view.selectedRange.location, NSMaxRange(bold), "outside the marks at their end")
    }

    func testBackspaceTakesTheLetterThatShows() {
        let h = opened(Self.wrapped)
        h.caret(NSMaxRange(range("**tomatoes**", in: h)))
        h.backspace()
        XCTAssertTrue(h.text.contains("the **tomatoe** look"), h.text)
        let one = opened(Self.fitting)
        one.caret(NSMaxRange(range("**one**", in: one)))
        one.backspace(3)
        XCTAssertTrue(one.text.contains("| rake |  |"), "the marks go with their last letter: \(one.text)")
        XCTAssertEqual(shownSyntax(in: one), [])
    }

    /// A date shows as one chip: a key takes all of it, whichever way it is written.
    func testADateInACellGoesWhole() {
        for date in ["2026-05-14", "[[2026-05-16]]", "@16:30"] {
            for table in ["| Tool | Bed |\n|---|---|\n| rake | dig \(date) then rest |\n\nUnder it",
                          "| Tool | Use it when |\n|---|---|\n| rake | dig \(date) then \(Self.sentence) |\n\nUnder it"] {
                for isBack in [true, false] {
                    let h = opened(table), own = range(date, in: h)
                    h.caret(isBack ? NSMaxRange(own) : own.location)
                    if isBack { h.backspace() } else { h.forwardDelete() }
                    XCTAssertEqual(h.text, table.replacingOccurrences(of: date, with: ""), "\(date), \(isBack ? "Backspace" : "Delete")")
                    XCTAssertEqual(h.view.selectedRange, NSRange(location: own.location, length: 0), date)
                }
            }
        }
    }

    /// Words deleted at the edge of bold leave their space outside it, and two
    /// bolds with nothing left between them are one: no star ever shows.
    func testADeleteInACellLeavesMarksAgainstTheirWords() {
        for (cell, gone, left) in [("the **green tomatoes** look", "tomatoes", "the **green**  look"), ("the **green tomatoes** look", "green", "the  **tomatoes** look"),
                                   ("**one**x**two**", "x", "**onetwo**"), ("[the docs](https://example.com) now", "docs", "[the](https://example.com)  now")] {
            let h = opened("| Tool | Bed |\n|---|---|\n| rake | \(cell) |\n\nUnder it")
            h.select(range(gone, in: h))
            h.backspace()
            XCTAssertTrue(h.text.contains("| rake | \(left) |"), "\(cell) without \(gone): \(h.text)")
            XCTAssertEqual(shownSyntax(in: h), [], cell)
        }
    }

    /// A space typed at the end of the words moves the caret, as anywhere.
    func testATypedSpaceShows() {
        for table in [Self.wrapped, Self.fitting, "| Tool | Bed |\n|---|---|\n| hoe |\n\nUnder it"] {
            let h = opened(table), end = NSMaxRange(range("hoe", in: h))
            h.caret(end)
            let before = caret(h, at: end).minX
            h.type(" ")
            XCTAssertEqual(h.view.selectedRange.location, end + 1)
            XCTAssertEqual(caret(h, at: end + 1).minX, before + 5, accuracy: 3)
            h.type("x")
            XCTAssertTrue(h.text.contains("| hoe x |"), h.text)
        }
    }

    /// Past the last pipe a new cell opens where it will be drawn.
    func testARowBeingWrittenHasItsCaretInTheNextColumn() throws {
        let h = opened("| Tool | Use it when |\n|---|---|\n| rake | \(Self.sentence) |\n| hoe | \n\nUnder it"), end = range("| hoe | ", in: h)
        h.caret(NSMaxRange(end))
        XCTAssertEqual(caret(h, at: NSMaxRange(end)).minX, try XCTUnwrap(frames("Use", in: h).first).minX, accuracy: 1.5)
    }

    /// Japanese, dictation: the words show in their cell before they are committed.
    func testComposedWordsShowInTheirCell() throws {
        for table in [Self.wrapped, Self.fitting] {
            let h = opened(table), rake = range("rake", in: h)
            h.caret(NSMaxRange(rake))
            h.view.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0))
            EditorHarness.spin(0)
            XCTAssertNotNil(h.view.markedTextRange)
            let end = caret(h, at: NSMaxRange(rake) + 2), composed = try XCTUnwrap(frames("日本", in: h).first, "they are drawn")
            XCTAssertEqual(end.minX, composed.maxX, accuracy: 1.5)
            XCTAssertGreaterThan(composed.width, 20)
            h.view.unmarkText()
            h.coordinator.textViewDidChange(h.view)
            EditorHarness.spin(0)
            XCTAssertTrue(h.text.contains("| rake日本 |"), h.text)
            XCTAssertEqual(shownSyntax(in: h), [])
        }
    }

    /// What is beside and under the words stays put while they are composed.
    func testComposedWordsMoveNothingElse() throws {
        let h = opened(Self.fitting)
        h.caret(NSMaxRange(range("rake", in: h)))
        for words in ["日", "日本", "日本語"] {
            // As the keyboard does, it asks before each of them.
            _ = h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: words)
            h.view.setMarkedText(words, selectedRange: NSRange(location: (words as NSString).length, length: 0))
            EditorHarness.spin(0)
            XCTAssertEqual(try XCTUnwrap(frames("one", in: h).first).minX, try XCTUnwrap(frames("Bed", in: h).first).minX, accuracy: 1.5, words)
        }
        let wraps = opened(Self.wrapped), can = try XCTUnwrap(frames("can", in: wraps).first)
        wraps.caret(NSMaxRange(range("rake", in: wraps)))
        wraps.view.setMarkedText(String(repeating: "日本", count: 40), selectedRange: NSRange(location: 80, length: 0))
        EditorHarness.spin(0)
        let composed = try XCTUnwrap(frames(String(repeating: "日本", count: 40), in: wraps).last)
        XCTAssertGreaterThan(composed.maxY, can.minY)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(frames("can", in: wraps).first).minY, composed.maxY - 1, "the row under it makes room")
    }

    func testComposingOverSeveralCellsKeepsThePipes() {
        let h = opened(Self.fitting), rake = range("rake | **one**", in: h)
        h.view.selectedRange = NSRange(location: rake.location + 2, length: rake.length - 2)
        h.view.setMarkedText("日", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertTrue(h.text.contains("| ra日 |  |"), h.text)
    }

    /// A row with fewer cells than the header is filled where it is tapped.
    func testATapInAColumnTheRowLacksOpensItsCell() throws {
        for words in ["Bed", Self.sentence] {
            let h = opened("| Tool | \(words) |\n|---|---|\n| hoe |\n\nUnder it"), hoe = try XCTUnwrap(frames("hoe", in: h).first)
            let column = try XCTUnwrap(frames(words, in: h).first).minX, end = NSMaxRange(range("| hoe |", in: h))
            let place = try XCTUnwrap(h.view.closestPosition(to: CGPoint(x: column + 10, y: hoe.midY)))
            XCTAssertEqual(h.view.offset(from: h.view.beginningOfDocument, to: place), end)
            h.caret(end)
            XCTAssertEqual(caret(h, at: end).minX, column, accuracy: 1.5)
            XCTAssertGreaterThan(caret(h, at: end).height, 15)
            h.backspace()
            XCTAssertEqual(h.view.selectedRange.location, NSMaxRange(range("hoe", in: h)), "back to the words before")
            h.caret(end)
            h.type("x")
            XCTAssertTrue(h.text.contains("| hoe |x"), h.text)
            XCTAssertEqual(try XCTUnwrap(frames("x", in: h).first).minX, column, accuracy: 1.5)
        }
    }

    /// The caret leaves the page with its column, and a key brings it back.
    func testTheCaretScrollsWithItsTable() throws {
        let h = opened(Self.months), last = range("b1m12x", in: h)
        h.caret(NSMaxRange(last))
        let scroll = try XCTUnwrap(MarkdownStyler.tableRow(at: last.location, in: h.view.textStorage)?.scroll)
        let edge = h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding
        let shown = caret(h, at: NSMaxRange(last))
        XCTAssertGreaterThan(scroll.offset, 0)
        XCTAssertGreaterThan(shown.width, 0)
        XCTAssertTrue(shown.minX > edge && shown.minX <= edge + scroll.width)
        scroll.move(to: 0)
        XCTAssertEqual(caret(h, at: NSMaxRange(last)).width, 0, "its column is off the page")
        h.type("y")
        XCTAssertGreaterThan(caret(h, at: NSMaxRange(last) + 1).width, 0)
    }
}

private final class PressedKey: UIKey {
    private let code: UIKeyboardHIDUsage
    init(_ code: UIKeyboardHIDUsage) {
        self.code = code
        super.init()
    }
    required init?(coder: NSCoder) { nil }
    override var keyCode: UIKeyboardHIDUsage { code }
    override var modifierFlags: UIKeyModifierFlags { [] }
}
