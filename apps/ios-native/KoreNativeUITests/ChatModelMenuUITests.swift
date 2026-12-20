import XCTest

/// The composer's model chip and its menu on the real app: the chip shows the
/// engine's logo and the model's short name, the menu lists each engine's
/// current models with what they are for, the on-device model and "Other
/// models", and a pick changes the chip. One Anthropic entry is saved through
/// the launch arguments (no key: nothing is sent), and the demo engine
/// answers, so no request leaves the simulator.
final class ChatModelMenuUITests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private static func hex(_ json: String) -> String { "<" + json.utf8.map { String(format: "%02x", $0) }.joined() + ">" }

    override func setUp() {
        continueAfterFailure = true
        let providers = #"[{"id":"p-anthropic","provider":"anthropic","model":"claude-opus-5-5","keyHint":"abcde"}]"#
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES", "-chat.name", "Mario",
                               "-ai.providers", Self.hex(providers), "-ai.defaultProvider", "p-anthropic",
                               // The light run's pick stays in the defaults: start each run from the default.
                               "-chat.model", "<>",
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
        XCTAssertEqual(chip.label, "Model: Claude Opus 5.5", "the chip names the saved default")
        shot("chat-composer")

        chip.tap()
        let sonnet = app.buttons["model-p-anthropic/claude-sonnet-5-5"].firstMatch
        XCTAssertTrue(sonnet.waitForExistence(timeout: 6), "the menu lists the engine's current models")
        XCTAssertTrue(app.buttons["model-p-anthropic/claude-haiku-5-5"].exists)
        XCTAssertTrue(app.buttons["model-apple/apple"].exists, "the on-device model")
        XCTAssertTrue(app.buttons["model-others"].exists, "Other models")
        XCTAssertFalse(app.buttons["model-p-anthropic/claude-sonnet-5"].exists, "older models wait behind Other models")
        shot("chat-model-menu")

        sonnet.tap()
        XCTAssertTrue(app.buttons["Model: Claude Sonnet 5.5"].waitForExistence(timeout: 4), "the pick moves to the chip")

        // Other models opens the full picker, where the older ones are.
        chip.tap()
        let others = app.buttons["model-others"].firstMatch
        XCTAssertTrue(others.waitForExistence(timeout: 6))
        others.tap()
        XCTAssertTrue(app.buttons["model-p-anthropic/claude-sonnet-5"].waitForExistence(timeout: 6), "the full picker")
        shot("chat-model-all")
    }
}
