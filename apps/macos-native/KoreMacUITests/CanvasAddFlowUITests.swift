import XCTest

/// The canvas toolbar (Tauri's CanvasAddTools) on the real app: a new
/// canvas takes a group, a text card typed in place and a note picked
/// from the vault.
final class CanvasAddFlowUITests: KoreFlowTestCase {
    func testANewCanvasTakesAGroupATextCardAndANote() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, ">New canvas")
        let name = element(app, "canvas.name")
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the new canvas asks for its name")
        // The name is selected: typing replaces it.
        sleep(1)
        app.typeText("Flow board")
        XCTAssertTrue(element(app, "canvas.folder").exists, "and for the folder to save it in")
        shot(app, "canvas-name")
        app.typeKey(.return, modifierFlags: [])

        let group = app.buttons["Add group"]
        let tools = group.waitForExistence(timeout: 15)
        shot(app, "canvas-new")
        XCTAssertTrue(tools, "the canvas shows its add tools")
        group.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(app.textFields["Group name"].waitForExistence(timeout: 10), "the group lands on the board, its name ready to type")

        app.buttons["Add text"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let card = element(app, "canvas.textEditor")
        let typing = card.waitForExistence(timeout: 10)
        shot(app, "canvas-text-card")
        if !typing { print("[e2e] canvas tree: " + app.windows.firstMatch.debugDescription.split(separator: "\n").filter { $0.contains("TextView") || $0.contains("Group") || $0.contains("canvas") }.prefix(20).joined(separator: " | ")) }
        XCTAssertTrue(typing, "the text card opens for typing")
        // Typed with no click first: the card opens with the keys, or Delete would remove it.
        sleep(1)
        app.typeText("Hello boardd")
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        let typed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Hello board' OR value CONTAINS 'Hello board'")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 10), "the text card keeps what was typed")

        app.buttons["Add note"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let field = element(app, "notePicker.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the note picker opens")
        field.click()
        field.typeText("Replace flow")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Replace flow'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the picker finds the note")
        row.click()
        XCTAssertTrue(app.staticTexts["Replace flow"].waitForExistence(timeout: 10), "the note card lands on the board")
        shot(app, "canvas-added")
    }
}
