import XCTest

/// Kore's pages from the keyboard, on the real app: ⌘P lists them all, and
/// ⌘K finds one by its name or by another word for it.
final class PalettePagesFlowUITests: KoreFlowTestCase {
    private func field(_ app: XCUIApplication) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
    }

    private func text(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", words, words)).firstMatch
    }

    func testCommandPListsThePagesAndOpensOne() {
        let app = launch()
        app.typeKey("p", modifierFlags: .command)
        XCTAssertTrue(field(app).waitForExistence(timeout: 10), "⌘P opens the palette")
        XCTAssertEqual(field(app).value as? String, ">")
        XCTAssertTrue(text(app, "Pages").waitForExistence(timeout: 5), "the pages lead the list")
        shot(app, "palette-pages")
        app.typeText("browser\r")
        XCTAssertTrue(field(app).waitForNonExistence(timeout: 5), "Return opens it")
        XCTAssertTrue(app.buttons["Open in default browser"].waitForExistence(timeout: 10), "and Browser is in front")
    }

    func testCommandPTakesOverAnOpenSearch() {
        let app = launch()
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field(app).waitForExistence(timeout: 10))
        app.typeText("harbor")
        app.typeKey("p", modifierFlags: .command)
        app.typeText("ins")
        XCTAssertEqual(field(app).value as? String, ">ins", "what is typed next narrows the pages")
        app.typeKey("k", modifierFlags: .command)
        app.typeText("harbor")
        XCTAssertEqual(field(app).value as? String, "harbor", "⌘K goes back to the search")
        app.typeKey(.escape, modifierFlags: [])
    }

    func testASearchFindsAPageByAnotherWordForIt() {
        let app = launch()
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field(app).waitForExistence(timeout: 10))
        app.typeText("usage")
        XCTAssertTrue(text(app, "Insights").waitForExistence(timeout: 5), "Insights is offered")
        shot(app, "palette-usage")
        app.typeKey(.escape, modifierFlags: [])
    }
}
