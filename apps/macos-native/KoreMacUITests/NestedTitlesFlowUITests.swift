import XCTest

/// Titles, words and quotes picked together go under the bullet above them
/// and come out again, still picked; each title folds from its arrow, and the
/// bullet can be a title itself. The iPhone's NestedTitlesFlowTests does the same.
final class NestedTitlesFlowUITests: KoreBlockFlowTestCase {
    private static let parts = ["## Before you leave", "Two bags and a map.", "### 1. Boots", "> Waxed the night before.", "### 2. Tickets", "> Two for the train."]
    private static func note(plan: String = "- Titlesflow plan", indent: String = "") -> String {
        "\(plan)\n\n" + parts.map { indent + $0 }.joined(separator: "\n\n")
    }

    private func open(_ extra: [String] = []) -> (XCUIApplication, XCUIElement) {
        let app = launch(extra)
        quickOpen(app, "Titles flow")
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Titlesflow plan'")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
        sleep(1)
        return (app, editor)
    }

    private func expect(_ wanted: String, in editor: XCUIElement, _ message: String, line: UInt = #line) {
        var shown: String { (editor.value as? String ?? "").trimmingCharacters(in: .newlines) }
        for _ in 0..<20 where !shown.hasSuffix(wanted) { usleep(250_000) }
        XCTAssertTrue(shown.hasSuffix(wanted), "\(message): \(shown.debugDescription)", line: line)
    }

    func testTitlesGoUnderTheBulletAboveAndFold() {
        let (app, editor) = open()
        let expand = app.buttons.matching(NSPredicate(format: "label == 'Expand section'"))
        let collapse = app.buttons.matching(NSPredicate(format: "label == 'Collapse section'"))
        func wait(shut: Int, open: Int, _ why: String, line: UInt = #line) {
            let end = Date().addingTimeInterval(8)
            while expand.count != shut || collapse.count != open, Date() < end { usleep(200_000) }
            XCTAssertEqual([expand.count, collapse.count], [shut, open], why, line: line)
        }
        editor.click()
        // One at a time first: a title's arrow comes with what goes in under it,
        // the caret nowhere near the title.
        editor.typeKey(.upArrow, modifierFlags: .command)
        for _ in 0..<2 { editor.typeKey(.downArrow, modifierFlags: []) }
        editor.typeKey(.tab, modifierFlags: [])
        editor.typeKey(.downArrow, modifierFlags: [])
        wait(shut: 0, open: 2, "the title alone in the bullet holds nothing")
        editor.typeKey(.tab, modifierFlags: [])
        wait(shut: 0, open: 3, "its arrow comes with the words")
        shot(app, "titles-one-by-one")
        editor.typeKey(.tab, modifierFlags: .shift)
        wait(shut: 0, open: 2, "and leaves with them")
        editor.typeKey(.upArrow, modifierFlags: [])
        editor.typeKey(.tab, modifierFlags: .shift)
        expect(Self.note(), in: editor, "as it was")
        editor.typeKey(.upArrow, modifierFlags: .command)
        // Past the bullet to the first title: the arrows step over the empty lines.
        for _ in 0..<2 { editor.typeKey(.downArrow, modifierFlags: []) }
        editor.typeKey(.escape, modifierFlags: [])
        for _ in 1..<Self.parts.count { editor.typeKey(.downArrow, modifierFlags: .shift) }
        shot(app, "titles-picked")
        editor.typeKey(.tab, modifierFlags: [])
        expect(Self.note(indent: "  "), in: editor, "all of it goes under the bullet")
        shot(app, "titles-in")
        editor.typeKey(.tab, modifierFlags: .shift)
        expect(Self.note(), in: editor, "and comes out")
        editor.typeKey(.tab, modifierFlags: [])
        expect(Self.note(indent: "  "), in: editor, "still picked, it goes back in")

        editor.typeKey(.upArrow, modifierFlags: .command)
        wait(shut: 0, open: 3, "each title has its arrow")
        shot(app, "titles-open-light")
        collapse.firstMatch.click()
        wait(shut: 1, open: 0, "the first one takes all under it out of sight")
        shot(app, "titles-shut-light")
        expand.firstMatch.click()
        wait(shut: 0, open: 3, "and gives it back")

        turn(app, "Titlesflow plan", in: editor, into: "Heading 2", shot: "titles-menu")
        expect(Self.note(plan: "- ## Titlesflow plan", indent: "  "), in: editor, "the bullet is a title now and keeps what it holds")
        wait(shut: 0, open: 4, "with an arrow of its own")
        collapse.firstMatch.click()
        expect(Self.note(plan: "+ ## Titlesflow plan", indent: "  "), in: editor, "shut, the file says so as for any bullet")
        wait(shut: 1, open: 0, "and hides all it holds")
        shot(app, "titles-plan-shut-light")
        expand.firstMatch.click()
        wait(shut: 0, open: 4, "and opens")
        let text = waitForFile("Titlesflow plan") { $0.contains(Self.note(plan: "- ## Titlesflow plan", indent: "  ")) }
        XCTAssertTrue(text.contains(Self.note(plan: "- ## Titlesflow plan", indent: "  ")), "so says the file: \(text.debugDescription)")
        app.terminate()

        let (dark, _) = open(["-kore.mac.theme", "midnight"])
        shot(dark, "titles-open-dark")
        dark.buttons.matching(NSPredicate(format: "label == 'Collapse section'")).firstMatch.click()
        sleep(1)
        shot(dark, "titles-shut-dark")
        dark.buttons.matching(NSPredicate(format: "label == 'Expand section'")).firstMatch.click()
    }
}
