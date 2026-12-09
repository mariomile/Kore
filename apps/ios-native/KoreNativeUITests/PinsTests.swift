import XCTest

/// The Pinned card on the Notes home, its Add folder or type sheet, the
/// home search handing off to All notes, and Pin in a folder's actions
/// (bench/screenshots/v27-*). Pins write `.kore.json`, so run it on a copy
/// of bench/make-types-vault.py's vault.
///
///     KORE_VAULT=<copy> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/PinsTests
final class PinsTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.buttons["Notes"].firstMatch.tap()
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func tap(_ label: String, _ seconds: Double = 1.2) {
        let button = row(label)
        XCTAssertTrue(button.waitForExistence(timeout: 4), "no \(label)")
        button.tap()
        p(seconds)
    }

    /// A row's label carries its count ("Projects, 3 notes").
    private func row(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
    }

    func testPinnedEditAndPicker() {
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.exists)
        XCTAssertTrue(row("All notes").exists)
        shot("v27-notes-home")
        tap("Edit")
        XCTAssertTrue(app.buttons["Unpin Person"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Add folder or type"].firstMatch.exists)
        shot("v27-pinned-edit")
        tap("Add folder or type")
        XCTAssertTrue(app.staticTexts["Add to Pinned"].firstMatch.waitForExistence(timeout: 3))
        tap("Meeting", 0.8)
        shot("v27-pin-picker")
        tap("Done")
        XCTAssertTrue(app.buttons["Unpin Meeting"].firstMatch.waitForExistence(timeout: 3), "the picked type is pinned")
        tap("Unpin Meeting")
        XCTAssertFalse(app.buttons["Unpin Meeting"].firstMatch.exists)
        tap("Done")
    }

    func testSearchOpensAllNotesAndSwipesBack() {
        tap("Search notes", 1.5)
        let field = app.textFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3), "search is focused")
        app.typeText("Atlas")
        p(1)
        shot("v27-all-notes-search")
        app.typeText("\n")
        p(0.5)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        p(1.2)
        XCTAssertTrue(app.staticTexts["Pinned"].firstMatch.waitForExistence(timeout: 3), "swipe back lands on the home")
    }

    func testFolderActionsPin() {
        tap("Projects, 3 notes")
        tap("More", 0.8)
        tap("Folder actions")
        XCTAssertTrue(app.buttons["Unpin from Notes"].firstMatch.waitForExistence(timeout: 3))
        shot("v27-folder-pin")
        tap("Unpin from Notes")
        tap("Back")
        XCTAssertFalse(app.buttons["Projects, 3 notes"].firstMatch.exists, "unpinned from the home")
    }
}
