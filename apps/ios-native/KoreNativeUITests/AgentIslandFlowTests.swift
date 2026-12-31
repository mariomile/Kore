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
        let title = springboard.staticTexts["Writing in Lisbon trip"].firstMatch
        // The island takes no press while it still slides in, on a slow Mac seconds after Home.
        for _ in 0..<3 where !title.exists {
            island.press(forDuration: 1.5)
            _ = title.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(title.exists, "the note it writes in")
        XCTAssertTrue(springboard.staticTexts["Book the night train"].firstMatch.exists, "and what it wrote last")
        shot("island-1")
        title.tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'night train'")).firstMatch.waitForExistence(timeout: 10), "a tap opens the note")
    }
}
