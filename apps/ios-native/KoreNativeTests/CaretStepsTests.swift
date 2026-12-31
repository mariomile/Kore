import XCTest
@testable import Kore_Native

/// A hardware keyboard's arrows on the real editor: up and down are its own,
/// the others go on from where UIKit leaves the caret. `|` is the caret, `[ ]`
/// a selection.
@MainActor
final class CaretStepsTests: XCTestCase {
    private final class Key: UIKey {
        private let code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags
        init(_ code: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags = []) {
            (self.code, self.flags) = (code, flags)
            super.init()
        }
        required init?(coder: NSCoder) { nil }
        override var keyCode: UIKeyboardHIDUsage { code }
        override var modifierFlags: UIKeyModifierFlags { flags }
    }

    private func open(_ marked: String) -> EditorHarness {
        let h = EditorHarness(marked)
        addTeardownBlock { @MainActor in h.tearDown() }
        return h
    }

    private func press(_ input: String, _ flags: UIKeyModifierFlags = [], in h: EditorHarness) {
        guard let command = h.view.keyCommands?.last(where: { $0.input == input && $0.modifierFlags == flags }), let action = command.action else { return XCTFail("no such key") }
        h.view.perform(action, with: command)
        EditorHarness.spin(0)
    }

    /// `key`, which UIKit carries out by putting the caret at `place`.
    private func press(_ key: Key, to place: Int, in h: EditorHarness) {
        h.view.arrow = Arrow(key, from: h.view.selectedRange)
        let caret = h.view.position(from: h.view.beginningOfDocument, offset: place)!
        h.view.selectedTextRange = h.view.textRange(from: caret, to: caret)
        h.coordinator.textViewDidChangeSelection(h.view)
        EditorHarness.spin(0)
    }

    func testDownAndUpTakeADividerWhole() {
        let h = open("one|\n\n---\n\ntwo")
        for (key, expected) in [(UIKeyCommand.inputDownArrow, "one\n\n[---]\n\ntwo"), (UIKeyCommand.inputDownArrow, "one\n\n---\n\ntwo|"),
                                (UIKeyCommand.inputUpArrow, "one\n\n[---]\n\ntwo"), (UIKeyCommand.inputUpArrow, "one|\n\n---\n\ntwo")] {
            press(key, in: h)
            XCTAssertEqual(h.marked, expected)
        }
    }

    /// Wherever a finger comes down, the caret stands on a line that shows:
    /// never on a break, a table's dashes or the line that closes code.
    func testNoTapLeavesTheCaretOutOfSight() {
        let h = open("one|\n\n```\nlet a\n```\n\ntwo\n\n")
        h.diskChange("one\n\n```\nlet a\n```\n\n| a | b |\n|---|---|\n| c | d |\n\ntwo")
        let text = h.text as NSString, shown = ["one", "```", "let a", "| a | b |", "| c | d |", "two"], closing = text.range(of: "```", options: .backwards)
        h.view.layoutIfNeeded()
        for y in stride(from: h.view.textContainerInset.top, to: h.view.contentSize.height, by: 1) {
            for x in [30, 200] as [CGFloat] {
                let point = CGPoint(x: x, y: y)
                h.view.scroll.touched(at: point)
                guard let place = h.view.closestPosition(to: point) else { continue }
                h.view.selectedTextRange = h.view.textRange(from: place, to: place)
                h.coordinator.textViewDidChangeSelection(h.view)
                let line = text.lineRange(for: h.view.selectedRange), words = text.substring(with: line).trimmingCharacters(in: .newlines)
                XCTAssertTrue(shown.contains(words) && line.location != closing.location, "a tap at \(point) leaves the caret on \(words.debugDescription)")
            }
        }
    }

    /// A tap beside a divider leaves the caret at its end, to write under it.
    func testUpAndDownLeaveTheDividerTheCaretIsBeside() {
        for (key, line) in [(UIKeyCommand.inputDownArrow, "two"), (UIKeyCommand.inputUpArrow, "one")] {
            let h = open("one\n\n---|\n\ntwo")
            press(key, in: h)
            XCTAssertEqual(h.view.selectedRange.length, 0)
            XCTAssertEqual((h.text as NSString).substring(with: (h.text as NSString).lineRange(for: h.view.selectedRange)).trimmingCharacters(in: .newlines), line)
        }
    }

