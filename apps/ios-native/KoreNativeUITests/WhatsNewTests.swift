import XCTest

/// What's new (Tauri #918): after an update a toast names the headline
/// change and opens the release list with "New in this update" first;
/// Settings, About Kore has the same list.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/WhatsNewTests
final class WhatsNewTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(scheme).png"))
    }

    func testUpdateToastOpensWhatsNewOnTheNewReleases() {
        continueAfterFailure = false
        // The last launch ran 0.0.1: this one is an update.
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreAnnounceUpdate", "-kore.whatsNew.lastSeenVersion", "0.0.1", "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        let open = app.buttons["update-toast-whats-new"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the update toast shows")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Kore updated to'")).firstMatch.exists)
        shot("whats-new-toast")
        open.tap()
        XCTAssertTrue(app.staticTexts["New in this update"].firstMatch.waitForExistence(timeout: 3), "the releases since lead")
        XCTAssertTrue(app.staticTexts["Installed"].firstMatch.exists, "the running version is marked")
        XCTAssertTrue(app.staticTexts["Fixed"].firstMatch.exists, "changes are grouped")
        Thread.sleep(forTimeInterval: 0.6)
        shot("whats-new-sheet")
    }
}
