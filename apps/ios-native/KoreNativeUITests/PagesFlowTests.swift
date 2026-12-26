import XCTest

/// Every page can be reached from Notes and from search: Memory on the Notes
/// home of a vault that has one, and Kore's pages and its Settings pages over
/// the notes a search finds. It sets up a memory in the vault it is given.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/PagesFlowTests
final class PagesFlowTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUpWithError() throws {
        continueAfterFailure = false
        let vault = URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent")
        let files = [
            "AGENTS.md": "---\ncyber_brain: \"0.5\"\nowner: \"Ada\"\npaths:\n  system: System\n---\n\n# AGENTS.md\n",
            "System/identity/NOW.md": "# NOW\n\nShipping the Atlas onboarding.\n",
        ]
        for (path, text) in files {
            let file = vault.appendingPathComponent(path)
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        }
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15))
    }

    func testMemoryOpensFromTheNotesHome() {
        app.buttons["Notes"].firstMatch.tap()
        let row = app.buttons["Memory"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), "the Notes home has a Memory row")
        XCTAssertGreaterThan(row.frame.minY, button("Canvases").frame.minY, "under Canvases")
        shot("pages-notes-home")
        row.tap()
        XCTAssertTrue(app.navigationBars["Memory"].waitForExistence(timeout: 6), "it opens Memory")
        shot("pages-memory")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 6), "Back is the Notes home")
    }

    func testSearchOpensAPageOverItsNotes() {
        search("memory")
        let row = app.buttons["Memory"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), "search names the page")
        XCTAssertTrue(app.staticTexts["Pages"].firstMatch.exists)
        shot("pages-search")
        row.tap()
        XCTAssertTrue(app.navigationBars["Memory"].waitForExistence(timeout: 6), "and opens it")
        XCTAssertTrue(app.textFields["Search anything…"].waitForNonExistence(timeout: 6), "search is gone")
    }

    /// A Settings page and the chat show over the app, once search is gone.
    func testSearchOpensASettingsPageAndTheChat() {
        search("sync")
        let row = button("Sync")
        XCTAssertTrue(row.waitForExistence(timeout: 6), "search names the Settings page")
        XCTAssertTrue(row.label.contains("Settings"), "and says where it is: \(row.label)")
        shot("pages-search-settings")
        row.tap()
        XCTAssertTrue(app.navigationBars["Sync"].waitForExistence(timeout: 8), "and opens it")
        shot("pages-settings-sync")
        app.terminate()
        app.launch()
        search("chat")
        let chat = app.otherElements["search-pages"].buttons["Chat"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 6))
        chat.tap()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForNonExistence(timeout: 8), "the chat covers the tabs")
        shot("pages-chat")
    }

    // MARK: Steps

    private func search(_ words: String) {
        app.open(URL(string: "korenative://search?q=\(words)")!)
        XCTAssertTrue(app.textFields["Search anything…"].firstMatch.waitForExistence(timeout: 15), "search opens")
    }

    private func button(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func shot(_ tag: String) {
        Thread.sleep(forTimeInterval: 1)
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }
}
