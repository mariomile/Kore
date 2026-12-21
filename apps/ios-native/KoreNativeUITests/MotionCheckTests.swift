import XCTest

/// The animation check on the real app: it reads a real motion, and it goes
/// red when a frame is lost.
final class MotionCheckTests: XCTestCase {
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let vault = ProcessInfo.processInfo.environment["KORE_VAULT"] ?? "/nonexistent"
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO"] + MotionCheck.arguments + extra
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10), "the tab bar")
        Thread.sleep(forTimeInterval: 1.5)
        return app
    }

    func testALostFrameFailsWithTheAnimationsName() {
        let app = launch(["-KoreMotionProbeStall", "60"])
        let options = XCTExpectedFailure.Options()
        options.isStrict = true
        options.issueMatcher = { $0.compactDescription.contains("Tab press") && $0.compactDescription.contains("frames lost") }
        let daily = app.buttons["Daily"].firstMatch
        XCTExpectFailure("60 ms of work on the main thread while the tab settles", options: options) {
            assertSmooth("Tab press") { daily.tap() }
        }
    }

    func testARestingScreenLosesNothing() {
        let app = launch()
        // The tab already open: the press alone, no page to build.
        let daily = app.buttons["Daily"].firstMatch
        assertSmooth("Press on the open tab") { daily.tap() }
    }
}
