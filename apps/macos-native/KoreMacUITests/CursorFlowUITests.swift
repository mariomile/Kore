import XCTest

/// Kore added to Cursor in Settings > Connect Agents, on the real app: its
/// config gets the `kore` this app ships and keeps its other servers, and that
/// `kore mcp` finds words typed here from the index the app keeps.
/// `ci/flow-cursor.py` is Cursor: it runs the command the config names.
final class CursorFlowUITests: KoreFlowTestCase {
    func testCursorGetsKoreAndFindsWhatIsTypedHere() throws {
        // The app indexes once the vault has been quiet for 30 s.
        executionTimeAllowance = 360
        let env = ProcessInfo.processInfo.environment
        guard let config = env["KORE_UITEST_CURSOR_CONFIG"] else { throw XCTSkip("only on CI: it writes Cursor's own config") }
        let app = launch(["-kore.mac.settingsPage", "agents"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Settings…")

        let row = app.staticTexts.matching(NSPredicate(format: "value == 'Cursor' OR label == 'Cursor'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Connect Agents lists Cursor")
        reveal(app, row)
        let adds = app.buttons.matching(NSPredicate(format: "label == 'Add' OR title == 'Add'")).allElementsBoundByIndex
        let add = try XCTUnwrap(adds.first { abs($0.frame.midY - row.frame.midY) < 24 }, "Cursor's row offers Add")
        add.click()

        var servers: [String: [String: Any]] = [:]
        for _ in 0..<15 where servers["kore"] == nil {
            sleep(1)
            let data = try Data(contentsOf: URL(fileURLWithPath: config))
            servers = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["mcpServers"] as? [String: [String: Any]] ?? [:]
        }
        XCTAssertTrue((servers["kore"]?["command"] as? String ?? "").hasSuffix("Kore Native.app/Contents/MacOS/kore"), "it runs this app's kore: \(servers)")
        XCTAssertNotNil(servers["files"], "its other server stays")
        let connected = app.staticTexts.matching(NSPredicate(format: "value == 'Connected' OR label == 'Connected'")).firstMatch
        XCTAssertTrue(connected.waitForExistence(timeout: 5), "the row is Connected")
        shot(app, "cursor-connected")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(connected.waitForNonExistence(timeout: 5), "Escape puts Settings away")

        quickOpen(app, "Cursor flow")
        let page = app.textViews.matching(NSPredicate(format: "value CONTAINS 'What Cursor should know'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15), "Cursor flow opens")
        sleep(2)
        page.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\rmarmaladeplan")

        let answer = URL(fileURLWithPath: env["KORE_UITEST_VAULT"] ?? "").appendingPathComponent("Cursor answer.md")
        var found = ""
        for _ in 0..<180 where found.isEmpty {
            sleep(1)
            found = (try? String(contentsOf: answer, encoding: .utf8)) ?? ""
        }
        XCTAssertTrue(found.contains("marmaladeplan in Cursor flow.md"), "Cursor finds the note through the index: \(found)")
    }
}
