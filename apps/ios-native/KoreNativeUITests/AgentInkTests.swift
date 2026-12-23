import XCTest

/// Agent ink (docs/agent-attribution.md, the Kore Native part): runs an
/// agent wrote through Kore Cloud show as a "While you were away" card on
/// today and a mark under the lines they wrote, with Keep, Undo and Why.
/// The runs are seeded (`-KoreAgentInkSeed`, Debug builds) on the CI vault
/// (ci/make-vault.py): Claude added "Book the dentist" to today, ChatGPT
/// added an interview task to Project Atlas.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/AgentInkTests
final class AgentInkTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// The date `days` from today, as ci/make-vault.py writes it.
    private func day(_ days: Double) -> String {
        Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now + days * 86_400)
    }

    private var todayPath: String { "daily/\(day(0)).md" }

    private func read(_ path: String) -> String { (try? String(contentsOfFile: "\(vault)/\(path)", encoding: .utf8)) ?? "" }

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(scheme).png"))
    }

    /// The notes the seeded agents wrote, put back after each test: Undo and
    /// the owner's own lines change them on disk.
    private var original: [String: String] = [:]

    override func setUp() {
        original = Dictionary(uniqueKeysWithValues: [todayPath, "Projects/Project Atlas.md"].map { ($0, read($0)) })
    }

    override func tearDown() {
        app.terminate()
        for (path, text) in original { try? text.write(toFile: "\(vault)/\(path)", atomically: true, encoding: .utf8) }
    }

    private func launch(_ more: [[String: Any]] = []) {
        let seed = NSTemporaryDirectory() + "ink-seed-\(UUID().uuidString).json"
        let runs: [[String: Any]] = [
            ["path": todayPath, "agent": "Claude", "why": "Logged the dentist call from your inbox", "minutesAgo": 40, "added": "- [ ] Book the dentist"],
            ["path": "Projects/Project Atlas.md", "agent": "ChatGPT", "why": "Added the interviews you asked for", "minutesAgo": 25, "added": "- [ ] Interview five customers [[\(day(4))]]"],
        ]
        try? JSONSerialization.data(withJSONObject: runs + more).write(to: URL(fileURLWithPath: seed))
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreAgentInkSeed", seed, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
    }

    func testAwayCardAndMarkWhy() {
        continueAfterFailure = false
        launch()
        let card = app.otherElements["agent-away-card"].firstMatch
        XCTAssertTrue(app.staticTexts["ChatGPT edited 1 note. Claude edited 1 note."].firstMatch.waitForExistence(timeout: 10), "the card sums the runs up per agent")
        _ = card
        let mark = app.otherElements["agent-ink-mark"].firstMatch
        XCTAssertTrue(app.buttons["ink-why"].firstMatch.waitForExistence(timeout: 5), "the dentist line wears a mark with Why")
        _ = mark
        shot("agent-ink")
        app.buttons["ink-why"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["\u{201C}Logged the dentist call from your inbox\u{201D}"].firstMatch.waitForExistence(timeout: 2), "Why shows the reason")
        p(0.5)
        shot("agent-ink-why")

        app.buttons["ink-see-changes"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Project Atlas"].firstMatch.waitForExistence(timeout: 3), "See changes lists the notes")
        shot("agent-ink-changes")
        app.buttons["Done"].firstMatch.tap()
        p(0.8)

        // Keep on the card: the card and the marks go.
        app.buttons["ink-keep"].firstMatch.tap()
        p(1)
        XCTAssertFalse(app.buttons["ink-why"].firstMatch.exists, "kept runs lose their marks")
        XCTAssertFalse(app.staticTexts["ChatGPT edited 1 note. Claude edited 1 note."].firstMatch.exists, "and the card")
        XCTAssertTrue(read(todayPath).contains("- [ ] Book the dentist"), "Keep changes no text")
    }

    /// An agent that also changed a property, which the page does not show:
    /// the title stays clear, and the line it wrote has the only mark.
    func testAPropertyAnAgentWroteLeavesTheTitleClear() {
        continueAfterFailure = false
        launch([["path": "Projects/Project Atlas.md", "agent": "Claude", "why": "Tagged it as a project", "minutesAgo": 24, "added": "tags: [project]"]])
        XCTAssertTrue(app.buttons["ink-why"].firstMatch.waitForExistence(timeout: 10))
        app.open(URL(string: "korenative://open?path=Projects/Project%20Atlas.md")!)
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 10), "Atlas opened")
        p(1)
        shot("agent-ink-property")
        let marks = app.buttons.matching(identifier: "ink-why").allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertEqual(marks.count, 1, "one mark, under the line it wrote")
    }

    func testUndoOnTheMarkTakesTheLineOut() {
        continueAfterFailure = false
        launch()
        XCTAssertTrue(app.buttons["ink-why"].firstMatch.waitForExistence(timeout: 10))
        // The mark's Undo (the card offers Undo only for a single run).
        app.buttons["ink-undo"].firstMatch.tap()
        p(1.5)
        XCTAssertFalse(read(todayPath).contains("Book the dentist"), "Undo put back the text from before the run: \(read(todayPath))")
        XCTAssertTrue(read(todayPath).contains("- [ ] Send the Atlas brief to the team"), "the owner's lines stay")
        XCTAssertTrue(app.staticTexts["ChatGPT edited 1 note."].firstMatch.waitForExistence(timeout: 3), "the card now names the run left")
        XCTAssertFalse(app.buttons["ink-why"].firstMatch.exists, "no mark left on today")
        shot("agent-ink-undone")
    }

    /// The agent's line reworded and one added under it since: Undo takes
    /// neither, puts the rest back, and says how many lines stayed.
    func testUndoKeepsWhatTheOwnerWroteSinceAndSaysSo() throws {
        continueAfterFailure = false
        launch()
        XCTAssertTrue(app.buttons["ink-undo"].firstMatch.waitForExistence(timeout: 10))
        let before = read(todayPath)
        try before.replacingOccurrences(of: "- [ ] Book the dentist", with: "- [ ] Book the dentist for Ada\n- [ ] Ask about Friday")
            .write(toFile: "\(vault)/\(todayPath)", atomically: true, encoding: .utf8)
        app.buttons["ink-undo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Undone. 2 lines you changed stayed."].firstMatch.waitForExistence(timeout: 3), "the toast counts them")
        shot("agent-ink-undo-kept")
        p(1)
        XCTAssertTrue(read(todayPath).contains("- [ ] Book the dentist for Ada\n- [ ] Ask about Friday"), read(todayPath))
        XCTAssertTrue(read(todayPath).contains("- [ ] Send the Atlas brief to the team"), "the other lines stay")
    }
}
