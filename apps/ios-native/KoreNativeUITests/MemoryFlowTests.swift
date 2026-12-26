import XCTest

/// What the agents remember, in Connect Agents: the sessions they wrote up,
/// one opened, and the overview, over bench/make-memory-vault.py's vault.
final class MemoryFlowTests: KoreFlowTestCase {
    override var vault: URL { URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent") }

    func testAgentsAndMemory() throws {
        launch(theme: scheme)
        try openSettings("Connect Agents")
        for name in ["Claude", "ChatGPT", "Grok"] { XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 4), name) }
        shot("agents")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Memory'")).firstMatch)
        XCTAssertTrue(app.navigationBars["Memory"].waitForExistence(timeout: 5))
        let session = app.staticTexts["Atlas brief"].firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 5), "the written session is listed")
        shot("memory-sessions")
        session.tap()
        XCTAssertTrue(app.staticTexts["What it learned"].firstMatch.waitForExistence(timeout: 5), "the session opens")
        shot("memory-session")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let overview = app.buttons["Overview"].firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 5))
        overview.tap()
        XCTAssertTrue(app.staticTexts["Send Grace the Atlas plan before the review"].firstMatch.waitForExistence(timeout: 5), "what is still open")
        shot("memory-overview")
    }
}
