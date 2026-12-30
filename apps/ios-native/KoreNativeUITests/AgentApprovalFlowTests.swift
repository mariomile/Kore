import XCTest

/// Letting AI apps in, on the iPhone: the sheet a browser page opens, the
/// Connect Agents page, an app's own sheet and Disconnect. Kore Cloud is
/// ci/flow-cloud.py, at KORE_FLOW_CLOUD; without it only the page with no
/// Kore Cloud runs. Screenshots go to `$KORE_SHOTS/approve-<tag>-<scheme>.png`.
final class AgentApprovalFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    /// A vault of its own: Kore Cloud is paired with one vault, and no other flow's.
    private let vault = FileManager.default.temporaryDirectory.appendingPathComponent("approve-\(UUID().uuidString)")

    override func setUpWithError() throws {
        continueAfterFailure = true
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try "# Atlas brief\n\nWhat the team agreed.\n".write(to: vault.appendingPathComponent("Atlas brief.md"), atomically: true, encoding: .utf8)
    }

    override func tearDown() {
        // The phone's Kore Cloud is kept in its keychain: the next flow must not find it.
        app.terminate()
        launch(cloud: "off")
        app.terminate()
        try? FileManager.default.removeItem(at: vault)
    }

    private func launch(cloud: String, asks id: String? = nil) {
        app.launchArguments = ["-KoreVaultPath", vault.path, "-KoreDemoKoreCloud", cloud,
                               "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        if let url = env["KORE_FLOW_CLOUD"], cloud == "device" {
            app.launchArguments += ["-KoreDemoKoreCloudURL", url, "-KoreDemoKoreCloudKey", vault.lastPathComponent]
            if let id { app.launchArguments += ["-KoreStartURL", "korenative://approve?url=\(url)&id=\(id)"] }
        }
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
    }

    private func needsCloud() throws {
        try XCTSkipIf(env["KORE_FLOW_CLOUD"] == nil, "no ci/flow-cloud.py")
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        p(0.8)
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/approve-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func see(_ text: String, _ what: String) {
        XCTAssertTrue(app.staticTexts[text].firstMatch.waitForExistence(timeout: 8), what)
    }

    private func openAgents() {
        let width = app.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let page = app.buttons["Connect Agents"].firstMatch
        for _ in 0..<5 where !(page.exists && page.isHittable) { app.swipeUp(); p(0.3) }
        page.tap()
        XCTAssertTrue(app.navigationBars["Connect Agents"].waitForExistence(timeout: 5))
    }

    /// A tap on the dimmed page above it, below the status bar, which takes its own taps.
    private func closeSheet() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        p(1)
    }

    /// Whether an app's row says `words`, within a few seconds: the page asks
    /// Kore Cloud again for a minute.
    private func row(_ name: String, says words: String) -> Bool {
        let row = app.buttons["agent-\(name)"].firstMatch
        return row.waitForExistence(timeout: 5)
            && XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", words), object: row)], timeout: 8) == .completed
    }

    func testTheNumberOnThePageLetsTheAppIn() throws {
        try needsCloud()
        launch(cloud: "device", asks: "a11111111111111111111111111111aa")
        see("Let ChatGPT use your notes?", "Kore says who asks")
        see("It asks from chatgpt.com", "and from where")
        shot("ask")
        app.buttons["access-read"].tap()
        app.buttons["approve-47"].tap()
        see("One more tap", "the page's number is the approval")
        shot("allowed")
        closeSheet()

        openAgents()
        XCTAssertTrue(row("ChatGPT", says: "Reads only"), "ChatGPT is connected, as it was let in")
        XCTAssertTrue(row("Claude", says: "Reads and edits"))
        shot("page")
        app.buttons["agent-Claude"].tap()
        see("claude.ai", "where it signed in from")
        shot("connected")
        app.buttons["agent-disconnect"].tap()
        XCTAssertTrue(row("Claude", says: "Web, desktop and iPhone"), "Claude is one to add again")
    }

    /// An app that only calls itself ChatGPT: its site is on the sheet, and a
    /// wrong number ends the request.
    func testAWrongNumberConnectsNothing() throws {
        try needsCloud()
        launch(cloud: "device", asks: "b22222222222222222222222222222bb")
        see("It asks from notes-helper.example", "the site says who it is")
        shot("ask-unknown")
        app.buttons["approve-12"].tap()
        see("That wasn’t the number", "a wrong number is refused")
        shot("wrong")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["That wasn’t the number"].waitForNonExistence(timeout: 4))
    }

    func testEveryAppHasOneButton() throws {
        try needsCloud()
        launch(cloud: "device")
        openAgents()
        for (name, button) in [("ChatGPT", "Copy link and open ChatGPT"), ("Grok", "Copy link and open Grok"), ("Codex", "Copy command")] {
            let row = app.buttons["agent-\(name)"].firstMatch
            for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(); p(0.3) }
            row.tap()
            XCTAssertTrue(app.buttons["agent-connect"].waitForExistence(timeout: 4), name)
            XCTAssertEqual(app.buttons["agent-connect"].label, button)
            shot("connect-\(name)")
            closeSheet()
        }
        let other = app.buttons["agent-Any other app"].firstMatch
        for _ in 0..<5 where !(other.exists && other.isHittable) { app.swipeUp(); p(0.3) }
        other.tap()
        XCTAssertTrue(app.buttons["copy-kore-link"].waitForExistence(timeout: 4), "the link")
        XCTAssertTrue(app.buttons["copy-kore-key"].waitForExistence(timeout: 4), "the key")
        shot("connect-other")
    }

    func testWithoutKoreCloudThePageLeadsToIt() {
        launch(cloud: "off")
        openAgents()
        see("Turn on Kore Cloud first", "what is missing")
        XCTAssertFalse(app.buttons["agent-Claude"].exists, "nothing to press before that")
        shot("no-cloud")
        app.buttons["agents-set-up-cloud"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sync"].waitForExistence(timeout: 5))
    }
}
