import XCTest

/// Device feedback 2026-12-09 (bench/feedback/2026-12-09, bench/screenshots/v30-*):
/// the Daily header keeps the month clear of the Today pill, the day's
/// title reads as Tauri's, and a folded Links section takes no room. A saved
/// post's card on a day is DailyScreenTests'.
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

    /// An empty day: the prompt sits on the first line under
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

    /// Pulling Daily down for search leaves the note where it is: it slid
    /// down and snapped back to its top, over and over, under the finger.
    func testPullToSearchHoldsTheNoteStill() {
        let probe = (env["KORE_VAULT"] ?? "/nonexistent") + "/.pull-probe.log"
        launch(["-KoreScrollProbe", "YES", "-KoreScrollProbeFile", probe])
        let lines = { ((try? String(contentsOfFile: probe, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        let before = lines().count
        XCTAssertGreaterThan(before, 0, "the probe is on")
        let pull = { (distance: CGFloat) in
            let start = self.app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 330, dy: 420))
            start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .slow, thenHoldForDuration: 0.3)
            self.p(1)
        }
        // Search's own Cancel (the Notes tab keeps a search pill of its own).
        let search = app.buttons["Cancel"]
        pull(60)
        XCTAssertFalse(search.exists, "a short pull lets go of search")
        pull(200)
        XCTAssertTrue(search.waitForExistence(timeout: 3), "a full pull opens search")
        shot("pull-search-open")
        search.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 3), "Cancel closes search")
        p(0.6)
        shot("pull-search-cancelled")
        XCTAssertTrue(app.buttons["Settings"].firstMatch.isHittable, "Cancel gives Daily its top row back")
        let moved = lines().dropFirst(before).filter { $0.contains("scroll_tick") && $0.contains("tracking=1") }
        XCTAssertTrue(moved.isEmpty, "the note moved under the pull:\n" + moved.prefix(10).joined(separator: "\n"))
        // The probe does see a note move under a finger: scroll this one.
        let still = lines().count
        pull(-60)
        XCTAssertTrue(lines().dropFirst(still).contains { $0.contains("scroll_tick") && $0.contains("tracking=1") }, "the probe sees a scroll")
    }

    /// Gives today a note whose second line, under the finger at `heldLine`,
    /// is a task (or `held`), and puts the day's own note back after the test: where a
    /// vault's lines sit is not the tests' to guess. Returns the note's file.
    private func seedToday(held: String = "- [ ] Send the Atlas brief") throws -> String {
        let file = (env["KORE_VAULT"] ?? "") + "/daily/" + Date.now.formatted(.iso8601.year().month().day()) + ".md"
        let own = try? String(contentsOfFile: file, encoding: .utf8)
        addTeardownBlock {
            if let own { try? own.write(toFile: file, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(atPath: file) }
        }
        try "## Morning\n\(held)\n- [ ] Book the dentist\n- [ ] Water the plants\n\n## Notes\nThe launch moved to Friday.\n"
            .write(toFile: file, atomically: true, encoding: .utf8)
        return file
    }

    /// The middle of the line under a day's opening heading.
    private let heldLine: CGFloat = 300

    /// Holding a block and dragging it down moves the block: it never pulls
    /// global search open (device feedback on 0.2.8).
    func testBlockDragDownDoesNotOpenSearch() throws {
        let file = try seedToday()
        launch()
        shot("daily-drag-seeded")
        // Past the line's end: a hold there lifts the block (a hold on a
        // word opens the link lens instead).
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 340, dy: heldLine))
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
    func testWordHoldSlidingDownDoesNotOpenSearch() throws {
        _ = try seedToday()
        assertHoldAndSlideKeepsSearchClosed("daily-hold-word")
    }

    /// The same on a link, whose hold is not a block's.
    func testLinkHoldSlidingDownDoesNotOpenSearch() throws {
        let file = try seedToday(held: "Coffee with [[Ada Lovelace]] about [[Project Atlas]].")
        let before = try String(contentsOfFile: file, encoding: .utf8)
        assertHoldAndSlideKeepsSearchClosed("daily-hold-link")
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), before, "the finger held a block, not the link")
    }

    private func assertHoldAndSlideKeepsSearchClosed(_ tag: String) {
        launch()
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: heldLine))
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 400))
        start.press(forDuration: 0.7, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        p(1.2)
        shot(tag)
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
        guard let first = selectionCard(x: 360, y: y) else { return XCTFail("no selection card on screen") }
        p(1.5)
        guard let settled = selectionCard(x: 360, y: y) else { return XCTFail("the selection card went away") }
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard went down")
        XCTAssertEqual(settled.minY, first.minY, accuracy: 2, "the page moved while the keyboard went down")
        shot("v34-select-keyboard-still")
    }

    /// The selection card's vertical extent in points around `y`: the run of
    /// one flat colour down the column at `x` (the card's empty right side).
    /// The bare page runs on for much more than a line, so a tall run is not
    /// the card.
    private func selectionCard(x: CGFloat, y: CGFloat) -> CGRect? {
        guard let image = XCUIScreen.main.screenshot().image.cgImage,
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let scale = CGFloat(image.width) / app.frame.width
        let column = Int(x * scale) * image.bitsPerPixel / 8
        let isCard = { (row: Int) in
            (0..<3).allSatisfy { channel in
                let here = Int(bytes[row * image.bytesPerRow + column + channel])
                let finger = Int(bytes[Int(y * scale) * image.bytesPerRow + column + channel])
                return abs(here - finger) <= 2
            }
        }
        var top = Int(y * scale), bottom = top
        while top > 0, isCard(top - 1) { top -= 1 }
        while bottom < image.height - 1, isCard(bottom + 1) { bottom += 1 }
        let height = CGFloat(bottom - top + 1) / scale
        guard (20...70).contains(height) else { return nil }
        return CGRect(x: x, y: CGFloat(top) / scale, width: 1, height: height)
    }

    func testTodayPillStandsClearOfTheMonth() {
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
    }

    /// The Links section folded (as a tap on its chevron leaves it).
    func testLinksFolded() {
        let vault = env["KORE_VAULT"] ?? "/nonexistent"
        let day = Calendar.current.date(byAdding: .day, value: -1, to: .now)!.localDay
        put("## [[Links]]\n" + (1...6).map { "- Saved link \($0)\n" }.joined(), at: "\(vault)/daily/\(day).md")
        // What stands under the day's text: it comes up when the text folds.
        put("# Day plans\n\nSee [[\(day)]].\n", at: "\(vault)/Day plans.md")

        launch()
        let open = footOfYesterday()
        shot("v30-links-open")
        app.terminate()
        launch(["-kore.headingFolds", "{\"daily/\(day).md\" = (\"2:[[Links]]:0\");}"])
        let folded = footOfYesterday()
        shot("v30-links-folded")
        // Six lines of text, each at least 20 pt.
        XCTAssertLessThan(folded, open - 120, "the folded links take no room")
    }

    /// Where the backlinks of yesterday's page start.
    private func footOfYesterday() -> CGFloat {
        yesterday().tap()
        p(1.5)
        // The pager keeps the days beside it alive: the one on screen.
        let foots = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Incoming backlink'"))
        XCTAssertTrue(foots.firstMatch.waitForExistence(timeout: 8), "yesterday's backlinks")
        let shown = foots.allElementsBoundByIndex.first { app.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        XCTAssertNotNil(shown, "yesterday's backlinks are on screen")
        return shown?.frame.minY ?? 0
    }
}
