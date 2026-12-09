import XCTest

/// Device feedback 2026-12-09 (bench/feedback/2026-12-09, bench/screenshots/v30-*):
/// the Daily header keeps the month clear of the Today pill, the day's
/// title reads as Tauri's, and an X post card under Links draws its byline,
/// its list and a fold chevron. Run on bench's synthetic vault with the X
/// card note at daily/2026-12-08.md; nothing here writes to it.
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/DailyHeaderTests
final class DailyHeaderTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(_ extra: [String] = []) {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(1.5)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    /// The day before today in the week strip, by its spoken date.
    private func yesterday() -> XCUIElement {
        let day = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        return app.buttons[day.formatted(date: .complete, time: .omitted)].firstMatch
    }

    private func assertClear(_ a: XCUIElement, _ b: XCUIElement, _ message: String) {
        XCTAssertTrue(a.frame.maxX <= b.frame.minX || b.frame.maxX <= a.frame.minX, message)
    }

    func testHeaderAndXCard() {
        launch()
        shot("v30-daily-today")
        let day = yesterday()
        XCTAssertTrue(day.waitForExistence(timeout: 4))
        day.tap()
        p(1.5)
        // Away from today the pill shows, beside the month, never over it.
        let today = app.buttons["Today"].firstMatch
        let month = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pick a day")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        XCTAssertTrue(month.exists)
        assertClear(today, month, "Today pill overlaps the month")
        shot("v30-daily-other")
        app.swipeUp()
        p(1)
        shot("v30-daily-xcard")
    }

    /// The Links section folded (as a tap on its chevron leaves it).
    func testLinksFolded() {
        let path = "daily/" + ISO8601DateFormatter.string(from: Calendar.current.date(byAdding: .day, value: -1, to: .now)!, timeZone: .current, formatOptions: [.withFullDate])
        launch(["-kore.headingFolds", "{\"\(path).md\" = (\"2:[[Links]]:0\");}"])
        yesterday().tap()
        p(1.5)
        shot("v30-links-folded")
    }
}
