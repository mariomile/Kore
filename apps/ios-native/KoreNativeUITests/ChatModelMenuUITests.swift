import XCTest

/// The composer's model chip and its menu on the real app: the chip shows the
/// engine's logo and the model's short name, the sheet lists the models
/// Settings shows, the on-device one and the effort, a pick changes the chip,
/// and a model switched on in Settings joins the sheet. One Anthropic entry is saved through
/// the launch arguments (no key: nothing is sent), and the demo engine
/// answers, so no request leaves the simulator.
final class ChatModelMenuUITests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private static func hex(_ json: String) -> String { "<" + json.utf8.map { String(format: "%02x", $0) }.joined() + ">" }

    override func setUp() {
        continueAfterFailure = true
        let providers = #"[{"id":"p-anthropic","provider":"anthropic","model":"claude-opus-5-6","keyHint":"abcde"}]"#
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES", "-chat.name", "Mario",
                               "-ai.providers", Self.hex(providers), "-ai.defaultProvider", "p-anthropic",
                               // The light run's pick stays in the defaults: start each run from the default.
                               "-chat.model", "<>", "-chat.effort", "medium", "-chat.menuModels", "{}",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25)
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    func testModelChipAndMenu() {
        app.buttons["Chat"].firstMatch.tap()
        let chip = app.buttons["chat-model"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the model chip under the field")
        if app.keyboards.firstMatch.exists { app.swipeDown() }
        XCTAssertEqual(chip.label, "Model: Claude Opus 5.6", "the chip names the saved default")
        shot("chat-composer")

        chip.tap()
        let sonnet = app.buttons["model-p-anthropic/claude-sonnet-5-6"].firstMatch
        XCTAssertTrue(sonnet.waitForExistence(timeout: 6), "the menu lists the engine's current models")
        XCTAssertTrue(app.buttons["model-p-anthropic/claude-haiku-5-5"].exists)
        XCTAssertTrue(app.buttons["model-apple/apple"].exists, "the on-device model")
        XCTAssertTrue(app.buttons["High effort"].exists, "the effort of the picked model")
        XCTAssertFalse(app.buttons["model-p-anthropic/claude-sonnet-5"].exists, "older models wait in Settings")
        shot("chat-model-menu")

        sonnet.tap()
        XCTAssertTrue(app.buttons["Model: Claude Sonnet 5.6"].waitForExistence(timeout: 4), "the pick moves to the chip")

        // Effort, then an older model shown from Settings.
        chip.tap()
        let high = app.buttons["High effort"]
        XCTAssertTrue(high.waitForExistence(timeout: 6))
        high.tap()
        XCTAssertTrue(high.isSelected, "the level is picked")
        app.buttons["model-manage"].tap()
        let older = app.switches["model-shown-p-anthropic/claude-sonnet-5"]
        XCTAssertTrue(app.buttons["model-default"].waitForExistence(timeout: 6), "Settings, AI opens on the models")
        for _ in 0..<4 where !(older.exists && older.isHittable) { app.swipeUp() }
        shot("chat-model-settings")
        older.tap()
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["model-p-anthropic/claude-sonnet-5"].waitForExistence(timeout: 6), "the sheet lists it now")
        shot("chat-model-shown")
    }
}
