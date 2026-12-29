import XCTest

/// Agent ink (docs/agent-attribution.md, the Kore Native part): runs an
/// agent wrote through Kore Cloud show as a "While you were away" card on
/// today and a quiet mark after the lines they wrote; a tap on it opens the bar
/// with Keep, Undo and Why.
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

    private func launch(today: String = "- [ ] Book the dentist", _ more: [[String: Any]] = []) {
        let seed = NSTemporaryDirectory() + "ink-seed-\(UUID().uuidString).json"
        let runs: [[String: Any]] = [
            ["path": todayPath, "agent": "Claude", "why": "Logged the dentist call from your inbox", "minutesAgo": 40, "added": today],
            ["path": "Projects/Project Atlas.md", "agent": "ChatGPT", "why": "Added the interviews you asked for", "minutesAgo": 25, "added": "- [ ] Interview five customers [[\(day(4))]]"],
        ]
        try? JSONSerialization.data(withJSONObject: runs + more).write(to: URL(fileURLWithPath: seed))
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreAgentInkSeed", seed, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
    }

    private var mark: XCUIElement { app.buttons["agent-ink-mark"].firstMatch }
    /// A button of the open mark's bar: the away card has a Keep and an Undo too.
    private func bar(_ name: String) -> XCUIElement { app.otherElements["agent-ink-bar"].firstMatch.buttons["ink-\(name)"].firstMatch }

    private func openMark() {
        mark.tap()
        XCTAssertTrue(bar("keep").waitForExistence(timeout: 3), "a tap on the mark opens its bar")
        p(0.6)
        barStandsClear()
    }

    /// The whole bar is above the tab bar, whose capsule goes 4 pt around its buttons.
    private func barStandsClear() {
        let bar = app.otherElements["agent-ink-bar"].firstMatch.frame, tabs = app.buttons["Chat"].firstMatch.frame
        XCTAssertGreaterThan(bar.height, 0, "the bar has a frame")
        XCTAssertLessThanOrEqual(bar.maxY, tabs.minY - 4, "the bar stands clear of the tab bar")
    }

    func testAwayCardAndMarkWhy() {
        continueAfterFailure = false
        launch()
        XCTAssertTrue(app.staticTexts["ChatGPT edited 1 note. Claude edited 1."].firstMatch.waitForExistence(timeout: 10), "the card sums the runs up per agent")
        XCTAssertTrue(mark.waitForExistence(timeout: 5), "the dentist line wears a mark")
        shot("agent-ink")
        openMark()
        XCTAssertTrue(app.staticTexts["agent-ink-who"].firstMatch.label.hasPrefix("Claude"), "the bar says who")
        shot("agent-ink-open")
        bar("why").tap()
        XCTAssertTrue(app.staticTexts["\u{201C}Logged the dentist call from your inbox\u{201D}"].firstMatch.waitForExistence(timeout: 2), "Why shows the reason")
        p(0.5)
        barStandsClear()
        shot("agent-ink-why")
        // A tap on the page around the lines puts the bar away.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(bar("why").waitForNonExistence(timeout: 2), "a tap on the page closes it")
        XCTAssertTrue(mark.exists, "and the mark stays")

        app.buttons["ink-see-changes"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 5), "See changes opens Activity")
        XCTAssertTrue(session("Added the interviews you asked for").waitForExistence(timeout: 5), "with what each agent did")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ink-keep"].firstMatch.waitForExistence(timeout: 5), "Back is today")
        p(0.8)

        // Keep on the card: the card and the marks go.
        app.buttons["ink-keep"].firstMatch.tap()
        p(1)
        XCTAssertFalse(mark.exists, "kept runs lose their marks")
        XCTAssertFalse(app.staticTexts["ChatGPT edited 1 note. Claude edited 1."].firstMatch.exists, "and the card")
        XCTAssertTrue(read(todayPath).contains("- [ ] Book the dentist"), "Keep changes no text")
    }

    /// Activity, from an agent's session to its Undo and Put back: the note
    /// loses the agent's line alone, then has it again in its place.
    func testASessionIsUndoneAndPutBackFromActivity() {
        continueAfterFailure = false
        let atlas = "Projects/Project Atlas.md", line = "- [ ] Interview five customers"
        XCTAssertTrue(read(atlas).contains(line))
        launch()
        app.buttons["Notes"].firstMatch.tap()
        let page = app.buttons["Activity"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "the Notes home has an Activity row")
        page.tap()
        let row = session("Added the interviews you asked for")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "a session goes by its reason")
        p(0.6)
        shot("activity")
        row.tap()
        XCTAssertTrue(app.navigationBars["Session"].waitForExistence(timeout: 5), "it opens")
        let undo = app.buttons["Undo session"].firstMatch, putBack = app.buttons["Put back"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(undo.frame.maxY, app.buttons["Chat"].firstMatch.frame.minY - 4, "Undo stands clear of the tab bar")
        p(0.6)
        shot("activity-session")

        undo.tap()
        XCTAssertTrue(putBack.waitForExistence(timeout: 5), "an undone session can be put back")
        let without = original[atlas, default: ""].components(separatedBy: "\n").filter { !$0.hasPrefix(line) }.joined(separator: "\n")
        XCTAssertEqual(read(atlas), without, "only the agent's line goes")
        shot("activity-undone")

        putBack.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "and undone again")
        XCTAssertEqual(read(atlas), original[atlas], "the line is back in its place")
    }

    /// A row of Activity, by its title.
    private func session(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'activity-session' AND label CONTAINS %@", title)).firstMatch
    }

    /// An agent that also changed a property, which the page does not show:
    /// the title stays clear, and the line it wrote has the only mark.
    func testAPropertyAnAgentWroteLeavesTheTitleClear() {
        continueAfterFailure = false
        launch([["path": "Projects/Project Atlas.md", "agent": "Claude", "why": "Tagged it as a project", "minutesAgo": 24, "added": "tags: [project]"]])
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        app.open(URL(string: "korenative://open?path=Projects/Project%20Atlas.md")!)
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 10), "Atlas opened")
        p(1)
        shot("agent-ink-property")
        let marks = app.buttons.matching(identifier: "agent-ink-mark").allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertEqual(marks.count, 1, "one mark, after the line it wrote")
    }

    /// A row an agent wrote far down a table taller than the screen: the mark
    /// is at the table's corner, and beside the row once that is out of sight.
    func testARowFarDownATallTableWearsItsMark() throws {
        continueAfterFailure = false
        let row = "| Bed 50 | 300 | South wall |"
        let rows = (1...80).map { $0 == 50 ? row : "| Bed \($0) | \($0 * 6) | North wall |" }
        try openBeds("| Bed | Seedlings | Place |\n|---|---|---|\n" + rows.joined(separator: "\n"), added: row)
        let frames = app.buttons.matching(identifier: "agent-ink-mark").allElementsBoundByIndex.map { "\($0.frame) hittable \($0.isHittable)" }
        XCTAssertNotNil(seen, "the table's corner wears the agent's mark: \(frames)")
        shot("agent-ink-tall-table-top")
        for _ in 0..<2 { drag(-0.3 * height) }
        for _ in 0..<20 where seen == nil { drag(-0.3 * height) }
        // Low on the screen, where the bar comes.
        drag(height - 130 - (try XCTUnwrap(seen, "the row wears the agent's mark on the screen").frame.midY))
        shot("agent-ink-tall-table")
        try openLowMark()
        XCTAssertGreaterThan(try XCTUnwrap(seen).frame.minY, barTop - 120, "and the page moved no more than it had to")
        XCTAssertTrue(app.staticTexts["agent-ink-who"].firstMatch.label.hasPrefix("ChatGPT"), "the bar says who")
        shot("agent-ink-tall-table-open")
    }

    /// The note's last line, with nothing under it to scroll: the page makes
    /// room for the bar, for its reason too, and takes it back with it.
    func testTheBarLeavesTheLastLineOfANoteInSight() throws {
        continueAfterFailure = false
        let line = "Water the last bed at dusk."
        try openBeds((1...40).map { "Bed \($0) is dug.\n\n" }.joined() + line, added: line)
        for _ in 0..<20 where seen == nil { drag(-0.3 * height) }
        for _ in 0..<2 { drag(-0.3 * height) }
        let rest = try XCTUnwrap(seen, "the last line wears the agent's mark").frame.midY
        drag(height - 130 - rest)
        try openLowMark()
        bar("why").tap()
        p(0.8)
        XCTAssertLessThan(try XCTUnwrap(seen).frame.maxY, barTop, "nor does its reason cover the line")
        shot("agent-ink-last-line-why")
        try XCTUnwrap(seen).tap()
        XCTAssertTrue(bar("why").waitForNonExistence(timeout: 2), "a tap on the mark closes it")
        drag(-0.3 * height)
        XCTAssertEqual(try XCTUnwrap(seen).frame.midY, rest, accuracy: 2, "the page ends where it did")
    }

    // MARK: Marks far down a note

    private var height: CGFloat { app.windows.firstMatch.frame.height }
    private var barTop: CGFloat { app.otherElements["agent-ink-bar"].firstMatch.frame.minY }

    /// The mark on the page. Its middle: at the page's edge, the mark's room
    /// goes a point past it. The day behind has a mark too.
    private var seen: XCUIElement? {
        let page = 160...(height - 110)
        return app.buttons.matching(identifier: "agent-ink-mark").allElementsBoundByIndex.first { page.contains($0.frame.midY) && $0.isHittable }
    }

    /// Opens a note "Garden beds" with a line in it by ChatGPT.
    private func openBeds(_ text: String, added: String) throws {
        let path = "Projects/Garden beds.md", file = URL(fileURLWithPath: "\(vault)/\(path)")
        try "# Garden beds\n\n\(text)\n".write(to: file, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        launch([["path": path, "agent": "ChatGPT", "why": "Moved a bed to the south wall", "minutesAgo": 20, "added": added]])
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        app.open(URL(string: "korenative://open?path=Projects/Garden%20beds.md")!)
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.waitForExistence(timeout: 10), "the note opened")
        p(1)
    }

    /// Moves the page by `distance`, down where positive, and leaves it still.
    private func drag(_ distance: CGFloat) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: distance > 0 ? 0.25 : 0.7))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .slow, thenHoldForDuration: 0.2)
        p(0.6)
    }

    /// Taps a mark that stands where the bar comes, and finds it over the bar.
    private func openLowMark() throws {
        let low = try XCTUnwrap(seen, "the mark stands low on the screen"), stood = low.frame.maxY
        low.tap()
        XCTAssertTrue(bar("keep").waitForExistence(timeout: 3), "a tap on it opens its bar")
        p(0.8)
        XCTAssertGreaterThan(stood, barTop, "the line stood where the bar comes")
        XCTAssertLessThan(try XCTUnwrap(seen).frame.maxY, barTop, "the bar leaves it in sight")
    }

    func testUndoOnTheMarkTakesTheLineOut() {
        continueAfterFailure = false
        launch()
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        openMark()
        bar("undo").tap()
        p(1.5)
        XCTAssertFalse(read(todayPath).contains("Book the dentist"), "Undo put back the text from before the run: \(read(todayPath))")
        XCTAssertTrue(read(todayPath).contains("- [ ] Send the Atlas brief to the team"), "the owner's lines stay")
        XCTAssertTrue(app.staticTexts["ChatGPT edited 1 note."].firstMatch.waitForExistence(timeout: 3), "the card now names the run left")
        XCTAssertFalse(mark.exists, "no mark left on today")
        shot("agent-ink-undone")
    }

    /// The agent's line reworded and one added under it since: Undo takes
    /// neither, puts the rest back, and says how many lines stayed.
    func testUndoKeepsWhatTheOwnerWroteSinceAndSaysSo() throws {
        continueAfterFailure = false
        // Two lines of Claude's, so one is still its own once the other is reworded.
        let file = "\(vault)/\(todayPath)", wrote = "- [ ] Book the dentist\n- [ ] Confirm the date"
        try read(todayPath).replacingOccurrences(of: "- [ ] Book the dentist", with: wrote).write(toFile: file, atomically: true, encoding: .utf8)
        launch(today: wrote)
        XCTAssertTrue(mark.waitForExistence(timeout: 10))
        try read(todayPath).replacingOccurrences(of: "- [ ] Book the dentist", with: "- [ ] Book the dentist for Ada\n- [ ] Ask about Friday")
            .write(toFile: file, atomically: true, encoding: .utf8)
        p(2)
        openMark()
        bar("undo").tap()
        XCTAssertTrue(app.staticTexts["Undone. 2 lines you changed stayed."].firstMatch.waitForExistence(timeout: 3), "the toast counts them")
        shot("agent-ink-undo-kept")
        p(1)
        XCTAssertTrue(read(todayPath).contains("- [ ] Book the dentist for Ada\n- [ ] Ask about Friday"), read(todayPath))
        XCTAssertFalse(read(todayPath).contains("Confirm the date"), "its own line goes")
        XCTAssertTrue(read(todayPath).contains("- [ ] Send the Atlas brief to the team"), "the other lines stay")
    }
}
