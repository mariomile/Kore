import XCTest

/// The canvas toolbar (Tauri's CanvasAddTools) on the real app: a new
/// canvas takes a group, a text card typed in place and a note picked
/// from the vault.
final class CanvasAddFlowUITests: KoreFlowTestCase {
    func testANewCanvasTakesAGroupATextCardAndANote() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        app.typeKey("o", modifierFlags: .command)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10), "Quick Open shows")
        app.typeText(">New canvas")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])

        let group = app.buttons["Add group"]
        XCTAssertTrue(group.waitForExistence(timeout: 15), "the canvas shows its add tools")
        group.click()
        XCTAssertTrue(app.staticTexts["Group"].waitForExistence(timeout: 10), "the group lands on the board")

        app.buttons["Add text card"].click()
        let card = app.textViews.firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the text card opens for typing")
        card.click()
        card.typeText("Hello board")
        app.typeKey(.escape, modifierFlags: [])
        let typed = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Hello board' OR value CONTAINS 'Hello board'")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 10), "the text card keeps what was typed")

        app.buttons["Add note"].click()
        let field = element(app, "canvas.notePicker")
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
