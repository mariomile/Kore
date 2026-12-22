import XCTest

/// Settings > Connected apps > Granola on Kore Cloud: the card opens Kore
/// Cloud's page with the shared settings block. A Debug build started with
/// `-KoreGranolaCloudFixture connected` needs no Kore Cloud.
final class GranolaCloudFlowUITests: KoreFlowTestCase {
    func testConnectedShowsTheSettingsBlock() {
        for dark in [false, true] {
            var extra = ["-KoreGranolaCloudFixture", "connected", "-kore.mac.settingsPage", "integrations"]
            if dark { extra += ["-kore.mac.theme", "midnight"] }
            let app = launch(extra)
            app.typeKey(",", modifierFlags: .command)
            let card = element(app, "settings.app.granola")
            XCTAssertTrue(card.waitForExistence(timeout: 20), "Connected apps has the Granola card")
            card.click()
            XCTAssertTrue(app.staticTexts["86 meetings"].firstMatch.waitForExistence(timeout: 10), "Kore Cloud's page, not this Mac's connector")
            XCTAssertTrue(app.buttons["Apply to 86 notes"].firstMatch.exists)
            shot(app, "granola-cloud-detail-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }
}
