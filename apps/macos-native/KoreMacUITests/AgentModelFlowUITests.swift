import XCTest

/// Settings > Vault > Find by meaning for your agents too: turning it on downloads the
/// real model with the bundled `kore`, on a Mac that never had the Tauri app.
/// What the agents then find with it is ci/prove-agent-search.sh.
final class AgentModelFlowUITests: KoreFlowTestCase {
    func testTurningOnAgentsSemanticSearchDownloadsTheModel() {
        executionTimeAllowance = 600
        // A folder of its own, so the other flows never index with the model.
        let models = "/tmp/kore-models-" + UUID().uuidString
        let app = launch(["-kore.mac.settingsPage", "vault"], environment: ["KORE_MODEL_DIR": models])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Settings…")

        let isSwitch = NSPredicate(format: "label == 'Find by meaning for your agents too' AND elementType IN %@",
                                   [XCUIElement.ElementType.switch.rawValue, XCUIElement.ElementType.checkBox.rawValue])
        let toggle = app.descendants(matching: .any).matching(isSwitch).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Vault offers search by meaning for the agents")
        XCTAssertFalse(app.staticTexts["Ready on this Mac"].exists, "nothing is downloaded before it is asked for")
        shot(app, "agent-model-off")

        toggle.click()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Downloading' OR label BEGINSWITH 'Downloading'"))
            .firstMatch.waitForExistence(timeout: 20), "the download shows its progress")
        shot(app, "agent-model-downloading")
        XCTAssertTrue(app.staticTexts["Ready on this Mac"].waitForExistence(timeout: 480), "the model arrives")
        shot(app, "agent-model-ready")
        toggle.click()
        XCTAssertTrue(app.staticTexts["Ready on this Mac"].waitForNonExistence(timeout: 10), "off hides it again")
    }
}
