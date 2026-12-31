import XCTest

/// The vault's organization (Notes home, All notes, folders in place,
/// types), with a screenshot of each for a review pass. The test writes
/// `$KORE_SHOTS/<tag>-<light|dark>.png`; set the simulator's appearance
/// before the run.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/OrganizationTests
///
/// The vault is bench/make-types-vault.py's. Nothing here writes to it.
final class OrganizationTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func tap(_ label: String, _ seconds: Double = 1.2) {
        let button = app.buttons[label].firstMatch
        if button.waitForExistence(timeout: 3) { button.tap() } else { app.staticTexts[label].firstMatch.tap() }
        p(seconds)
    }

    private func notesHome() {
        tap("Notes")
    }

    func testNotesHomeAndAllNotes() {
        notesHome()
        shot("v24-notes-home")
        tap("Edit")
        shot("v24-pins-edit")
        tap("Done")
        app.named("All notes").tap()
        p(1)
        shot("v24-all-notes")
        tap("View and filters")
        shot("v24-view")
        tap("Done")
        tap("Folders")
        // The arrow at a row's end opens the folder in place; the row goes to its page.
        let arrow = app.buttons["Open Input"].firstMatch
        XCTAssertTrue(arrow.waitForExistence(timeout: 3), "the arrow of a folder that holds others")
        arrow.tap()
        p(1)
        XCTAssertTrue(app.buttons["Close Input"].firstMatch.exists, "the folder didn't open in place")
        shot("v24-folders")
        tap("Types")
        shot("v24-types")
    }
}
