import XCTest

/// The month over the day page.
final class MonthFlowUITests: KoreFlowTestCase {
    /// Turned to another month, it is still there after a look at another tab.
    func testTheMonthKeepsItsPlaceWhileAnotherTabIsInFront() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "today's daily is ready")
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US")
        format.dateFormat = "MMMM yyyy"
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
        let before = calendar.date(byAdding: .month, value: -1, to: start) ?? start

        named(app, "Month view · pinch in").click()
        XCTAssertTrue(named(app, format.string(from: start)).waitForExistence(timeout: 10), "the month opens over the day")
        shot(app, "month-open")
        named(app, "Previous month").click()
        let turned = named(app, format.string(from: before))
        XCTAssertTrue(turned.waitForExistence(timeout: 10), "it turns to the month before")

        menu(app, "New Tab")
        quickOpen(app, "Day drop flow")
        XCTAssertTrue(turned.waitForNonExistence(timeout: 10), "a note is in front in the new tab")
        menu(app, "Show Previous Tab")
        XCTAssertTrue(turned.waitForExistence(timeout: 10), "back on the day, the month is where it was left")
        shot(app, "month-kept")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(turned.waitForNonExistence(timeout: 10), "Esc goes back to the day")
    }
}
