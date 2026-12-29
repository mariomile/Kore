import XCTest

/// Kore left open across midnight. The app runs in a time zone where the day
/// ends a minute or two after it opens.
final class MidnightFlowUITests: KoreFlowTestCase {
    func testDailyNotesFollowsTheDayPastMidnight() throws {
        let utc = Int(Date().timeIntervalSince1970) / 60 % 1440
        let ahead = (1438 - utc + 720) % 1440 - 720
        let zone = String(format: "GMT%@%02d%02d", ahead < 0 ? "-" : "+", abs(ahead) / 60, abs(ahead) % 60)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: ahead * 60))
        let evening = Date()
        let midnight = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: evening)))
        func title(_ day: Date) -> String {
            let words = DateFormatter()
            words.locale = Locale(identifier: "en_US")
            words.timeZone = calendar.timeZone
            words.dateFormat = "EEE, MMMM d"
            return words.string(from: day)
        }

        let app = launch(["-dateFormat", "mdy"], environment: ["TZ": zone])
        app.typeKey("d", modifierFlags: .command)
        func day(_ date: Date) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", title(date), title(date))).firstMatch
        }
        XCTAssertTrue(day(evening).waitForExistence(timeout: 20), "Daily notes opens on the evening's day")
        shot(app, "midnight-before")

        // Kore waits behind another app, as a Mac left alone overnight.
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        Thread.sleep(forTimeInterval: max(0, midnight.timeIntervalSinceNow) + 3)
        app.activate()
        XCTAssertTrue(day(midnight).waitForExistence(timeout: 15), "in the morning it shows the new day")
        XCTAssertFalse(day(evening).exists, "and not the one that ended")
        XCTAssertTrue(named(app, "Today").exists, "which is today")
        shot(app, "midnight-after")
    }
}
