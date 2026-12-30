import XCTest

/// An agent at work, seen from outside Kore: the island, held open, names the
/// note, and a tap on it opens it.
final class AgentIslandFlowTests: KoreFlowTestCase {
    func testTheIslandNamesTheNoteAndOpensIt() throws {
        try write("# Lisbon trip\n\nThree days in May, by train.\n\n- [ ] Book the night train\n", to: "Lisbon trip.md")
        launch(["-KoreDemoAgentIsland", "Claude Code", "-KoreDemoAgentIslandNote", "Lisbon trip.md"], theme: scheme)
        Thread.sleep(forTimeInterval: 1.5)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        shot("island-0")
        let island = springboard.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: springboard.frame.midX, dy: 34))
        island.press(forDuration: 1)
        XCTAssertTrue(springboard.staticTexts["Writing in Lisbon trip"].firstMatch.waitForExistence(timeout: 5), "the note it writes in")
        XCTAssertTrue(springboard.staticTexts["Book the night train"].firstMatch.exists, "and what it wrote last")
        shot("island-1")
        springboard.staticTexts["Writing in Lisbon trip"].firstMatch.tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'night train'")).firstMatch.waitForExistence(timeout: 10), "a tap opens the note")
    }
}
