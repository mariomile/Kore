import XCTest

/// A Markdown table wider than the page, in a note on the real app: its words
/// wrap inside their columns, Find reaches them, and typing goes in the cell
/// (ci/seed-flows.py, "Wide table").
final class NoteTableFlowUITests: KoreFlowTestCase {
    func testAWideTableWrapsAndIsWrittenInItsCells() { wraps("light") }
    func testAWideTableWrapsInTheDark() { wraps("dark") }

    /// The tables an agent writes in other ways than ours: they show as tables,
    /// and opening and leaving the note writes nothing.
    func testEveryShapeOfTableIsOne() { shapes("light") }
    func testEveryShapeOfTableIsOneInTheDark() { shapes("dark") }

    /// More columns than the page: the table moves sideways under two fingers,
    /// follows the caret, and the note stays as it was.
    func testATableWiderThanThePageScrolls() { scrolls("light") }
    func testATableWiderThanThePageScrollsInTheDark() { scrolls("dark") }

    private func scrolls(_ theme: String) {
        let app = launch(["-kore.mac.theme", theme])
        quickOpen(app, "Harvest table")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(2)
        let original = (editor.value as? String) ?? ""
        XCTAssertTrue(original.contains("| December |"), "the note is the seeded one: \(original.debugDescription)")
        shot(app, "table-scroll-start-\(theme)")
        // The table's last columns on the page, under its header.
        let lastColumns = CGRect(x: 0.62, y: 0.36, width: 0.24, height: 0.6), atStart = inks(app, in: lastColumns)
        XCTAssertGreaterThan(atStart, 100, "the months there show")
        // Some row of the fifteen, near the page's right edge.
        let table = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 320))
        table.scroll(byDeltaX: -4_000, deltaY: 0)
        shot(app, "table-scroll-moved-\(theme)")
        sleep(2)
        shot(app, "table-scroll-rest-\(theme)")
        // The year's last months stand where its first ones did.
        XCTAssertGreaterThan(inks(app, in: lastColumns), atStart / 2, "the scrolled table shows its last columns")

        // A click there writes in a month of the year's end: without the
        // scroll it would be one of the first six.
        table.withOffset(CGVector(dx: 180, dy: 0)).click()
        sleep(1)
        editor.typeText("QQ")
        sleep(1)
        shot(app, "table-scroll-editing-\(theme)")
        let written = ((editor.value as? String) ?? "").components(separatedBy: "\n").first { $0.contains("QQ") } ?? ""
        let column = written.components(separatedBy: "|").firstIndex { $0.contains("QQ") } ?? 0
        XCTAssertGreaterThan(column, 9, "the key went into \(written.debugDescription)")
        for _ in 0..<2 { editor.typeKey(.delete, modifierFlags: []) }

        // Find brings a month that is off the page into sight.
        app.typeKey("f", modifierFlags: .command)
        app.typeText("January")
        sleep(1)
        shot(app, "table-scroll-find-\(theme)")
        app.typeKey(.escape, modifierFlags: [])
        sleep(1)
        XCTAssertEqual((editor.value as? String) ?? "", original, "the note is as it was")
    }

    private func shapes(_ theme: String) {
        let app = launch(["-kore.mac.theme", theme])
        quickOpen(app, "Table shapes")
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        let original = (editor.value as? String) ?? ""
        XCTAssertTrue(original.contains("Bed | Plant | Water"), "the note is the seeded one: \(original.debugDescription)")
        shot(app, "table-shapes-\(theme)")
        // Down through every table and its hidden lines.
        for _ in 0..<12 { editor.typeKey(.downArrow, modifierFlags: []) }
        sleep(1)
        shot(app, "table-shapes-caret-\(theme)")
        XCTAssertEqual((editor.value as? String) ?? "", original, "the note is as it was")
    }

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
