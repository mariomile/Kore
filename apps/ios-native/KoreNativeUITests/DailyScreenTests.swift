import UIKit
import XCTest

/// Release gate: Daily as a person uses it, on notes written here. A long
/// saved X post scrolls to its end and "On this day" sits under its card,
/// folded and unfolded; the dots under the week's days are whole.
/// Run in light and dark (`TEST_RUNNER_KORE_SCHEME`).
final class DailyScreenTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private var vault: URL!

    override func setUpWithError() throws {
        continueAfterFailure = true
        vault = URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent").deletingLastPathComponent().appendingPathComponent("daily-\(scheme)")
        try? FileManager.default.removeItem(at: vault)
        for folder in ["daily", "assets"] {
            try FileManager.default.createDirectory(at: vault.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1400), format: format).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1400))
        }
        try picture.write(to: vault.appendingPathComponent("assets/post.png"))

        var post = ["- **Ada Lovelace** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/1) [[X posts]]", ""]
        for n in 1...30 {
            post += ["  > ### Phase \(n) (Audit)", "  > Agents read the codebase before they edit it, and keep a short record of what they found there.",
                     "  > #### \(n). Shape the codebase", "  > - Read `AGENTS.md` first", "  >"]
        }
        post += ["  > ![](assets/post.png)", ""]
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        try write(post.joined(separator: "\n"), on: today)
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: today) ?? today
        try write("- A walk by the river\n- Dinner with Ada\n", on: yearAgo)
        for days in [-2, -1, 1, 2] {
            try write("- A short day\n- The line under it\n", on: calendar.date(byAdding: .day, value: days, to: today) ?? today)
        }
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15))
        p(2)
    }

    private func file(on day: Date) -> URL {
        let name = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(day)
        return vault.appendingPathComponent("daily/\(name).md")
    }

    private func write(_ text: String, on day: Date) throws {
        try text.write(to: file(on: day), atomically: true, encoding: .utf8)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) -> UIImage {
        let image = XCUIScreen.main.screenshot()
        if let dir = env["KORE_SHOTS"] { try? image.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/gate-daily-\(tag)-\(scheme).png")) }
        return image.image
    }

    /// What is on screen: the days beside today keep their pages in the tree.
    private func shown(_ query: XCUIElementQuery) -> XCUIElement? {
        query.allElementsBoundByIndex.first { $0.exists && app.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
    }

    private var tabBarTop: CGFloat { (shown(app.buttons.matching(identifier: "Daily"))?.frame.minY ?? app.frame.maxY) - 4 }

    private func color(_ image: UIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {
        guard let cut = image.cgImage?.cropping(to: CGRect(x: x * image.scale, y: y * image.scale, width: 1, height: 1)) else { return [] }
        var pixel = [UInt8](repeating: 0, count: 4)
        CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(cut, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel.prefix(3).map(Int.init)
    }

    /// The same color, or one step off per channel, which rendering rounds either way.
    private func same(_ one: [Int], _ other: [Int]) -> Bool {
        !one.isEmpty && one.count == other.count && zip(one, other).allSatisfy { abs($0 - $1) <= 1 }
    }

    func testALongSavedPostScrollsToItsEnd() throws {
        let header = app.buttons.matching(NSPredicate(format: "label == 'On this day'"))
        app.swipeUp(velocity: .slow)
        p(1)
        let middle = shot("post-middle")
        let edge = color(middle, 24, app.frame.maxY - 8), inside = color(middle, 24, app.frame.midY)
        XCTAssertTrue(same(edge, inside), "\(edge) and \(inside): the page runs on to the bottom edge of the screen")
        for _ in 0..<40 {
            app.swipeUp(velocity: .fast)
            if let found = shown(header), found.frame.maxY < tabBarTop { break }
        }
        p(1)
        let folded = try XCTUnwrap(shown(header), "the page scrolls to what follows the post")
        XCTAssertLessThanOrEqual(folded.frame.maxY, tabBarTop, "clear of the tab bar: \(folded.frame)")
        let image = shot("post-end")
        // Down the card's left padding, from the header up: page, then card.
        let x: CGFloat = 24, page = color(image, x, folded.frame.minY + 2)
        var y = folded.frame.minY
        while y > 200, same(color(image, x, y), page) { y -= 1 }
        XCTAssertGreaterThan(y, 200, "the card ends above \"On this day\"")
        XCTAssertGreaterThanOrEqual(folded.frame.minY - y, 8, "\"On this day\" is outside the card")
        // The picture ends the card: its color, then 24 pt of padding.
        let card = color(image, x, y - 4)
        var last = y - 4
        while last > 200, same(color(image, app.frame.midX, last), card) { last -= 1 }
        XCTAssertEqual(y - last, 24, accuracy: 4, "the card's padding under its last picture")

        folded.tap()
        p(1)
        _ = shot("post-end-unfolded")
        // Its one-line card ends 60 pt under the year's line.
        func expectClearOfTheBar(_ when: String) throws {
            let year = try XCTUnwrap(shown(app.staticTexts.matching(NSPredicate(format: "label == '1 year ago'"))), "its days show")
            XCTAssertLessThanOrEqual(year.frame.maxY + 60, tabBarTop, "clear of the tab bar \(when): \(year.frame)")
        }
        try expectClearOfTheBar("in the turn of the tap")
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        p(1)
        try expectClearOfTheBar("at the page's end")
    }

    func testTheDotsUnderTheDaysAreWhole() throws {
        app.swipeUp(velocity: .slow)
        p(1)
        let image = shot("dots")
        let today = Date.now.formatted(.dateTime.month(.wide).day())
        let day = try XCTUnwrap(shown(app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND NOT label BEGINSWITH 'Pick'", today))))
        // From the page's color under the day's number: the dot's own rows.
        let background = color(image, day.frame.midX + 12, day.frame.maxY)
        let rows = stride(from: day.frame.maxY - 7, to: day.frame.maxY + 8, by: 1 / image.scale).filter { color(image, day.frame.midX, $0) != background }
        let first = try XCTUnwrap(rows.first), last = try XCTUnwrap(rows.last)
        XCTAssertEqual(last - first, 4, accuracy: 1, "a whole dot: \(first) to \(last)")
        XCTAssertEqual(color(image, day.frame.midX, last + 4), background, "with room under it")
    }

    /// A swipe left on the day's title: on a block it selects the block.
    private func swipeToTheNextDay() {
        let title = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 330, dy: 200))
        title.press(forDuration: 0.02, thenDragTo: title.withOffset(CGVector(dx: -270, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// A day whose first line becomes a page: its card keeps its place above
    /// the next line, and a tap on it opens the page.
    func testAPageOnTheFirstLineOpensWithATap() throws {
        let tomorrow = file(on: Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now)
        // The first line's middle, inside its card too, on an iPhone 17 Pro.
        func at(_ x: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: 272)) }
        swipeToTheNextDay()
        p(1)
        _ = shot("page-first-line-before")
        at(200).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the tap puts the caret on the line")
        p(0.6)
        at(300).press(forDuration: 0.02, thenDragTo: at(150), withVelocity: .slow, thenHoldForDuration: 0.1)
        let turn = app.buttons["Turn into"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 5), "the swipe selects the first line")
        turn.tap()
        p(1)
        app.buttons["Page"].firstMatch.tap()
        let saved = expectation(for: NSPredicate { _, _ in
            (try? String(contentsOf: tomorrow, encoding: .utf8))?.range(of: #"^- A short day \^page-\w+\n- The line under it\n"#, options: .regularExpression) != nil
        }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 8), .completed, "the line is a page and keeps its words")
        let done = app.buttons["Done, 1 block selected"].firstMatch
        if done.exists { done.tap() }
        p(1)
        _ = shot("page-first-line")
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to '")).firstMatch
        XCTAssertFalse(back.exists, "the whole day shows")
        at(200).tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "a tap on the card opens the page")
        p(0.6)
        _ = shot("page-first-line-open")
    }

    /// Swipes land on the day beside, however fast they come, and what was
    /// typed before one is in its file.
    func testSwipesMoveBetweenTheDays() throws {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        func assertOn(_ offset: Int, _ message: String) {
            let label = (calendar.date(byAdding: .day, value: offset, to: today) ?? today).formatted(date: .complete, time: .omitted)
            let day = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
            XCTAssertTrue(day.waitForExistence(timeout: 3), "\(message): the strip shows \(label)")
            // Where it lands, not how fast: a slow Mac took over 3 seconds to say it.
            let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: day)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed, "\(message): \(label) is selected")
        }
        swipeToTheNextDay()
        assertOn(1, "one swipe")
        for _ in 0..<3 { app.swipeRight(velocity: .fast) }
        assertOn(-2, "three swipes back in a row")
        app.swipeRight(velocity: .fast)
        assertOn(-3, "a day with no note")
        app.swipeLeft(velocity: .fast)
        assertOn(-2, "and forward")
        p(1)
        let text = try XCTUnwrap(shown(app.textViews), "the day's note shows")
        XCTAssertTrue((text.value as? String ?? "").contains("A short day"), "its own note: \(text.value ?? "-")")
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        p(1)
        app.typeText(" with words")
        app.swipeLeft(velocity: .fast)
        assertOn(-1, "a swipe while typing")
        p(1.5)
        XCTAssertFalse(app.keyboards.element.exists && app.keyboards.element.isHittable, "the keyboard goes with the page")
        let typed = file(on: calendar.date(byAdding: .day, value: -2, to: today) ?? today)
        XCTAssertTrue(try String(contentsOf: typed, encoding: .utf8).contains("with words"), "what was typed is saved")
    }
}
