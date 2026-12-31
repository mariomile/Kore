import XCTest

/// A Tasks row dragged to the right gets another day: it leaves Today, its
/// note says the day, and Undo brings both back.
final class TaskPostponeFlowTests: KoreFlowTestCase {
    private let note = "Plan.md"
    private var today: String { iso(0) }

    private func iso(_ days: Int) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: Calendar.current.date(byAdding: .day, value: days, to: .now)!)
    }

    private func row(_ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    private func drag(_ words: String, by travel: CGFloat, hold: TimeInterval = 0.3) {
        let start = row(words).coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: travel, dy: 4)), withVelocity: 260, thenHoldForDuration: hold)
    }

    func testARowDraggedToTomorrowLeavesTodayAndComesBack() throws {
        let written = "# Plan\n\n- [ ] Water the garden [[\(today)]]\n- [ ] Call Ada [[\(today)]]\n- [ ] Book the train [[\(today)]]\n"
        try write(written, to: note)
        // All, where a row says its day and moves in sight.
        launch(["-kore.tasks.view", "all"], theme: scheme)
        app.buttons["Tasks"].firstMatch.tap()
        XCTAssertTrue(row("Call Ada").waitForExistence(timeout: 15), "today's tasks")

        // Let go before the first day, it stays.
        drag("Call Ada", by: 40)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(read(note), written, "nothing is written")

        // Tonight comes before Tomorrow until the evening begins.
        let tomorrow: CGFloat = Calendar.current.component(.hour, from: .now) < 19 ? 180 : 120
        drag("Call Ada", by: tomorrow)
        XCTAssertTrue(app.staticTexts["Moved to tomorrow"].waitForExistence(timeout: 6), "it says where it went")
        // At once: on a slow Mac the notice is gone after two more looks.
        app.buttons["Undo"].firstMatch.tap()
        wait("the note is as it was") { self.read(self.note) == written }
        XCTAssertTrue(row("Call Ada, Today").waitForExistence(timeout: 6), "it is back in Today")

        drag("Call Ada", by: tomorrow)
        wait("the note has the day") { self.read(self.note)?.contains("Call Ada [[\(self.iso(1))]]") == true }
        shot("postponed")
        wait("it left Today") { !self.row("Call Ada, Today").exists && self.row("Call Ada, Tomorrow").exists }
        XCTAssertTrue(row("Water the garden").exists && row("Book the train").exists, "the others stay")
    }

    func testAListStillScrollsAndARowStillOpens() throws {
        try write("# Plan\n\n" + (1...40).map { "- [ ] Task number \($0) [[\(today)]]\n" }.joined(), to: note)
        launch(theme: scheme)
        app.buttons["Tasks"].firstMatch.tap()
        XCTAssertTrue(row("Task number 1").waitForExistence(timeout: 15))
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(row("Task number 1 ").isHittable, "a drag up scrolls")
        let shown = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Task number'")).allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > 300 }
        try XCTUnwrap(shown).tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 8), "a tap opens the task")
    }
}
