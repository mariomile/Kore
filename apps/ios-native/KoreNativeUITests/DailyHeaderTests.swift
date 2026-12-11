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

    /// An empty day: "Write about your day" sits on the first line under
    /// the day's title, never over it (device feedback on 0.2.7,
    /// bench/feedback/2026-12-09/native-027-daily-placeholder-overlap.png).
    func testEmptyDayPlaceholderUnderTitle() {
        // A day of this week two days from today, with no note.
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        let weekday = (calendar.component(.weekday, from: .now) + 5) % 7
        let date = calendar.date(byAdding: .day, value: weekday >= 2 ? -2 : 2, to: .now)!
        let iso = date.formatted(.iso8601.year().month().day())
        try? FileManager.default.removeItem(atPath: (env["KORE_VAULT"] ?? "") + "/daily/\(iso).md")
        // Without the seeded bullet an empty day shows the placeholder, at a large text size.
        launch(["-editor.defaultBullet", "NO", "-editor.textSize", "21"])
        let day = app.buttons[date.formatted(date: .complete, time: .omitted)].firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 4))
        day.tap()
        p(1.5)
        // The pager keeps the days beside it alive: the one on screen.
        XCTAssertTrue(app.staticTexts["editor-placeholder"].firstMatch.waitForExistence(timeout: 4), "the empty day shows its placeholder")
        let placeholder = try! XCTUnwrap(app.staticTexts.matching(identifier: "editor-placeholder").allElementsBoundByIndex
            .first { $0.frame.minX >= 0 && $0.frame.width > 0 }, "a placeholder on screen")
        // The day's title, as "Monday, December 7" in any locale's order.
        let titleText = date.formatted(.dateTime.weekday(.wide))
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", titleText, date.formatted(.dateTime.month(.wide)))).firstMatch
        XCTAssertTrue(title.exists, "the day's title \(titleText) shows")
        shot("v33-daily-empty-placeholder")
        XCTAssertGreaterThanOrEqual(placeholder.frame.minY, title.frame.maxY, "the placeholder is drawn over the title: \(placeholder.frame) vs \(title.frame)")
        // A tap on it puts the caret on that line, and the first letter replaces it.
        placeholder.tap()
        p(0.8)
        app.typeText("H")
        p(0.6)
        XCTAssertFalse(placeholder.isHittable, "the placeholder hides once there is text")
    }

    /// Holding a block and dragging it down moves the block: it never pulls
    /// global search open (device feedback on 0.2.8).
    func testBlockDragDownDoesNotOpenSearch() {
        launch()
        let file = (env["KORE_VAULT"] ?? "") + "/daily/" + Date.now.formatted(.iso8601.year().month().day()) + ".md"
        let before = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        XCTAssertTrue(before.contains("Send the Atlas brief"), "today's note has the task to drag")
        // Past the line's end: a hold there lifts the block (a hold on a
        // word opens the link lens instead).
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 340, dy: 316))
        // Down and a little sideways: neither search nor the next day.
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 360, dy: 420))
        start.press(forDuration: 0.7, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
        p(1.5)
        // The search sheet's own Cancel (the Notes tab keeps a search pill of its own).
        XCTAssertFalse(app.buttons["Cancel"].exists, "the drag opened global search")
        let weekday = Date.now.formatted(.dateTime.weekday(.wide))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", weekday)).firstMatch.exists, "the drag paged away from today")
        let after = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        let moved = after.range(of: "Book the dentist").map { dentist in
            after.range(of: "Send the Atlas brief").map { $0.lowerBound > dentist.lowerBound } ?? false
        } ?? false
        XCTAssertTrue(moved, "the held task moved down:\n\(after.prefix(200))")
    }

    /// Holding a word opens the link lens; sliding down onto it never pulls
    /// global search open (the lens sits below the word).
    func testWordHoldSlidingDownDoesNotOpenSearch() {
        launch()
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 316))
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 400))
        start.press(forDuration: 0.7, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        p(1.2)
        XCTAssertFalse(app.buttons["Cancel"].exists, "the slide opened global search")
    }

    /// Selecting a block with the keyboard up (the page scrolled to the
    /// caret) closes the keyboard without moving the page: the block stays
    /// under the finger (device feedback on 0.2.9).
    func testSelectWithKeyboardKeepsBlockStill() {
        launch(["-editor.textSize", "17"])
        let at = { [app] (x: CGFloat, y: CGFloat) in app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        // The day's last line: the keyboard comes up and the page scrolls to it.
        at(200, 756).tap()
        p(2)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard is up")
        // "Check Atlas Launch Plan numbers" sits here once the page has scrolled.
        let y: CGFloat = 305
        at(330, y).press(forDuration: 0.02, thenDragTo: at(170, y), withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 3), "the swipe selected the block")
        p(0.6)
        guard let first = tintBand(x: 360) else { return XCTFail("no selection card on screen") }
        p(1.5)
        guard let settled = tintBand(x: 360) else { return XCTFail("the selection card went away") }
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard went down")
        XCTAssertTrue(settled.minY <= y && y <= settled.maxY, "the selected block moved away from the finger: \(settled)")
        XCTAssertEqual(settled.minY, first.minY, accuracy: 2, "the page moved while the keyboard went down")
        shot("v34-select-keyboard-still")
    }

    /// The selection card's vertical extent in points: the accent-tinted
    /// run of pixels down the column at `x` (the card's empty right side).
    private func tintBand(x: CGFloat) -> CGRect? {
        guard let image = XCUIScreen.main.screenshot().image.cgImage,
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let scale = CGFloat(image.width) / app.frame.width
        let px = Int(x * scale), stride = image.bytesPerRow, step = image.bitsPerPixel / 8
        var top: Int?, bottom = 0
        for row in Int(120 * scale)..<image.height {
            let i = row * stride + px * step
            // BGRA or RGBA: the accent soft tint is clearly bluer than it is red.
            let (r, b) = image.bitmapInfo.contains(.byteOrder32Little) ? (Int(bytes[i + 2]), Int(bytes[i])) : (Int(bytes[i]), Int(bytes[i + 2]))
            if b - r > 12 && b > 200 {
                if top == nil { top = row }
                bottom = row
            } else if let start = top {
                // A run as tall as a line is the card; anything thinner is not.
                if CGFloat(bottom - start) / scale >= 20 { break }
                top = nil
            }
        }
        guard let top, CGFloat(bottom - top) / scale >= 20 else { return nil }
        return CGRect(x: x, y: CGFloat(top) / scale, width: 1, height: CGFloat(bottom - top + 1) / scale)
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
