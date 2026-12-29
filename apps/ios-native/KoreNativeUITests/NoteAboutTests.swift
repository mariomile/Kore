import XCTest

/// About this note, from the note's ••• menu (Tauri's NoteAboutDrawer): the
/// header, the note's open tasks, its latest decision, the agents that
/// touched it this week with their reason, and "Ask about this note", which
/// opens Chat with the note attached. On the CI vault (ci/make-vault.py),
/// Project Atlas gets a Decisions section and a seeded ChatGPT run.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/NoteAboutTests
final class NoteAboutTests: XCTestCase {
    let app = XCUIApplication()
    private let atlas = "Projects/Project Atlas.md"
    private var original = ""

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private var atlasURL: URL { URL(fileURLWithPath: "\(vault)/\(atlas)") }

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(scheme).png"))
    }

    override func setUp() {
        original = (try? String(contentsOf: atlasURL, encoding: .utf8)) ?? ""
        try? (original + "\n## Decisions\n- Price per seat.\n- **Agencies first**, SMBs through [[Ada Lovelace|Ada's network]]. ^dec123\n").write(to: atlasURL, atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        try? original.write(to: atlasURL, atomically: true, encoding: .utf8)
    }

    private func launch() {
        let seed = NSTemporaryDirectory() + "about-seed-\(UUID().uuidString).json"
        let runs: [[String: Any]] = [
            ["path": atlas, "agent": "ChatGPT", "why": "Added the interviews you asked for", "minutesAgo": 25, "added": "- [ ] Interview five customers"],
        ]
        try? JSONSerialization.data(withJSONObject: runs).write(to: URL(fileURLWithPath: seed))
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreAgentInkSeed", seed, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        app.open(URL(string: "korenative://open?path=Projects/Project%20Atlas.md")!)
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 10))
    }

    private func openAbout() {
        app.buttons["Note actions"].firstMatch.tap()
        let row = app.buttons["About this note"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3), "About this note leads the note's menu")
        row.tap()
    }

    func testAboutShowsTasksDecisionAndAgents() {
        continueAfterFailure = false
        launch()
        openAbout()
        XCTAssertTrue(app.staticTexts["Latest decision"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Agencies first, SMBs through Ada's network."].firstMatch.exists, "the last decision, plain, without its block id")
        XCTAssertTrue(app.staticTexts["Write the pricing page"].firstMatch.exists, "the note's open tasks")
        XCTAssertTrue(app.staticTexts["Why: Added the interviews you asked for"].firstMatch.exists, "the agent run gives its reason")
        XCTAssertTrue(app.buttons["ask-about-note"].firstMatch.exists)
        Thread.sleep(forTimeInterval: 0.6)
        shot("note-about")
    }

    func testAskAboutThisNoteOpensChatWithTheNote() {
        continueAfterFailure = false
        launch()
        openAbout()
        let ask = app.buttons["ask-about-note"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 3))
        ask.tap()
        let chip = app.buttons.matching(identifier: "chat-scope").matching(NSPredicate(format: "label CONTAINS 'Project Atlas'")).firstMatch
        let opened = chip.waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 0.6)
        shot("note-about-ask")
        XCTAssertTrue(opened, "Chat opens with the note attached")
    }

    /// The bar's Chat, tapped on a note, is about that note;
    /// "All notes" in the picker takes it off, and from a page
    /// that is no note Chat is about them all.
    func testChatOpenedOnANoteIsAboutIt() {
        continueAfterFailure = false
        launch()
        let scope = app.buttons["chat-scope"].firstMatch
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        shot("chat-on-note")
        XCTAssertTrue(scope.label.contains("Project Atlas"), scope.label)
        scope.tap()
        let all = app.buttons["chat-focus-all"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        app.buttons["chat-focus-done"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "chat-scope").matching(NSPredicate(format: "label CONTAINS 'all notes'")).firstMatch.waitForExistence(timeout: 5), "the note is off")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(scope.waitForNonExistence(timeout: 5))
        app.buttons["Tasks"].firstMatch.tap()
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertTrue(scope.label.contains("all notes"), "from Tasks: \(scope.label)")
    }
}
