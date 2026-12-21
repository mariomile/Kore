import XCTest

/// Editing a board like Tauri's (use-canvas-editing.ts) on the real app: a
/// click selects a card and its menu colours and shapes it, the corner
/// resizes it, a side dot pulls an arrow onto another card, Delete removes
/// a card with its arrows, a double click renames a group, Undo takes it back.
final class CanvasEditFlowUITests: KoreFlowTestCase {
    private func arrows(_ app: XCUIApplication) -> Int {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'canvas.edge.'")).count
    }

    private func drag(_ from: XCUIElement, by offset: CGVector) {
        let start = from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: start.withOffset(offset))
    }

    func testACardsColourShapeSizeArrowsAndGroupNameEditInPlace() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, ">Canvases")
        let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Launch'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 15), "the Canvases page lists the board")
        tile.click()
        let risks = element(app, "canvas.node.t2")
        XCTAssertTrue(risks.waitForExistence(timeout: 15), "the board opens")
        shot(app, "canvas-board")
        XCTAssertEqual(arrows(app), 2, "the seeded board has two arrows")

        risks.click()
        let selectionMenu = element(app, "canvas.selectionMenu")
        XCTAssertTrue(selectionMenu.waitForExistence(timeout: 10), "a click selects the card and shows its menu")
        selectionMenu.buttons["Color 5"].click()
        selectionMenu.buttons["Diamond"].click()
        let diamond = element(app, "canvas.selectionMenu").buttons["Diamond"]
        XCTAssertTrue(diamond.waitForExistence(timeout: 10))
        XCTAssertTrue(diamond.isSelected, "the card takes the diamond")
        shot(app, "canvas-selected")

        let before = risks.frame
        drag(element(app, "canvas.resize"), by: CGVector(dx: 120, dy: 60))
        let grown = NSPredicate { _, _ in risks.frame.width > before.width + 60 }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: grown, evaluatedWith: nil)], timeout: 10), .completed,
                       "the corner resizes the card (\(before.width) → \(risks.frame.width))")
        shot(app, "canvas-resized")

        element(app, "canvas.node.f1").click()
        let dot = element(app, "canvas.connect.bottom")
        XCTAssertTrue(dot.waitForExistence(timeout: 10), "the selected card shows its connector dots")
        let target = risks.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        dot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.2, thenDragTo: target)
        let joined = NSPredicate { _, _ in self.arrows(app) == 3 }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: joined, evaluatedWith: nil)], timeout: 10), .completed,
                       "a dot pulled onto another card draws an arrow")
        shot(app, "canvas-connected")

        risks.click()
        app.typeKey(.delete, modifierFlags: [])
        let gone = NSPredicate { _, _ in !risks.exists }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: gone, evaluatedWith: nil)], timeout: 10), .completed, "Delete removes the card")
        XCTAssertEqual(arrows(app), 1, "its two arrows go with it")

        element(app, "canvas.node.g1").coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.86)).doubleClick()
        let name = app.textFields["Group name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "a double click opens the group's name")
        name.typeKey("a", modifierFlags: .command)
        name.typeText("Launch plan\r")
        XCTAssertTrue(element(app, "canvas.node.g1").staticTexts["Launch plan"].waitForExistence(timeout: 10), "the group keeps its new name")
        shot(app, "canvas-renamed")

        menu(app, "Undo")
        XCTAssertTrue(element(app, "canvas.node.g1").staticTexts["Launch"].waitForExistence(timeout: 10), "Undo puts the old name back")

        // The group is the board's outermost node: its own origin moves with it.
        let group = element(app, "canvas.node.g1"), start = group.frame.minX
        let grip = group.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.86))
        grip.press(forDuration: 0.2, thenDragTo: grip.withOffset(CGVector(dx: 100, dy: 0)))
        let moved = NSPredicate { _, _ in abs(group.frame.minX - start - 100) <= 20 }
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: moved, evaluatedWith: nil)], timeout: 10), .completed,
                       "the group follows the pointer (\(start) → \(group.frame.minX))")
        shot(app, "canvas-group-moved")
    }
}