    /// ⌘A takes the words of the block first, then the note.
    func testSelectAllTakesTheBlockFirst() {
        for (note, words) in [("one\n\n- t‸wo\n\nthree", "two"), ("```\na\nb‸\n```\n\nx", "a\nb"), ("| a | b‸b |\n|---|---|\n\nx", "bb"), ("> on‸e\n> two\n\nx", "one\n> two")] {
            let caret = (note as NSString).range(of: "‸")
            let h = EditorHarness(raw: note.replacingOccurrences(of: "‸", with: ""), selection: NSRange(location: caret.location, length: 0))
            defer { h.tearDown() }
            press("a", .command, in: h)
            XCTAssertEqual((h.text as NSString).substring(with: h.view.selectedRange), words)
            press("a", .command, in: h)
            XCTAssertEqual(h.view.selectedRange.length, (h.text as NSString).length, "\(words), then all")
        }
    }

    /// A block opened full size from the keys goes on taking them.
    func testZoomFromTheKeysKeepsTheKeyboard() {
        let h = open("- one\n\t- in|\n- two")
        h.coordinator.run(.zoomIn)
        XCTAssertTrue(h.view.isFirstResponder)
        XCTAssertEqual(h.marked, "- one\n\t- in|\n- two")
        h.coordinator.run(.zoomOut)
        XCTAssertTrue(h.view.isFirstResponder)
    }

    func testDownFromTheLastLineOfCodeGoesUnderIt() {
        let h = open("```\nx|\n```")
        press(UIKeyCommand.inputDownArrow, in: h)
        XCTAssertEqual(h.marked, "```\nx\n```|")
        h.type("y")
        XCTAssertEqual(h.marked, "```\nx\n```\ny|")
    }

    func testAFieldInThePageKeepsItsArrows() {
        let h = open("one|\n\ntwo"), field = UITextView(frame: CGRect(x: 0, y: 0, width: 200, height: 80))
        func rows() -> Int { (h.view.keyCommands ?? []).filter { [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].contains($0.input) && $0.modifierFlags.isEmpty }.count }
        XCTAssertEqual(rows(), 2)
        h.view.addSubview(field)
        XCTAssertTrue(field.becomeFirstResponder())
        XCTAssertEqual(rows(), 0)
    }

    func testRightAndLeftGoOnPastWhatTakesNoCaret() {
        let h = open("one|\n\n---\n\ntwo")
        press(Key(.keyboardRightArrow), to: 4, in: h)
        XCTAssertEqual(h.marked, "one\n\n[---]\n\ntwo")
        press(Key(.keyboardRightArrow), to: 8, in: h)
        XCTAssertEqual(h.marked, "one\n\n---\n\n|two")
        press(Key(.keyboardLeftArrow), to: 9, in: h)
        XCTAssertEqual(h.marked, "one\n\n[---]\n\ntwo")
        press(Key(.keyboardLeftArrow), to: 5, in: h)
        XCTAssertEqual(h.marked, "one|\n\n---\n\ntwo")
    }

    /// Shift selects as UIKit does; Command goes to the note's ends.
    func testOnlyPlainKeysAreAnArrow() {
        let start = NSRange()
        XCTAssertNil(Arrow(Key(.keyboardRightArrow, .shift), from: start))
        XCTAssertNil(Arrow(Key(.keyboardDownArrow), from: start), "up and down are the editor's own")
        XCTAssertNil(Arrow(Key(.keyboardA), from: start))
        XCTAssertEqual(Arrow(Key(.keyboardDownArrow, .alternate), from: start)?.reach, .paragraph)
        XCTAssertEqual(Arrow(Key(.keyboardRightArrow, .command), from: start)?.reach, .end)
        XCTAssertEqual(Arrow(Key(.keyboardLeftArrow, .alternate), from: start)?.reach, .letter)
    }

    /// The caret put back where it was left is no arrow's doing.
    func testAMoveOfTheAppsOwnIsLeftAlone() {
        let h = open("|one\n\n---\n\ntwo")
        press(Key(.keyboardRightArrow), to: 1, in: h)
        h.select(NSRange(location: 8, length: 0))
        XCTAssertEqual(h.marked, "one\n\n---|\n\ntwo")
    }
}
