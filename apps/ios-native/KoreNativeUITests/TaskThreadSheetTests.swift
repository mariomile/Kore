import XCTest

/// Tasks shared with agents: whose they are, and what the user does with one
/// from its sheet. Every step is checked in the note's file.
final class TaskThreadSheetTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { (env["KORE_VAULT"] ?? NSTemporaryDirectory() + "tasks") + "-shared-tasks" }
    private let note = "Projects/Atlas.md"

    override func setUp() {
        continueAfterFailure = false
        let today = Date().formatted(.iso8601.year().month().day())
        try? FileManager.default.removeItem(atPath: vault)
        write(note, """
        # Atlas

        - [?] Send the proposal to Lume @ada [[\(today)]] #approve ^t7k2m9
            - Three plans, yearly price first. See [[Price list]]
            - Then: send it from the shared inbox
            - 2026-12-22 18:40Z, ada: The draft is ready, 12% off on the yearly plan
        - [?] Close the old workspace @grace [[\(today)]] #approve ^c3x8p1
            - 2026-12-22 17:05Z, grace: Everything is exported
        - [/] Compare three suppliers @linus [[\(today)]] ^q5n4d2
            - 2026-12-22 16:30Z, linus: Two quotes in, waiting for the third
        - [ ] Check the invoices @ada [[\(today)]] ^i1a1a1
        - [ ] Tag the interviews @ada [[\(today)]] ^i2b2b2
        - [ ] Update the changelog @grace [[\(today)]] ^i3c3c3
        - [ ] Call the bank [[\(today)]]
        - [ ] A line of an old checklist
        """)
        write("Price list.md", "# Price list\n\nThree plans.\n")
        launch(["-kore.tasks.person", ""])
    }

    /// A setting among the arguments stays as launched, whatever is tapped.
    private func launch(_ pinned: [String] = []) {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-kore.tasks.view", "today", "-appearance.theme", env["KORE_SCHEME"] ?? "light"] + pinned
        app.launch()
        app.buttons["Tasks"].firstMatch.tap()
        XCTAssertTrue(row("Send the proposal to Lume").waitForExistence(timeout: 15))
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: vault) }

    private func write(_ path: String, _ text: String) {
        let file = URL(fileURLWithPath: vault + "/" + path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func row(_ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    private func shot(_ name: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/shared-tasks-\(name)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func waitForNote(_ what: String, _ condition: @escaping (String) -> Bool) {
        let read = { (try? String(contentsOfFile: self.vault + "/" + self.note, encoding: .utf8)) ?? "" }
        let met = expectation(for: NSPredicate { _, _ in condition(read()) }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [met], timeout: 8), .completed, "\(what):\n\(read())")
    }

    private func open(_ words: String) {
        row(words).tap()
        XCTAssertTrue(line.waitForExistence(timeout: 5), "the task opens on its thread")
    }

    private var line: XCUIElement { app.descendants(matching: .any).matching(identifier: "task-line").firstMatch }

    private func say(_ words: String) {
        line.tap()
        line.typeText(words)
        app.buttons["Send"].firstMatch.tap()
    }

    func testTodayShowsWhoHasWhat() {
        XCTAssertTrue(app.staticTexts["To approve"].firstMatch.exists)
        XCTAssertTrue(row("Compare three suppliers").label.contains("Linus"), "a row names who has the task")
        XCTAssertFalse(row("Check the invoices").exists, "what no agent started stays folded")
        XCTAssertFalse(row("A line of an old checklist").exists, "a bare checkbox stays in its note")
        shot("today")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH '3 not started'")).firstMatch.tap()
        XCTAssertTrue(row("Check the invoices").waitForExistence(timeout: 3))
    }

    func testFilterShowsOnePersonsTasks() {
        launch()
        choose("Linus, 1", shot: "filters")
        XCTAssertTrue(row("Send the proposal to Lume").waitForNonExistence(timeout: 3), "only Linus's tasks are left")
        XCTAssertTrue(row("Compare three suppliers").exists)
        choose("Everyone, 7")
        XCTAssertTrue(row("Send the proposal to Lume").waitForExistence(timeout: 3), "everyone's tasks are back")
    }

    private func choose(_ person: String, shot name: String? = nil) {
        app.buttons["Task filters"].firstMatch.tap()
        XCTAssertTrue(app.buttons[person].firstMatch.waitForExistence(timeout: 3))
        if let name { shot(name) }
        app.buttons[person].firstMatch.tap()
        app.buttons["Close"].firstMatch.tap()
    }

    func testApproveHandsBackTheLastStepAndUndoes() {
        open("Send the proposal to Lume")
        XCTAssertTrue(app.buttons["Price list"].firstMatch.waitForExistence(timeout: 3), "the linked note is one tap away")
        shot("waiting")
        app.buttons["Approve"].firstMatch.tap()
        waitForNote("the agent has it back for its last step") { $0.contains("- [/] Send the proposal to Lume") && $0.contains("Approved") }
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 3))
        shot("approved")
        app.buttons["Undo"].firstMatch.tap()
        waitForNote("undo waits for an ok again") { $0.contains("- [?] Send the proposal") }
        XCTAssertTrue(row("Close the old workspace").waitForExistence(timeout: 5))
        open("Close the old workspace")
        app.buttons["Approve"].firstMatch.tap()
        waitForNote("finished work is closed") { $0.contains("- [x] Close the old workspace") }
    }

    func testCommentSendBackAndHandOver() {
        open("Compare three suppliers")
        say("Ask for delivery times too")
        waitForNote("the comment is under its task") { $0.contains("Ask for delivery times too") && $0.contains("- [/] Compare three suppliers") }
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hand over'")).firstMatch.tap()
        app.buttons["Grace"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Grace will see this when it next checks its tasks."].waitForExistence(timeout: 5), "handing over starts nobody, and says so")
        shot("hand-over")
        say("Linus is away")
        waitForNote("Grace has it") { $0.contains("- [ ] Compare three suppliers @grace") && $0.contains("Linus is away") }

        open("Send the proposal to Lume")
        app.buttons["Send back"].firstMatch.tap()
        say("Put the monthly price first")
        waitForNote("the agent works on it again") { $0.contains("- [/] Send the proposal") && $0.contains("Put the monthly price first") }
    }
}
