import XCTest

/// End-to-end flows on the real app (Mario 2026-12-18: no release without
/// them): the built app, a vault on disk, mouse and keys as a person uses
/// them. CI passes the vault as `TEST_RUNNER_KORE_UITEST_VAULT`.
class KoreFlowTestCase: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// `extra`: more launch arguments (`-KoreDemoEvents`: three meetings a day).
    func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        XCTAssertFalse(vault.isEmpty, "KORE_UITEST_VAULT names the test vault")
        app.launchArguments = ["-KoreVaultPath", vault, "-ApplePersistenceIgnoreState", "YES"] + extra
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the window opens")
        return app
    }

    func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }
}

final class DailyFlowUITests: KoreFlowTestCase {
    /// On this day opened on a short daily: the page scrolls until the
    /// card's last line shows; a day forward and back, it is still there and
    /// still reachable. (Before: the card hung past the page's end, and came
    /// back empty after a day step.)
    func testOnThisDayOpensScrollsToItsEndAndSurvivesADayStep() {
        let app = launch()
        let toggle = app.descendants(matching: .any)["onThisDay.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "On this day shows on today's daily")
        toggle.click()
        assertCardEndReachable(app, "open")

        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        sleep(2)
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), "On this day comes back with the day")
        assertCardEndReachable(app, "after-day-step")
    }

    /// Scrolls the page to its end and checks the card's last line is inside
    /// the window, not cut off below it.
    private func assertCardEndReachable(_ app: XCUIApplication, _ step: String) {
        let window = app.windows.firstMatch
        let content = app.descendants(matching: .any)["onThisDay.content"]
        XCTAssertTrue(content.waitForExistence(timeout: 15), "the card's list shows (\(step))")
        let scroll = app.scrollViews["page.scroll"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 10), "the page scrolls (\(step))")
        for _ in 0..<12 where content.frame.maxY > window.frame.maxY + 1 {
            scroll.scroll(byDeltaX: 0, deltaY: -1500)
        }
        if content.frame.maxY > window.frame.maxY + 1 {
            // The other wheel sign, should this macOS read it the other way.
            for _ in 0..<12 where content.frame.maxY > window.frame.maxY + 1 { scroll.scroll(byDeltaX: 0, deltaY: 1500) }
        }
        shot(app, "on-this-day-\(step)")
        print("[e2e] on this day \(step): card \(content.frame) window \(window.frame)")
        XCTAssertGreaterThan(content.frame.height, 40, "the opened card has its list (\(step))")
        XCTAssertLessThanOrEqual(content.frame.maxY, window.frame.maxY + 1, "the card's end can be scrolled to (\(step))")
    }
}

/// A meeting from the calendar into the daily (add-meeting-dialog.tsx): the
/// pill opens Add event, and Add to daily note writes it under Meetings.
final class EventFlowUITests: KoreFlowTestCase {
    func testAnEventPillAddsTheMeetingToTheDaily() {
        let app = launch(["-KoreDemoEvents"])
        app.descendants(matching: .any)["sidebar.nav.Pencil"].firstMatch.click()
        let pill = app.buttons.matching(NSPredicate(format: "label CONTAINS '1:1'")).firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 30), "the day shows its meetings")
        pill.click()
        XCTAssertTrue(app.staticTexts["Add event"].firstMatch.waitForExistence(timeout: 5), "a meeting with no note opens Add event")
        let backlink = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Create backlinked note'")).firstMatch
        XCTAssertTrue(backlink.exists, "the sheet offers the backlinked note")
        shot(app, "add-event")
        app.buttons["Add to daily note"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Add event"].firstMatch.waitForNonExistence(timeout: 10), "the sheet closes once written")
        let written = app.textViews.matching(NSPredicate(format: "value CONTAINS '1:1'")).firstMatch
        let shown = written.waitForExistence(timeout: 10)
        shot(app, "add-event-written")
        if !shown { print("[e2e] daily text views: \(app.textViews.allElementsBoundByIndex.map { String(describing: $0.value).prefix(200) })") }
        XCTAssertTrue(shown, "the meeting is in the daily note")
    }
}
