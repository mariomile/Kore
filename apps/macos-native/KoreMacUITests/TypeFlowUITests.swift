import XCTest

/// A type's page on the real app: the table's column menu and new row, and
/// the Grid layout (the flows that broke on 2026-12-18: the grid cards spilt
/// past the column, the column menu had no freeze, the last row took no title).
final class TypeFlowUITests: KoreFlowTestCase {
    /// The seeded Project type (ci/seed-types.py), with fields and five views.
    private func openProjects(_ app: XCUIApplication) {
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'sidebar.type.' AND identifier CONTAINS[c] 'project'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the sidebar lists the Project type")
        row.click()
    }

    /// Right-click a column: Freeze, then Unfreeze; the table's last line
    /// takes a title and Enter makes the note.
    func testTableColumnMenuFreezesAndTheLastLineMakesANote() {
        let app = launch()
        openProjects(app)
        // The type remembers its last view (the Grid flow may have left it there).
        let table = element(app, "type.view.all")
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the type has its table view")
        table.click()
        let title = element(app, "type.column.title")
        XCTAssertTrue(title.waitForExistence(timeout: 20), "the table shows its Title column")

        // On the header's words, clear of its resize edge.
        let words = title.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        words.rightClick()
        let freeze = app.menuItems["Freeze up to column"]
        let menuShown = freeze.waitForExistence(timeout: 5)
        if !menuShown { shot(app, "type-column-menu-missing"); print("[e2e] title column \(title.frame) \(title.debugDescription)") }
        XCTAssertTrue(menuShown, "the column menu offers Freeze")
        freeze.click()
        words.rightClick()
        let unfreeze = app.menuItems["Unfreeze columns"]
        XCTAssertTrue(unfreeze.waitForExistence(timeout: 5), "a frozen table offers Unfreeze")
        unfreeze.click()

        let newRow = app.buttons["New row"].firstMatch
        XCTAssertTrue(newRow.waitForExistence(timeout: 10), "the table's last line is the next row")
        newRow.click()
        let field = app.textFields["New row title"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the new row takes a title")
        // Keys go where a person's would: to the window, not to the field by
        // name, so this fails if the field did not take the keyboard.
        sleep(1)
        print("[e2e] new row field focused: \(String(describing: field.value(forKey: "hasKeyboardFocus")))")
        shot(app, "type-new-row")
        app.typeText("Flow test row\r")
        XCTAssertTrue(app.staticTexts["Flow test row"].firstMatch.waitForExistence(timeout: 10), "the titled row shows in the table")
        shot(app, "type-table")
    }

    /// Drag a column's right edge: the column widens and stays so; a
    /// double-click on the edge puts it back (collection-table.tsx).
    func testAColumnResizesByItsEdgeAndResetsOnDoubleClick() {
        let app = launch()
        openProjects(app)
        let table = element(app, "type.view.all")
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the type has its table view")
        table.click()
        let column = element(app, "type.column.status")
        let edge = element(app, "type.resize.status")
        XCTAssertTrue(column.waitForExistence(timeout: 20) && edge.exists, "the Status column has its edge")
        let before = column.frame.width
        let from = edge.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.2, thenDragTo: from.withOffset(CGVector(dx: 96, dy: 0)))
        sleep(1)
        let wide = column.frame.width
        print("[e2e] resize status: \(before) -> \(wide)")
        shot(app, "type-resized")
        XCTAssertGreaterThan(wide, before + 60, "the drag widens the column")
        // Where a person sees the edge now: the widened column's right end.
        column.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -3, dy: 0)).doubleClick()
        sleep(1)
        XCTAssertEqual(column.frame.width, before, accuracy: 1, "a double-click puts the default width back")
    }

    /// The Grid view: every card sits inside the grid, and the cards share
    /// one width (before: a long option badge widened its card past the page).
    func testGridCardsShareOneWidthInsideThePage() {
        let app = launch()
        openProjects(app)
        let tab = element(app, "type.view.grid")
        XCTAssertTrue(tab.waitForExistence(timeout: 20), "the type has its Grid view")
        tab.click()
        let grid = element(app, "type.grid")
        XCTAssertTrue(grid.waitForExistence(timeout: 10), "the Grid layout shows")
        let cards = app.descendants(matching: .any).matching(identifier: "note.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10), "the grid has cards")
        shot(app, "type-grid")

        let frames = cards.allElementsBoundByIndex.map(\.frame).filter { !$0.isEmpty }
        print("[e2e] grid \(grid.frame) cards \(frames)")
        XCTAssertGreaterThanOrEqual(frames.count, 3, "the seeded projects show as cards")
        let widths = frames.map(\.width)
        XCTAssertLessThanOrEqual((widths.max() ?? 0) - (widths.min() ?? 0), 1, "the cards share one width")
        for frame in frames {
            XCTAssertGreaterThanOrEqual(frame.minX, grid.frame.minX - 1, "a card starts inside the grid")
            XCTAssertLessThanOrEqual(frame.maxX, grid.frame.maxX + 1, "a card ends inside the grid")
        }
    }
}
