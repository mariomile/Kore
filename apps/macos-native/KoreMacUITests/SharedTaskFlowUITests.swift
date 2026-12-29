import XCTest

/// Tasks shared with agents: whose they are, and what the user does with one
/// opened on the page. Every step is checked in the note's file.
final class SharedTaskFlowUITests: KoreFlowTestCase {
    /// The flow that changes the tasks has a vault of its own.
    private static let changed = "KORE_UITEST_SHARED_TASKS_CHANGED_VAULT"

    private func open(_ vault: String = "KORE_UITEST_SHARED_TASKS_VAULT", dark: Bool = false) -> XCUIApplication {
        let app = launch(["-kore.mac.tasksView", "today", "-kore.mac.theme", dark ? "dark" : "light"], vault: vault)
        menu(app, "Tasks")
        XCTAssertTrue(words(app, "Send the proposal to Lume").waitForExistence(timeout: 30), "Today lists what waits for an ok")
        return app
    }

    private func words(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH %@ OR label BEGINSWITH %@", text, text)).firstMatch
    }

    private func waitForNote(_ what: String, _ check: (String) -> Bool) {
        let note = URL(fileURLWithPath: ProcessInfo.processInfo.environment[Self.changed] ?? "").appendingPathComponent("Projects/Atlas.md")
        let end = Date().addingTimeInterval(15)
        var text = ""
        repeat {
            text = (try? String(contentsOf: note, encoding: .utf8)) ?? ""
            if check(text) { return }
            usleep(300_000)
        } while Date() < end
        XCTFail("\(what):\n\(text)")
    }

    private func say(_ app: XCUIApplication, _ text: String) {
        let line = app.textFields["tasks.line"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10), "the opened task takes a line")
        line.click()
        line.typeText(text + "\r")
    }

    private func press(_ app: XCUIApplication, _ title: String) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), title)
        button.click()
    }

    /// Picks whose tasks the page shows; a row reads "Linus, 1". The choice is
    /// kept, so it can't be among the launch arguments, which would win over it.
    private func choose(_ app: XCUIApplication, _ person: String, shot name: String? = nil) {
        element(app, "tasks.person").click()
        let row = app.descendants(matching: .any).matching(identifier: "picker.row").matching(NSPredicate(format: "label CONTAINS %@", person)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(person) can be chosen")
        sleep(1)
        if let name { shot(app, name) }
        row.click()
    }

    func testTodayShowsWhoHasWhat() {
        for dark in [false, true] {
            let app = open(dark: dark), look = dark ? "dark" : "light"
            XCTAssertTrue(element(app, "tasks.group.approve").exists, "what waits for an ok has a group of its own")
            XCTAssertFalse(words(app, "Check the invoices").exists, "what no agent started stays folded")
            XCTAssertFalse(words(app, "A line of an old checklist").exists, "a bare checkbox stays in its note")
            shot(app, "shared-tasks-today-\(look)")
            words(app, "Send the proposal to Lume").click()
            XCTAssertTrue(element(app, "tasks.line").waitForExistence(timeout: 10), "it opens on what was said")
            sleep(1)
            shot(app, "shared-tasks-open-\(look)")
            app.typeKey(.escape, modifierFlags: [])
            element(app, "tasks.fold").click()
            XCTAssertTrue(words(app, "Check the invoices").waitForExistence(timeout: 5))
            choose(app, "Linus", shot: "shared-tasks-people-\(look)")
            XCTAssertTrue(words(app, "Send the proposal to Lume").waitForNonExistence(timeout: 5), "only Linus's tasks are left")
            XCTAssertTrue(words(app, "Compare three suppliers").exists)
            choose(app, "Everyone")
            XCTAssertTrue(words(app, "Send the proposal to Lume").waitForExistence(timeout: 5), "everyone's tasks are back")
            app.terminate()
        }
    }

    /// Down selects, Space opens, ⌘Return approves: the agent gets it back for
    /// its last step, Undo asks again. Then it is sent back with a reason, and
    /// another agent's task takes a comment and changes hands.
    func testATaskIsApprovedSentBackAndHandedOver() {
        let app = open(Self.changed)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(element(app, "tasks.line").waitForExistence(timeout: 10), "Space opens the selected task")
        app.typeKey(.return, modifierFlags: .command)
        waitForNote("the agent has it back for its last step") { $0.contains("- [/] Send the proposal to Lume") && $0.contains("Approved") }
        let undo = element(app, "notice.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "the notice offers Undo")
        undo.click()
        waitForNote("undone, it waits for an ok again") { $0.contains("- [?] Send the proposal") && !$0.contains("Approved") }

        XCTAssertTrue(element(app, "tasks.group.approve").waitForExistence(timeout: 10))
        words(app, "Send the proposal to Lume").click()
        press(app, "Send back")
        say(app, "Put the monthly price first")
        waitForNote("the agent works on it again") { $0.contains("- [/] Send the proposal") && $0.contains("Put the monthly price first") }

        words(app, "Compare three suppliers").click()
        say(app, "Ask for delivery times too")
        waitForNote("the comment is under its task") { $0.contains("Ask for delivery times too") && $0.contains("- [/] Compare three suppliers") }
        press(app, "Hand over")
        press(app, "Grace")
        XCTAssertTrue(words(app, "Grace will see this when it next checks its tasks.").waitForExistence(timeout: 5), "handing over starts nobody, and says so")
        shot(app, "shared-tasks-hand-over")
        say(app, "Linus is away")
        waitForNote("Grace has it") { $0.contains("- [ ] Compare three suppliers @grace") && $0.contains("Linus is away") }
    }
}
