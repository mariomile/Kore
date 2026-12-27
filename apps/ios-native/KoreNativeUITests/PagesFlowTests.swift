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
            "Atlas brief.md": "# Atlas brief\n\nOne page.\n",
            "System/runs/2026-02.md": "# Runs\n\n## 2026-02-03T09:10:00Z codex edit\n- summary: Wrote the brief\n- write: Atlas brief.md | | One page.\n",
            "System/memory/episodes/2026/02/2026-02-03-0910-wrote-the-brief.md": "---\ntype: episode\nagent: codex\ndate: 2026-02-03\nstarted: 2026-02-03T09:10:00Z\nruns:\n  - \"2026-02-03T09:10:00Z codex edit\"\n---\n# Wrote the brief\n\nPut Atlas on one page.\n",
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

    /// Every step of the way in is a step of Back.
    func testANoteOpenedFromAMemorySessionComesBackToIt() {
        app.buttons["Notes"].firstMatch.tap()
        app.buttons["Memory"].firstMatch.tap()
        let session = button("Wrote the brief")
        XCTAssertTrue(session.waitForExistence(timeout: 8), "Memory lists the session")
        session.tap()
        XCTAssertTrue(app.navigationBars["Session"].waitForExistence(timeout: 6), "it opens")
        shot("pages-memory-session")
        let file = button("Atlas brief")
        XCTAssertTrue(file.waitForExistence(timeout: 6), "with the note it changed")
        file.tap()
        XCTAssertTrue(app.navigationBars["Session"].waitForNonExistence(timeout: 6), "the note opens")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Session"].waitForExistence(timeout: 6), "Back is the session")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Memory"].waitForExistence(timeout: 6), "then Memory")
    }

    func testSearchOpensAPageOverItsNotes() {
        search("memory")
        let row = found("Memory")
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
        let row = found("Sync")
        XCTAssertTrue(row.waitForExistence(timeout: 6), "search names the Settings page")
        XCTAssertTrue(row.label.contains("Settings"), "and says where it is: \(row.label)")
        shot("pages-search-settings")
        row.tap()
        XCTAssertTrue(app.navigationBars["Sync"].waitForExistence(timeout: 8), "and opens it")
        shot("pages-settings-sync")
        app.terminate()
        app.launch()
        search("chat")
        let chat = found("Chat")
        XCTAssertTrue(chat.waitForExistence(timeout: 6))
        chat.tap()
        // The tabs stay in the tree under a page that zooms in, so look for the chat itself.
        let composer = app.descendants(matching: .any)["chat-composer"].firstMatch
        let isOpen = composer.waitForExistence(timeout: 8)
        shot("pages-chat")
        XCTAssertTrue(isOpen && composer.isHittable, "the chat covers the tabs")
    }

    // MARK: Steps

    private func search(_ words: String) {
        app.open(URL(string: "korenative://search?q=\(words)")!)
        XCTAssertTrue(app.textFields["Search anything…"].firstMatch.waitForExistence(timeout: 15), "search opens")
    }

    /// A page in the card over the notes found.
    private func found(_ name: String) -> XCUIElement {
        app.otherElements["search-pages"].buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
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
