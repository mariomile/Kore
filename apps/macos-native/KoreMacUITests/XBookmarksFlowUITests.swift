import XCTest

/// Settings > Connected apps > X on the real app, in both states (a Debug
/// build started with `-KoreXFixture off|connected` needs no Kore Cloud).
final class XBookmarksFlowUITests: KoreFlowTestCase {
    private func openX(_ fixture: String) -> XCUIApplication {
        let app = launch(["-KoreXFixture", fixture, "-kore.mac.settingsPage", "integrations"])
        app.typeKey(",", modifierFlags: .command)
        let card = element(app, "settings.app.x")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Connected apps has the X card")
        shot(app, "x-card-\(fixture)")
        card.click()
        return app
    }

    func testNotConnectedAsksForTheClientID() {
        let app = openX("off")
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "Paste the Client ID")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the Client ID field")
        XCTAssertTrue(app.buttons["Copy"].firstMatch.exists, "the callback URL to copy")
        field.click()
        app.typeText("Rk9vQmFyQ2xpZW50SWQ")
        shot(app, "x-detail-off")
    }

    func testOneTapWhenKoreCloudHasItsOwnXApp() {
        let app = openX("simple")
        let connect = app.buttons["Connect X"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 10) && connect.isEnabled, "Connect X works at once")
        XCTAssertFalse(app.buttons["Copy"].firstMatch.exists, "no callback URL to copy")
        shot(app, "x-detail-simple")
    }

    func testConnectedShowsTheAccountAndItsActions() {
        let app = openX("connected")
        XCTAssertTrue(app.staticTexts["@mariomiletta"].firstMatch.waitForExistence(timeout: 10), "the X account")
        XCTAssertTrue(app.buttons["Sync now"].firstMatch.exists && app.buttons["Disconnect"].firstMatch.exists)
        shot(app, "x-detail-connected")
    }
}
