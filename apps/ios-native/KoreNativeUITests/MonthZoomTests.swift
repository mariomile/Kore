import XCTest

/// Pinch through time (Kore's MonthZoom): a pinch in on Daily zooms out to
/// the month, a calendar over its days with what they hold; a tap or a pinch open on a
/// day reads it; Close goes back. Each test writes the days it reads, over any
/// synthetic vault (KORE_VAULT, and KORE_SHOTS for screenshots).
final class MonthZoomTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }

    override func setUp() {
        continueAfterFailure = false
        let daily = (env["KORE_VAULT"] ?? "/nonexistent") + "/daily/"
        put("Coffee with [[Ada Lovelace]].\n\n- [ ] Book the dentist\n- [x] Review the budget\n", at: daily + iso(0) + ".md")
        put("- [ ] Call the bank\n", at: daily + iso(-1) + ".md")
        put(nil, at: daily + iso(-2) + ".md")
        put("- [ ] Renew the passport [[\(iso(-2))]]\n", at: daily + iso(-3) + ".md")
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func date(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: .now)! }

    private func iso(_ offset: Int) -> String {
        date(offset).localDay
    }

    private var zoom: XCUIElement { app.descendants(matching: .any).matching(identifier: "month-zoom").firstMatch }
    private func tile(_ offset: Int) -> XCUIElement { app.buttons.matching(identifier: "month-day-\(iso(offset))").firstMatch }

    private func pinchIn() {
        app.windows.firstMatch.pinch(withScale: 0.4, velocity: -1.5)
        XCTAssertTrue(zoom.waitForExistence(timeout: 3), "a pinch in zooms out to the month")
        Thread.sleep(forTimeInterval: 1)
    }

    /// The day's page title, in whatever order the locale writes it. The
    /// pager keeps the days beside it alive: only a title on screen counts.
    private func assertReads(_ offset: Int) {
        let weekday = date(offset).formatted(.dateTime.weekday(.wide)), number = String(Calendar.current.component(.day, from: date(offset)))
        let titles = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", weekday, number))
        let shown = { titles.allElementsBoundByIndex.contains { self.app.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } }
        for _ in 0..<12 where !shown() { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertTrue(shown(), "reads \(weekday) \(number)")
    }

    func testPinchInShowsTheMonthAndATapReadsADay() {
        pinchIn()
        let today = tile(0)
        XCTAssertTrue(today.exists)
        XCTAssertTrue(today.label.contains("1 done"), "today's tile counts its done task: \(today.label)")
        XCTAssertTrue(today.label.contains("Coffee with"), "today's tile shows its first line: \(today.label)")
        shot("month-zoom")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'month-row-'")).allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(rows, rows.sorted(by: >), "the days are listed from the last one back")
        tile(-1).tap()
        XCTAssertTrue(zoom.waitForNonExistence(timeout: 3), "the month goes back to a day")
        assertReads(-1)
        shot("month-zoom-opened")
    }

    func testPinchOpenOnATileReadsItAndCloseGoesBack() throws {
        pinchIn()
        XCTAssertTrue(tile(-2).label.contains("1 due"), "an open task due that day counts: \(tile(-2).label)")
        app.buttons["month-zoom-close"].firstMatch.tap()
        XCTAssertTrue(zoom.waitForNonExistence(timeout: 3), "Close goes back")
        pinchIn()
        // Not a day in the first or last column: there a finger would start at the screen's edge.
        let width = app.windows.firstMatch.frame.width
        let offset = try XCTUnwrap([-1, -3, 1].first { offset in
            let day = tile(offset)
            return day.exists && day.frame.minX > width / 10 && day.frame.maxX < width * 0.9
        }, "a tile away from the edges")
        tile(offset).pinch(withScale: 2.5, velocity: 2)
        XCTAssertTrue(zoom.waitForNonExistence(timeout: 3), "a pinch open on a tile closes the month")
        assertReads(offset)
    }
}
