import XCTest

/// Settings > Connected apps > Granola on Kore Cloud: the card opens Kore
/// Cloud's page with the shared settings block. A Debug build started with
/// `-KoreGranolaCloudFixture checking|connected` needs no Kore Cloud.
final class GranolaCloudFlowUITests: KoreFlowTestCase {
    /// Settings on Connected apps, with its Granola card.
    private func openConnectedApps(_ fixture: String, dark: Bool) -> (app: XCUIApplication, card: XCUIElement) {
        var extra = ["-KoreGranolaCloudFixture", fixture, "-kore.mac.settingsPage", "integrations"]
        if dark { extra += ["-kore.mac.theme", "midnight"] }
        let app = launch(extra)
        app.typeKey(",", modifierFlags: .command)
        let card = element(app, "settings.app.granola")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Connected apps has the Granola card")
        return (app, card)
    }

    func testTheFirstPassSaysItChecksPastMeetings() {
        for dark in [false, true] {
            let (app, card) = openConnectedApps("checking", dark: dark)
            shot(app, "granola-cloud-card-checking-\(dark ? "dark" : "light")")
            card.click()
            XCTAssertTrue(app.staticTexts["64 meetings in your vault, 4 new"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Checking past meetings"].firstMatch.exists, "the pill")
            shot(app, "granola-cloud-checking-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testConnectedShowsTheSettingsBlock() {
        for dark in [false, true] {
            let (app, card) = openConnectedApps("connected", dark: dark)
            card.click()
            XCTAssertTrue(app.staticTexts["86 meetings in your vault"].firstMatch.waitForExistence(timeout: 10), "Kore Cloud's page, not this Mac's connector")
            XCTAssertTrue(app.buttons["Apply to 86 notes"].firstMatch.exists)
            shot(app, "granola-cloud-detail-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }
}
