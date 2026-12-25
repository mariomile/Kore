import XCTest

/// Kore's animations on the real app, each held to 120 Hz (MotionCheck). One
/// that is over a frame today carries its own `limit`, which only goes down.
/// Run on ci/make-vault.py's vault, on a Release build: a Debug one is too slow
/// to say anything about a frame.
final class AnimationTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        _ = MotionCheck.launch(app)
    }

    private func tab(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func rest(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    func testTabs() {
        // Each page once first: the check is the motion, not the first build.
        for name in ["Notes", "Tasks", "Daily"] { tab(name).tap(); rest(1) }
        let notes = tab("Notes"), daily = tab("Daily"), tasks = tab("Tasks")
        assertSmooth("Tab press", back: { daily.tap() }) { notes.tap() }
        XCTAssertTrue(notes.isSelected)
        assertSmooth("Slide along the tab bar", back: { notes.tap() }) {
            notes.press(forDuration: 0.6, thenDragTo: tasks, withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTAssertTrue(tasks.isSelected)
    }

    func testDaily() {
        let window = app.windows.firstMatch
        // Across the day's title: on a block, a swipe left selects the block.
        let left = window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.23))
        let right = window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.23))
        assertSmooth("Swipe to another day", back: { right.press(forDuration: 0.02, thenDragTo: left) }) {
            left.press(forDuration: 0.02, thenDragTo: right)
        }
        let close = app.buttons["month-zoom-close"].firstMatch
        let pinch = { window.pinch(withScale: 0.4, velocity: -1.5) }
        assertSmooth("Pinch out to the month", back: { close.tap() }, pinch)
        XCTAssertTrue(close.waitForExistence(timeout: 3), "the month shows")
        assertSmooth("Month closes", back: pinch) { close.tap() }
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
    }

    func testNoteRowSlidesOpen() throws {
        // A note written now sits first in the newest-first list. The app
        // opens again to find it there.
        let vault = try XCTUnwrap(ProcessInfo.processInfo.environment["KORE_VAULT"])
        let note = vault + "/Projects/Slide me.md"
        try "# Slide me\n\nA row to slide open.\n".write(toFile: note, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: note) }
        _ = MotionCheck.launch(app)
        tab("Notes").tap()
        rest(1)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        if all.waitForExistence(timeout: 3) { all.tap() }
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Slide me'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8), "the new note's row")
        rest(1.5) // the list's scroll settles, or it takes the swipe
        let row = try XCTUnwrap(rows.allElementsBoundByIndex.first { $0.isHittable }, "the new note's row is on screen")
        // Points of the window: the open row hides its label, so a point of
        // the row can't be found again to slide it back.
        let frame = row.frame, corner = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        let right = corner.withOffset(CGVector(dx: frame.minX + 0.85 * frame.width, dy: frame.midY))
        let left = corner.withOffset(CGVector(dx: frame.minX + 0.15 * frame.width, dy: frame.midY))
        // A tap closes the row: sliding it back is the page's own way back.
        assertSmooth("Note row slides open", back: { left.tap() }) {
            right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(app.buttons["Move to Trash"].firstMatch.exists)
    }

    func testChatDrawer() {
        tab("Chat").tap()
        rest(1.5)
        let chats = app.buttons["Chats"].firstMatch
        XCTAssertTrue(chats.waitForExistence(timeout: 4), "the chat's header")
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
        assertSmooth("Chat drawer opens", back: { edge.tap() }) { chats.tap() }
        assertSmooth("Chat drawer closes", back: { chats.tap() }) { edge.tap() }
    }
}
