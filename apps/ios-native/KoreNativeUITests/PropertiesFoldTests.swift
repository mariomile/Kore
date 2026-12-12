import XCTest

/// Tauri's phone folds a typed note's properties (note-field-summary.tsx,
/// pair 03-note-typed): one line of pills and a chevron that opens the
/// full panel. Run on bench/make-types-vault.py's vault (Atlas is a project).
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/PropertiesFoldTests
final class PropertiesFoldTests: XCTestCase {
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

    func testPropertiesStartFoldedAndOpen() {
        app.open(URL(string: "korenative://open?path=Active/Projects/Atlas/Atlas.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }

        let summary = app.buttons["properties-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 6), "a typed note opens with its properties folded")
        XCTAssertTrue((summary.value as? String ?? "").contains("Project"), "the folded line names the type")
        XCTAssertFalse(app.buttons["add-property"].exists, "the panel stays closed")
        p(0.6)
        shot("v313-properties-folded")

        summary.tap()
        XCTAssertTrue(app.buttons["add-property"].firstMatch.waitForExistence(timeout: 3), "the chevron opens the panel")
        XCTAssertFalse(app.buttons["properties-summary"].exists)
        p(0.6)
        shot("v313-properties-open")

        app.buttons["properties-fold"].firstMatch.tap()
        XCTAssertTrue(app.buttons["properties-summary"].firstMatch.waitForExistence(timeout: 3), "the panel folds back")
        XCTAssertFalse(app.buttons["add-property"].exists)
    }
}
