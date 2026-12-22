import XCTest

/// An agent at work in the open vault, on the real app: what it writes in the
/// open note shows live and can be taken back, and the note it asks to show
/// opens with its passage lit. `ci/flow-agent.py` is the agent: it acts once
/// "agentgo" is typed in its note, logging as `kore mcp` does.
final class AgentLiveFlowUITests: KoreFlowTestCase {
    private var vault: String { ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "" }

    /// Waits until the note on disk passes `check`; its text either way.
    @discardableResult
    private func note(_ name: String, seconds: Int = 20, until check: (String) -> Bool) -> String {
        var text = ""
        for _ in 0..<(seconds * 2) {
            text = (try? String(contentsOfFile: "\(vault)/\(name).md", encoding: .utf8)) ?? ""
            if check(text) { break }
            usleep(500_000)
        }
        return text
    }

    /// Opens the note and types the agent's word on a new line at its end.
    private func callAgent(_ app: XCUIApplication, in name: String) {
        quickOpen(app, name)
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "\(name) opens")
        sleep(2)
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\ragentgo")
        XCTAssertTrue(note(name) { $0.contains("agentgo") }.contains("agentgo"), "the word is saved in \(name)")
    }

    private func assertUndone(_ name: String) {
        let text = note(name) { !$0.contains("Book the demo room") }
        XCTAssertFalse(text.contains("Ask Giulia") || text.contains("Book the demo room"), "Undo takes back the agent's lines: \(text)")
        XCTAssertTrue(text.contains("- Beta on Friday") && text.contains("agentgo"), "and nothing else: \(text)")
    }

    /// Written lines come in as ink under a capsule on the tab strip; the
    /// avatar after the last one opens onto Undo.
    func testAnAgentWritesInTheOpenNoteAndItsMarkUndoesIt() {
        let app = launch(["-kore.mac.theme", "light", "-kore.mac.sidebarTabs", "NO", "-KoreFullMotion", "YES"])
        callAgent(app, in: "Agentink flow")
        let mark = element(app, "agent.mark")
        XCTAssertTrue(mark.waitForExistence(timeout: 15), "the agent's mark follows its last line")
        shot(app, "agent-ink-light")
        let capsule = element(app, "agent.capsule")
        XCTAssertTrue(capsule.waitForExistence(timeout: 5), "a capsule says who is at work")
        XCTAssertTrue(capsule.label.hasPrefix("Claude Code"), "by name: \(capsule.label)")
        XCTAssertLessThan(capsule.frame.maxY, app.textViews.firstMatch.frame.minY + 60, "at the top of the window")
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("Book the demo room"), "its lines are in the open note")
        // It stops: the caret goes, the avatar stays and opens onto Undo.
        let undo = element(app, "agent.mark.undo")
        for _ in 0..<10 where !undo.exists {
            sleep(2)
            rest(on: mark)
            if !undo.waitForExistence(timeout: 1) { app.textViews.firstMatch.hover() }
        }
        XCTAssertTrue(undo.exists, "the settled mark offers Undo")
        shot(app, "agent-undo-light")
        undo.click()
        assertUndone("Agentink flow")
        XCTAssertTrue(mark.waitForNonExistence(timeout: 5), "its mark goes with its lines")
    }

    /// With the tabs in the sidebar the capsule sits there, and its Undo
    /// takes back everything the agent wrote.
    func testTheSidebarCapsuleUndoesInTheDark() {
        let app = launch(["-kore.mac.theme", "dark", "-kore.mac.sidebarTabs", "YES"])
        callAgent(app, in: "Agentdark flow")
        let undo = element(app, "agent.capsule.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 30), "the capsule offers Undo once the agent stops")
        XCTAssertLessThan(undo.frame.maxX, app.windows.firstMatch.frame.minX + 400, "in the sidebar")
        shot(app, "agent-sidebar-dark")
        undo.click()
        assertUndone("Agentdark flow")
        XCTAssertTrue(element(app, "agent.capsule").waitForNonExistence(timeout: 10), "nothing left to undo: the capsule goes")
    }

    /// `open_note`: the note comes to the front, scrolled to the passage and
    /// lit; Escape puts the light away.
    func testAnAgentShowsANoteAtItsPassage() {
        let app = launch(["-kore.mac.theme", "light", "-kore.mac.sidebarTabs", "NO"])
        callAgent(app, in: "Agentask flow")
        let pen = element(app, "agent.pen")
        XCTAssertTrue(pen.waitForExistence(timeout: 25), "the note opens with the passage lit")
        sleep(1)
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.insetBy(dx: 0, dy: window.height / 5).contains(CGPoint(x: pen.frame.midX, y: pen.frame.midY)),
                      "the passage is in the middle of the page: \(pen.frame) in \(window)")
        shot(app, "agent-show-light")
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: pen.frame.midX - window.minX, dy: pen.frame.maxY + 40 - window.minY)).click()
        XCTAssertTrue(pen.exists, "a click leaves it lit")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(pen.waitForNonExistence(timeout: 5), "Escape puts it away")
    }
}
