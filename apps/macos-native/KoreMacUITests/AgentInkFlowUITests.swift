import XCTest

/// What agents wrote lately, read from the vault's Git history on the real
/// app (ci/seed-flows.py commits it as the backup does): the mark after their
/// lines says when and why, and the page's ••• who worked on it this week.
final class AgentInkFlowUITests: KoreFlowTestCase {
    private var vault: String { ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "" }
    private func file(_ name: String) -> String { (try? String(contentsOfFile: "\(vault)/Agentweek flow/\(name).md", encoding: .utf8)) ?? "" }

    /// The words of an element, wherever this macOS keeps them.
    private func words(_ element: XCUIElement) -> String { "\(element.label) \((element.value as? String) ?? "")" }

    /// Opens the note and the drawer of its agent's mark; the mark.
    private func openMark(_ app: XCUIApplication, in name: String) -> XCUIElement {
        quickOpen(app, name)
        let mark = element(app, "agent.mark")
        XCTAssertTrue(mark.waitForExistence(timeout: 20), "the agent's mark follows its last line")
        for _ in 0..<5 where !element(app, "agent.mark.undo").exists {
            rest(on: mark)
            _ = element(app, "agent.mark.undo").waitForExistence(timeout: 2)
        }
        return mark
    }

    private func openPageMenu(_ app: XCUIApplication) -> XCUIElement {
        element(app, "page.more").click()
        let agents = element(app, "page.agents")
        XCTAssertTrue(agents.waitForExistence(timeout: 10), "••• lists the week's agents")
        return agents
    }

    private func rows(_ app: XCUIApplication) -> [String] {
        app.descendants(matching: .any).matching(identifier: "page.agents.row").allElementsBoundByIndex.map(words)
    }

    func testTheMarkSaysWhyAndKeepClearsIt() {
        let app = launch(["-kore.mac.theme", "light"])
        let mark = openMark(app, in: "Agentwhy flow")
        XCTAssertTrue(words(element(app, "agent.mark.words")).contains("Claude · "), "who and when")
        shot(app, "agent-mark-light")
        element(app, "agent.mark.why").click()
        let reason = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'agent.mark.words' AND (label CONTAINS 'send a logo' OR value CONTAINS 'send a logo')")).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5), "Why shows the reason the agent gave")
        sleep(1)
        XCTAssertTrue(reason.exists, "and it stays open to be read")
        shot(app, "agent-why-light")

        app.textViews.firstMatch.hover()
        _ = openPageMenu(app)
        let listed = rows(app)
        XCTAssertEqual(listed.count, 1, "one run on this note: \(listed)")
        XCTAssertTrue(listed.first?.contains("Claude edited it") == true && listed.first?.contains("Why: You asked who still has to send a logo") == true, "\(listed)")
        shot(app, "agents-note-light")
        app.typeKey(.escape, modifierFlags: [])

        let before = file("Agentwhy flow")
        _ = openMark(app, in: "Agentwhy flow")
        element(app, "agent.mark.keep").click()
        XCTAssertTrue(mark.waitForNonExistence(timeout: 5), "kept, the mark goes")
        XCTAssertEqual(file("Agentwhy flow"), before, "and the note stays as it was")
    }

    func testAFolderListsItsAgentsInTheDark() {
        let app = launch(["-kore.mac.theme", "dark"])
        let folder = app.buttons["Agentweek flow"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 30), "the sidebar lists the seeded folder")
        folder.click()
        sleep(1)
        _ = openPageMenu(app)
        let listed = rows(app)
        XCTAssertEqual(listed.count, 3, "one row per agent: \(listed)")
        XCTAssertTrue(listed.contains { $0.contains("Codex worked on 2 notes") } && listed.contains { $0.contains("Claude worked on 1 note") }, "\(listed)")
        shot(app, "agents-folder-dark")
        app.typeKey(.escape, modifierFlags: [])

        _ = openMark(app, in: "Agentmade flow")
        XCTAssertFalse(element(app, "agent.mark.why").exists, "no reason given, no Why")
        shot(app, "agent-mark-dark")
    }

    /// Undo on the mark asks, then takes the agent's line out.
    func testUndoOnTheMarkTakesTheLinesOut() {
        let app = launch(["-kore.mac.theme", "light"])
        _ = openMark(app, in: "Agentback flow")
        element(app, "agent.mark.undo").click()
        XCTAssertTrue(app.staticTexts["Undo Gemini's changes?"].firstMatch.waitForExistence(timeout: 10), "Undo asks first")
        app.typeKey(.return, modifierFlags: [])
        for _ in 0..<40 where file("Agentback flow").contains("Book the demo room") { usleep(250_000) }
        XCTAssertFalse(file("Agentback flow").contains("Book the demo room"), "the agent's line is out")
        XCTAssertTrue(file("Agentback flow").contains("- Beta on Friday"), "the rest stays")
    }
}
