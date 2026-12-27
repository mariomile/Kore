import XCTest

/// What agents wrote lately, read from the vault's Git history on the real
/// app (ci/seed-flows.py commits it as the backup does): one mark on their lines
/// says when and why, a pointer resting on any of them who wrote it, and the
/// page's ••• who worked on it this week.
final class AgentInkFlowUITests: KoreFlowTestCase {
    /// What an earlier test kept wears its mark again.
    private static let unkept = ["-kore.agentInk.kept", "()"]
    private var vault: String { ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "" }
    private func file(_ name: String) -> String { (try? String(contentsOfFile: "\(vault)/Agentweek flow/\(name).md", encoding: .utf8)) ?? "" }

    /// The words of an element, wherever this macOS keeps them.
    private func words(_ element: XCUIElement) -> String { "\(element.label) \((element.value as? String) ?? "")" }

    /// Opens the note and the drawer of its agent's mark; the mark.
    private func openMark(_ app: XCUIApplication, in name: String) -> XCUIElement {
        quickOpen(app, name)
        let mark = element(app, "agent.mark")
        XCTAssertTrue(mark.waitForExistence(timeout: 20), "the agent's lines wear its mark")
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
        let app = launch(Self.unkept + ["-kore.mac.theme", "light"])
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

    /// The pointer resting on a line an agent wrote names it at the line's end,
    /// for a line without the mark too; on the owner's line nothing shows.
    func testAPointerOnALineSaysWhoWroteIt() {
        let app = launch(Self.unkept + ["-kore.mac.theme", "light"])
        quickOpen(app, "Agentwhy flow")
        let mark = element(app, "agent.mark")
        XCTAssertTrue(mark.waitForExistence(timeout: 20), "the agent's lines wear its mark")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "agent.mark").count, 1, "one mark for both lines")
        shot(app, "agent-lines-light")
        func point(at rows: CGFloat) {
            let line = mark.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -40, dy: rows * 28))
            line.withOffset(CGVector(dx: -8, dy: 0)).hover()
            line.hover()
        }
        let name = element(app, "agent.line")
        for _ in 0..<5 where !name.exists {
            point(at: 1)
            _ = name.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(name.exists, "the line under the mark says who wrote it")
        XCTAssertTrue(words(name).contains("Claude · "), "who and when: \(words(name))")
        XCTAssertGreaterThan(name.frame.midY, mark.frame.maxY - 4, "at the end of its own line")
        shot(app, "agent-line-hover-light")
        point(at: 0)
        XCTAssertTrue(name.waitForExistence(timeout: 5), "so does the marked line")
        XCTAssertLessThan(abs(name.frame.midY - mark.frame.midY), 6, "beside its mark")
        point(at: -1)
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), "the owner's line names nobody")
    }

    /// A table wider than the page is drawn in its columns, and still wears the
    /// mark of the agent that wrote it and names it on a row.
    func testAWideTableSaysWhoWroteIt() { nameTable("light") }
    func testAWideTableSaysWhoWroteItInTheDark() { nameTable("dark") }

    private func nameTable(_ theme: String) {
        let app = launch(Self.unkept + ["-kore.mac.theme", theme])
        quickOpen(app, "Agenttable flow")
        let mark = element(app, "agent.mark")
        XCTAssertTrue(mark.waitForExistence(timeout: 20), "the agent's note wears its mark")
        shot(app, "agent-table-\(theme)")
        let name = element(app, "agent.line"), editor = app.textViews.firstMatch
        let top = editor.frame.minY
        // Down the page until the pointer is on a row of the table.
        for step in 0..<12 where !(name.exists && name.frame.minY > mark.frame.maxY + 90) {
            let row = editor.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: mark.frame.midY - top + 100 + CGFloat(step) * 12))
            row.withOffset(CGVector(dx: 6, dy: 0)).hover()
            row.hover()
            _ = name.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(name.exists, "a row says who wrote it")
        XCTAssertTrue(words(name).contains("ChatGPT · "), "who and when: \(words(name))")
        shot(app, "agent-table-row-\(theme)")
    }

    /// A row an agent changed far down a table taller than the page: the mark
    /// is at the table's corner, and beside the row once that is out of sight.
    func testARowFarDownATallTableWearsItsMark() { markTallTable("light") }
    func testARowFarDownATallTableWearsItsMarkInTheDark() { markTallTable("dark") }

    private func markTallTable(_ theme: String) {
        let app = launch(Self.unkept + ["-kore.mac.theme", theme])
        quickOpen(app, "Agenttall flow")
        let page = app.scrollViews.containing(.textView, identifier: nil).firstMatch, mark = element(app, "agent.mark")
        XCTAssertTrue(mark.waitForExistence(timeout: 20), "the table's corner wears the agent's mark")
        XCTAssertTrue(page.frame.contains(mark.frame), "on the screen: \(mark.frame) in \(page.frame)")
        shot(app, "agent-tall-table-top-\(theme)")
        page.scroll(byDeltaX: 0, deltaY: -600)
        sleep(1)
        for _ in 0..<40 where !(mark.exists && mark.frame.maxY < page.frame.maxY - 160) {
            page.scroll(byDeltaX: 0, deltaY: -80)
            usleep(300_000)
        }
        XCTAssertTrue(mark.exists, "the row wears the agent's mark")
        XCTAssertTrue(page.frame.contains(mark.frame), "on the screen: \(mark.frame) in \(page.frame)")
        shot(app, "agent-tall-table-\(theme)")
        for _ in 0..<5 where !element(app, "agent.mark.undo").exists {
            rest(on: mark)
            _ = element(app, "agent.mark.undo").waitForExistence(timeout: 2)
        }
        XCTAssertTrue(words(element(app, "agent.mark.words")).contains("ChatGPT · "), "who and when")
        shot(app, "agent-tall-table-open-\(theme)")
    }

    /// With Show who wrote each line, kept lines keep a mark: who and when only.
    func testLinesKeepTheirMarkWithTheSetting() {
        let app = launch(Self.unkept + ["-kore.mac.theme", "dark", "-kore.mac.lineAuthors", "YES"])
        _ = openMark(app, in: "Agentlist flow")
        element(app, "agent.mark.keep").click()
        XCTAssertTrue(element(app, "agent.mark.keep").waitForNonExistence(timeout: 5), "kept")
        app.textViews.firstMatch.hover()
        let mark = element(app, "agent.mark")
        XCTAssertTrue(mark.waitForExistence(timeout: 10), "the lines still say who wrote them")
        for _ in 0..<5 where !element(app, "agent.mark.words").exists {
            rest(on: mark)
            _ = element(app, "agent.mark.words").waitForExistence(timeout: 2)
        }
        XCTAssertTrue(words(element(app, "agent.mark.words")).contains("Codex · "), "who and when")
        XCTAssertFalse(element(app, "agent.mark.undo").exists, "and nothing to undo any more")
        shot(app, "agent-signed-dark")
    }

    func testAFolderListsItsAgentsInTheDark() {
        let app = launch(Self.unkept + ["-kore.mac.theme", "dark"])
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
        let app = launch(Self.unkept + ["-kore.mac.theme", "light"])
        _ = openMark(app, in: "Agentback flow")
        element(app, "agent.mark.undo").click()
        XCTAssertTrue(named(app, "Undo Gemini’s changes?").waitForExistence(timeout: 10), "Undo asks first")
        app.typeKey(.return, modifierFlags: [])
        for _ in 0..<40 where file("Agentback flow").contains("Book the demo room") { usleep(250_000) }
        XCTAssertFalse(file("Agentback flow").contains("Book the demo room"), "the agent's line is out")
        XCTAssertTrue(file("Agentback flow").contains("- Beta on Friday"), "the rest stays")
    }
}
