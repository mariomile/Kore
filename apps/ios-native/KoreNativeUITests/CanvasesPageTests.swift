import XCTest

/// Tauri's Canvases page (#957) on the iPhone: each board as a card with
/// its preview, archived boards behind a collapsed pill, a card opens its
/// board. The vault needs Active/Launch plan.canvas, Maps/Research map.canvas
/// and Archive/Old roadmap.canvas.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/CanvasesPageTests
final class CanvasesPageTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    func testCanvasesPageListsBoardsAndArchive() {
        app.buttons["Notes"].firstMatch.tap()
        p(1)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Canvases")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 4), "the Notes home has a Canvases row")
        row.tap()

        let research = app.buttons["Research map"].firstMatch
        XCTAssertTrue(research.waitForExistence(timeout: 6), "a board shows as a card")
        XCTAssertEqual(research.value as? String, "Maps", "the card names its folder")
        XCTAssertTrue(app.buttons["Launch plan"].exists)
        XCTAssertFalse(app.buttons["Old roadmap"].exists, "archived boards start collapsed")
        p(1)
        shot("v313-canvases")

        app.buttons["canvases-archived"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Old roadmap"].firstMatch.waitForExistence(timeout: 3), "the Archived pill opens")
        p(0.6)
        shot("v313-canvases-archived")

        research.tap()
        XCTAssertTrue(app.staticTexts["Onboarding"].firstMatch.waitForExistence(timeout: 6), "a card opens its board")
    }
}
