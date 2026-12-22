import XCTest

/// Settings > Connected apps > Readwise on the real app: Kore Cloud syncs it,
/// the card only hands over the token and shows the sync. A Debug build
/// started with `-KoreReadwiseFixture off|connected|unreachable` needs no Kore Cloud;
/// each state is shot light and dark.
final class ReadwiseFlowUITests: KoreFlowTestCase {
    private func openReadwise(_ fixture: String, dark: Bool) -> XCUIApplication {
        var extra = ["-KoreReadwiseFixture", fixture, "-kore.mac.settingsPage", "integrations"]
        if dark { extra += ["-kore.mac.theme", "midnight"] }
        let app = launch(extra)
        app.typeKey(",", modifierFlags: .command)
        let card = element(app, "settings.app.readwise")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Connected apps has the Readwise card")
        shot(app, "readwise-card-\(fixture)-\(dark ? "dark" : "light")")
        card.click()
        return app
    }

    func testNotConnectedTakesTheToken() {
        for dark in [false, true] {
            let app = openReadwise("off", dark: dark)
            let field = app.secureTextFields.matching(NSPredicate(format: "placeholderValue == %@", "Paste your access token")).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10), "the access token field")
            XCTAssertTrue(app.buttons["Get access token"].firstMatch.exists)
            field.click()
            app.typeText("bad-token")
            app.buttons["Connect"].firstMatch.click()
            XCTAssertTrue(app.staticTexts["Readwise rejected the access token"].firstMatch.waitForExistence(timeout: 5), "a refused token is reported")
            shot(app, "readwise-detail-refused-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testUnreachableKoreCloudOffersARetry() {
        for dark in [false, true] {
            let app = openReadwise("unreachable", dark: dark)
            XCTAssertTrue(app.buttons["Try again"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["Get access token"].firstMatch.exists, "it may well be connected")
            shot(app, "readwise-detail-unreachable-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testConnectedShowsTheSyncAndItsActions() {
        for dark in [false, true] {
            let app = openReadwise("connected", dark: dark)
            XCTAssertTrue(app.staticTexts["Every 15 minutes · Input/Readwise"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["318 notes · 12 updated"].firstMatch.exists)
            XCTAssertTrue(app.buttons["Sync now"].firstMatch.exists && app.buttons["Disconnect"].firstMatch.exists)
            shot(app, "readwise-detail-connected-\(dark ? "dark" : "light")")
            // A type of its own for new notes, saved on Return.
            let type = app.textFields.matching(NSPredicate(format: "value == %@", "Readwise")).firstMatch
            XCTAssertTrue(type.waitForExistence(timeout: 5), "the Type field")
            reveal(app, type)
            type.click()
            app.typeKey("a", modifierFlags: .command)
            app.typeText("Highlight\r")
            XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == %@", "Highlight")).firstMatch.waitForExistence(timeout: 3))
            shot(app, "readwise-detail-settings-\(dark ? "dark" : "light")")
            // A folder typed and not confirmed: Apply saves it first.
            let folder = app.textFields.matching(NSPredicate(format: "value == %@", "Input/Readwise")).firstMatch
            folder.click()
            app.typeKey("a", modifierFlags: .command)
            app.typeText("Books")
            let apply = app.buttons["Apply to 318 notes"].firstMatch
            XCTAssertTrue(apply.waitForExistence(timeout: 5), "the Apply button")
            apply.click()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "Last update: 318 notes", "Last update: 318 notes"))
                .firstMatch.waitForExistence(timeout: 5), "the result of Apply")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH %@ OR label BEGINSWITH %@", "Books/", "Books/"))
                .firstMatch.exists, "the typed folder was saved")
            shot(app, "readwise-detail-applied-\(dark ? "dark" : "light")")
            app.buttons["Disconnect"].firstMatch.click()
            let field = app.secureTextFields.matching(NSPredicate(format: "placeholderValue == %@", "Paste your access token")).firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5), "back to the token field")
            app.terminate()
        }
    }
}
