import XCTest

/// Kore's animations on the real app, each held to 120 Hz (MotionCheck). One
/// that is over a frame today carries its own `limit`, which only goes down.
/// Run on ci/make-vault.py's vault.
final class AnimationTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        let vault = ProcessInfo.processInfo.environment["KORE_VAULT"] ?? "/nonexistent"
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO"] + MotionCheck.arguments
        app.launch()
        XCTAssertTrue(tab("Daily").waitForExistence(timeout: 10), "the tab bar")
        rest(1.5)
    }

    private func tab(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func rest(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    func testTabs() {
        // Each page once first: the check is the motion, not the first build.
        for name in ["Notes", "Tasks", "Daily"] { tab(name).tap(); rest(1) }
        let notes = tab("Notes"), daily = tab("Daily"), tasks = tab("Tasks")
        assertSmooth("Tab press") { notes.tap() }
        XCTAssertTrue(notes.isSelected)
        assertSmooth("Slide along the tab bar") {
            notes.press(forDuration: 0.6, thenDragTo: tasks, withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTAssertTrue(tasks.isSelected)
        assertSmooth("Tab press back") { daily.tap() }
        XCTAssertTrue(daily.isSelected)
    }

    func testDaily() {
        let window = app.windows.firstMatch
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6))
        let to = window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.6))
        assertSmooth("Swipe to another day") { from.press(forDuration: 0.02, thenDragTo: to) }
        assertSmooth("Pinch out to the month") { window.pinch(withScale: 0.4, velocity: -1.5) }
        let close = app.buttons["month-zoom-close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 3), "the month shows")
        assertSmooth("Month closes") { close.tap() }
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
    }

    func testNoteRowSlidesOpen() {
        tab("Notes").tap()
        rest(1)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        if all.waitForExistence(timeout: 3) { all.tap() }
        rest(2)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Garden'")).allElementsBoundByIndex.first { $0.isHittable }
        guard let row else { return XCTFail("no Garden row on screen") }
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        assertSmooth("Note row slides open") { from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.1) }
        XCTAssertTrue(app.buttons["Delete"].firstMatch.exists)
    }

    func testChatDrawer() {
        tab("Chat").tap()
        rest(1.5)
        let chats = app.buttons["Chats"].firstMatch
        XCTAssertTrue(chats.waitForExistence(timeout: 4), "the chat's header")
        assertSmooth("Chat drawer opens") { chats.tap() }
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
        assertSmooth("Chat drawer closes") { edge.tap() }
    }
}
