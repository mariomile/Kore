import XCTest

/// New note in any folder: the capture sheet's folder pill opens the same
/// folder pages as the share sheet. Run on a vault copy that holds
/// `Input/Videos` and `Input/Clippings` (it writes a new note there).
final class FolderPagesTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func openFolders(titled title: String) {
        app.buttons["New"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["capture-field"].firstMatch.waitForExistence(timeout: 4))
        app.typeText(title)
        app.buttons["capture-note"].tap()
        XCTAssertTrue(app.buttons["capture-folder"].waitForExistence(timeout: 3), "a note says where it goes")
        shot("capture-note-folder")
        app.buttons["capture-folder"].tap()
        XCTAssertTrue(app.buttons["folder-Input"].waitForExistence(timeout: 6), "the vault's folders")
    }

    func testDoneOnALevelReturnsToTheSheetAndTheNoteGoesThere() {
        openFolders(titled: "Folder pages check")
        shot("folder-page")
        app.buttons["Open Input"].tap()
        XCTAssertTrue(app.buttons["folder-Input/Videos"].waitForExistence(timeout: 3), "Input's own folders")
        app.buttons["folder-Input/Videos"].tap()
        XCTAssertTrue(app.buttons["folder-Input/Videos"].isSelected)
        shot("folder-level")
        app.buttons["folder-done"].tap()
        XCTAssertTrue(app.buttons["capture-folder"].waitForExistence(timeout: 3), "one Done leaves every level")
        XCTAssertTrue(app.buttons["capture-folder"].label.contains("Videos"))
        app.buttons["capture-send"].tap()
        XCTAssertTrue(app.staticTexts["Folder pages check"].firstMatch.waitForExistence(timeout: 5))
        let note = (env["KORE_VAULT"] ?? "/nonexistent") + "/Input/Videos/Folder pages check.md"
        XCTAssertTrue(FileManager.default.fileExists(atPath: note), "the note is in the folder picked")
    }

    func testSearchFindsAFolderAtAnyDepth() {
        openFolders(titled: "Folder search check")
        app.textFields["folder-search"].firstMatch.tap()
        app.typeText("clip")
        XCTAssertTrue(app.buttons["folder-Input/Clippings"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["folder-Input"].exists, "only folders that match")
        shot("folder-search")
    }
}
