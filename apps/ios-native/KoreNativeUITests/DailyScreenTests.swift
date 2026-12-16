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
            try write("- A short day\n", on: calendar.date(byAdding: .day, value: days, to: today) ?? today)
        }
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15))
        p(2)
    }

    private func write(_ text: String, on day: Date) throws {
        let name = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(day)
        try text.write(to: vault.appendingPathComponent("daily/\(name).md"), atomically: true, encoding: .utf8)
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

    func testALongSavedPostScrollsToItsEnd() throws {
        let header = app.buttons.matching(NSPredicate(format: "label == 'On this day'"))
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
        while y > 200, color(image, x, y) == page { y -= 1 }
        XCTAssertGreaterThan(y, 200, "the card ends above \"On this day\"")
        XCTAssertGreaterThanOrEqual(folded.frame.minY - y, 8, "\"On this day\" is outside the card")
        // The picture ends the card: its color, then 24 pt of padding.
        let card = color(image, x, y - 4)
        var last = y - 4
        while last > 200, color(image, app.frame.midX, last) == card { last -= 1 }
        XCTAssertEqual(y - last, 24, accuracy: 4, "the card's padding under its last picture")

        folded.tap()
        p(0.6)
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        p(1)
        let row = try XCTUnwrap(shown(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Dinner with Ada' OR label CONTAINS 'A walk by the river'"))), "its day shows")
        _ = shot("post-end-unfolded")
        XCTAssertLessThanOrEqual(row.frame.maxY, tabBarTop, "clear of the tab bar: \(row.frame)")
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
}
