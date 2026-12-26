import XCTest

/// A Markdown table wider than the page, in a note on the real app: its words
/// wrap inside their columns, Find reaches them, and typing goes in the cell
/// (ci/seed-flows.py, "Wide table").
final class NoteTableFlowUITests: KoreFlowTestCase {
    func testAWideTableWrapsAndIsWrittenInItsCells() { wraps("light") }
    func testAWideTableWrapsInTheDark() { wraps("dark") }

    private func wraps(_ theme: String) {
        let app = launch(["-kore.mac.theme", theme])
        quickOpen(app, "Wide table")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        var text: String { (editor.value as? String) ?? "" }
        let original = text
        XCTAssertTrue(original.contains("| rake |"), "the note is the seeded one: \(original.debugDescription)")
        shot(app, "table-wide-\(theme)")

        // Find shows its matches in the cells.
        app.typeKey("f", modifierFlags: .command)
        app.typeText("tomatoes")
        sleep(1)
        shot(app, "table-find-\(theme)")
        app.typeKey(.escape, modifierFlags: [])

        // Find left its match selected: a key writes in that cell and nowhere else.
        sleep(1)
        shot(app, "table-found-\(theme)")
        editor.typeKey(.rightArrow, modifierFlags: [])
        editor.typeText("QQ")
        sleep(1)
        shot(app, "table-editing-\(theme)")
        XCTAssertEqual(text, original.replacingOccurrences(of: "tomatoes", with: "tomatoesQQ"), "the key lands in the cell")
        for _ in 0..<2 { editor.typeKey(.delete, modifierFlags: []) }
        sleep(1)
        XCTAssertEqual(text, original, "the note is as it was")
    }
}
