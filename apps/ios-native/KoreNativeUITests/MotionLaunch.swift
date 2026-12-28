import XCTest

extension MotionCheck {
    /// Opens the app on the test vault with the probe on, and lets it rest.
    static func launch(_ app: XCUIApplication = XCUIApplication(), extra: [String] = []) -> XCUIApplication {
        let vault = ProcessInfo.processInfo.environment["KORE_VAULT"] ?? "/nonexistent"
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO"] + arguments + extra
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10), "the tab bar")
        Thread.sleep(forTimeInterval: 1.5)
        return app
    }
}
