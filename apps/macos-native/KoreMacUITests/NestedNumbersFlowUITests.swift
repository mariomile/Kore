import XCTest

/// A numbered list inside a bullet on the real app, by every way there is to
/// ask for one: typed, with ⌘⇧7 and from the block's menu. The iPhone's
/// NestedNumbersFlowTests does the same.
final class NestedNumbersFlowUITests: KoreBlockFlowTestCase {
    private static let pasted = "- Answerflow plan\n  - **1. Pack**\n\n    Boots and a coat.\n\n    **2. Tickets**\n\n    Two for the train.\n\n    **3. Keys**\n\n    Under the pot.\n- After it"
    private static let counted = "- Answerflow plan\n  1. **Pack**\n\n     Boots and a coat.\n\n  2. **Tickets**\n\n     Two for the train.\n\n  3. **Keys**\n\n     Under the pot.\n- After it"

    private func open(_ name: String, holding words: String, _ extra: [String] = []) -> (XCUIApplication, XCUIElement) {
        let app = launch(extra)
        quickOpen(app, name)
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
        sleep(1)
        return (app, editor)
    }

    private func expect(_ wanted: String, in editor: XCUIElement, _ message: String, line: UInt = #line) {
        var shown: String { (editor.value as? String ?? "").trimmingCharacters(in: .newlines) }
        for _ in 0..<20 where !shown.hasSuffix(wanted) { usleep(250_000) }
        XCTAssertTrue(shown.hasSuffix(wanted), "\(message): \(shown.debugDescription)", line: line)
    }

    /// `1.` typed in a nested bullet numbers it, the next ones count on, and
    /// Tab and ⇧Tab count each level on its own.
    func testANumberTypedInABulletCountsOn() {
        let (app, editor) = open("Numbers flow", holding: "Numbersflow plan")
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("\r\t1. Pack")
        expect("- Numbersflow plan\n  1. Pack", in: editor, "the bullet is a number now")
        editor.typeText("\rTickets\r\tPrint them\r")
        editor.typeKey(.tab, modifierFlags: .shift)
        editor.typeText("Keys")
        let whole = "- Numbersflow plan\n  1. Pack\n  2. Tickets\n    1. Print them\n  3. Keys"
        expect(whole, in: editor, "each level counts on its own")
        shot(app, "numbers-typed")
        editor.typeKey(.tab, modifierFlags: .shift)
        expect("    1. Print them\n1. Keys", in: editor, "⇧Tab starts a list of its own")
        editor.typeKey("z", modifierFlags: .command)
        expect(whole, in: editor, "one Undo takes it back")
        let text = waitForFile("Numbersflow plan") { $0.contains(whole) }
        XCTAssertTrue(text.contains(whole), "and so says the file: \(text)")
    }

    /// Esc selects the item with the whole answer, ⌘⇧7 makes an item of each
    /// number, what is under each its text, and takes the numbers off again.
    func testTheShortcutCountsTheNumbersInTheWords() {
        let (app, editor) = open("Answer flow", holding: "Answerflow plan")
        editor.click()
        editor.typeKey(.upArrow, modifierFlags: .command)
        for _ in 0..<2 { editor.typeKey(.downArrow, modifierFlags: []) }
        editor.typeKey(.escape, modifierFlags: [])
        shot(app, "numbers-selected")
        editor.typeKey("7", modifierFlags: [.command, .shift])
        expect(Self.counted, in: editor, "one list of three, each with its text")
        shot(app, "numbers-shortcut")
        editor.typeKey("7", modifierFlags: [.command, .shift])
        expect(Self.counted.replacingOccurrences(of: #"\d\. "#, with: "", options: .regularExpression), in: editor, "pressed again, the numbers go")
        for _ in 0..<2 { editor.typeKey("z", modifierFlags: .command) }
        expect(Self.pasted, in: editor, "Undo gives the words back")
    }

    /// The same from the block's menu: Turn into, Ordered list.
    func testTurnIntoCountsTheNumbersInTheWords() {
        for (look, extra) in [("light", []), ("dark", ["-kore.mac.theme", "midnight"])] {
            let (app, editor) = open("Answer flow", holding: "Answerflow plan", extra)
            shot(app, "numbers-before-\(look)")
            turn(app, "1. Pack", in: editor, into: "Ordered list", shot: "numbers-menu-\(look)")
            expect(Self.counted, in: editor, "one list of three, each with its text")
            shot(app, "numbers-counted-\(look)")
            editor.typeKey("z", modifierFlags: .command)
            expect(Self.pasted, in: editor, "one Undo gives the words back")
            // The next look opens the note from the disk: ended before the save,
            // it would start on the counted list.
            let saved = waitForFile("Answerflow plan") { $0.contains(Self.pasted) }
            XCTAssertTrue(saved.contains(Self.pasted), "and so says the file: \(saved)")
            app.terminate()
        }
    }
}
