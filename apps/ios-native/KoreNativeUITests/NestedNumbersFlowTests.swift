import XCTest

/// A numbered list inside a bullet, by every way there is to ask for one: the
/// number typed in the item, the bar's list button, and Turn into on a block
/// whose numbers are only words. The vault needs nothing: the tests write
/// `Numbers.md`.
final class NestedNumbersFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var path: String { (env["KORE_VAULT"] ?? "") + "/Numbers.md" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// As an answer copied from elsewhere: one item, the other numbers in its text.
    private static let pasted = "# Numbers\n\n- Weekend plan\n  - **1. Pack**\n\n    Boots and a coat.\n\n    **2. Tickets**\n\n    Two for the train.\n\n    **3. Keys**\n\n    Under the pot.\n- After it\n"
    private static let counted = "# Numbers\n\n- Weekend plan\n  1. **Pack**\n\n     Boots and a coat.\n\n  2. **Tickets**\n\n     Two for the train.\n\n  3. **Keys**\n\n     Under the pot.\n- After it\n"

    /// The first body line, under the title (BlockTests' row 1).
    private var firstRow: CGFloat { CGFloat(Double(env["KORE_ROW_1"] ?? "") ?? 197) }
    private var file: String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    private func open(_ note: String) {
        continueAfterFailure = false
        try? note.write(toFile: path, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(1.2)
        app.open(URL(string: "korenative://open?path=Numbers.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Weekend plan'")).firstMatch.waitForExistence(timeout: 8), "the note opens")
        p(1.5)
    }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// The caret at the end of the row at `y`, the keyboard up.
    private func write(at y: CGFloat) {
        pt(380, y).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "a tap beside the words brings the keyboard")
        app.typeKey(.rightArrow, modifierFlags: .command)
        p(0.5)
    }

    private func press(_ button: String) {
        let button = app.buttons["format-\(button)"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 4) && button.isEnabled, "\(button) is on the bar and lit")
        button.tap()
        p(0.6)
    }

    private func expect(_ wanted: String, _ message: String, line: UInt = #line) {
        for _ in 0..<30 where file.trimmingCharacters(in: .newlines) != wanted.trimmingCharacters(in: .newlines) { p(0.3) }
        // On one line, so that a run's log holds all of it.
        XCTAssertEqual(file.trimmingCharacters(in: .newlines).debugDescription, wanted.trimmingCharacters(in: .newlines).debugDescription, message, line: line)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/numbers-\(tag)-\(scheme).png"))
    }

    /// `1.` typed in a nested bullet numbers it, the next ones count on, and
    /// Indent and Outdent count each level on its own.
    func testANumberTypedInABulletCountsOn() {
        open("# Numbers\n\n- Weekend plan\n")
        write(at: firstRow)
        app.typeText("\n")
        press("indent")
        app.typeText("1. Pack")
        expect("# Numbers\n\n- Weekend plan\n  1. Pack", "the bullet is a number now")
        app.typeText("\nTickets\n")
        press("indent")
        app.typeText("Print them\n")
        press("outdent")
        app.typeText("Keys")
        expect("# Numbers\n\n- Weekend plan\n  1. Pack\n  2. Tickets\n    1. Print them\n  3. Keys", "each level counts on its own")
        shot("typed")
        press("outdent")
        expect("# Numbers\n\n- Weekend plan\n  1. Pack\n  2. Tickets\n    1. Print them\n1. Keys", "Outdent starts a list of its own")
        press("indent")
        expect("# Numbers\n\n- Weekend plan\n  1. Pack\n  2. Tickets\n    1. Print them\n  3. Keys", "and Indent goes on from the one above")
    }

    /// Words under an item go into it with Indent and come out with Outdent.
    func testWordsGoIntoTheItemAbove() {
        open("# Numbers\n\n- Weekend plan\n\nBoots and a coat.\n")
        write(at: firstRow + 34)
        press("indent")
        expect("# Numbers\n\n- Weekend plan\n\n  Boots and a coat.", "Indent takes the words into the item")
        shot("words-in")
        press("outdent")
        expect("# Numbers\n\n- Weekend plan\n\nBoots and a coat.", "Outdent takes them out")
    }

    /// Turn into: Numbered list, on the block that holds the whole answer,
    /// makes an item of each number and leaves what is under each its text.
    func testTurnIntoCountsTheNumbersInTheWords() {
        open(Self.pasted)
        shot("before")
        let row = firstRow + 34
        pt(300, row).press(forDuration: 0.02, thenDragTo: pt(150, row), withVelocity: .slow, thenHoldForDuration: 0.1)
        let turn = app.buttons["Turn into"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 4), "the swipe selects the block")
        p(0.8)
        shot("selected")
        turn.tap()
        let kind = app.buttons["Numbered list"].firstMatch
        XCTAssertTrue(kind.waitForExistence(timeout: 4), "the sheet offers it")
        p(0.8)
        kind.tap()
        expect(Self.counted, "one list of three, each with its text")
        p(0.8)
        shot("counted-selected")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Done, '")).firstMatch.tap()
        p(1)
        shot("counted")
        write(at: firstRow)
        app.undoByShaking()
        expect(Self.pasted, "one Undo gives the words back")
    }

    /// The bar's list button on that first item: a real number, its text still
    /// under its words, and back.
    func testTheListButtonCountsANumberInTheWords() {
        open(Self.pasted)
        write(at: firstRow + 34)
        press("list")
        let wanted = "# Numbers\n\n- Weekend plan\n  1. **Pack**\n\n     Boots and a coat.\n\n     **2. Tickets**\n\n     Two for the train.\n\n     **3. Keys**\n\n     Under the pot.\n- After it\n"
        expect(wanted, "the number in the words is the item's own")
        shot("button")
        app.undoByShaking()
        shot("button-undone")
        expect(Self.pasted, "one Undo gives the words back")
    }
}
