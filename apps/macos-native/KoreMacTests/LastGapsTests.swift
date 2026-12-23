import AppKit
import XCTest
@testable import Kore_Native

/// The rules behind the last things taken over from Tauri: the pages behind
/// an arrow, the days a carried block can go to, and a tagged line's link.
@MainActor
final class LastGapsTests: XCTestCase {
    func testSeveralPagesBackAtOnceKeepTheOnesBetween() {
        var tab = MacTab(route: .today)
        for route in [MacRoute.chat, .tasks, .note("a.md")] { tab.visit(route) }
        tab.goBack(2)
        XCTAssertEqual(tab.route, .chat)
        XCTAssertEqual(tab.back, [.today])
        XCTAssertEqual(tab.forward, [.note("a.md"), .tasks], "the nearest last")
        tab.goForward(2)
        XCTAssertEqual(tab.route, .note("a.md"))
        XCTAssertEqual(tab.back, [.today, .chat, .tasks])
        tab.goBack(9)
        XCTAssertEqual(tab.route, .note("a.md"), "further than the first page goes nowhere")
    }

    func testTheSidebarOffersThisWeekAndTheFourAfter() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        calendar.firstWeekday = 2
        let wednesday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2031, month: 3, day: 26, hour: 15)))
        let days = SidebarDayDrop.comingWeeks(from: wednesday, calendar: calendar).flatMap { $0 }.map { calendar.dateComponents([.month, .day], from: $0) }
        XCTAssertEqual(days.count, 35)
        XCTAssertEqual(days.first, DateComponents(month: 3, day: 24))
        // Past the night the clocks change, every day is still there once.
        XCTAssertEqual(days[6], DateComponents(month: 3, day: 30))
        XCTAssertEqual(days[7], DateComponents(month: 3, day: 31))
        XCTAssertEqual(days.last, DateComponents(month: 4, day: 27))
    }

    func testTheDayUnderThePointerIsItsShareOfTheGrid() {
        let weeks = SidebarDayDrop.comingWeeks(from: .now, calendar: .current)
        let catcher = DayCatcher.Catcher(frame: NSRect(x: 0, y: 0, width: 210, height: 160))
        catcher.weeks = weeks
        XCTAssertEqual(catcher.day(at: NSPoint(x: 1, y: 1)), weeks[0][0])
        XCTAssertEqual(catcher.day(at: NSPoint(x: 209, y: 33)), weeks[1][6])
        XCTAssertEqual(catcher.day(at: NSPoint(x: 95, y: 159)), weeks[4][3])
        XCTAssertNil(catcher.day(at: NSPoint(x: 95, y: 161)))
    }

    func testABlockStaysOnItsOwnDay() {
        let drop = MacDayDrop(), today = Calendar.current.startOfDay(for: .now)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
        drop.begin(from: .now)
        XCTAssertFalse(drop.aim(at: today))
        XCTAssertFalse(drop.land())
        XCTAssertNil(drop.end())
        drop.begin(from: .now)
        XCTAssertTrue(drop.aim(at: tomorrow))
        XCTAssertTrue(drop.land())
        XCTAssertEqual(drop.end(), tomorrow)
        XCTAssertFalse(drop.active)
        XCTAssertNil(drop.end(), "told once")
    }

    func testATaskComesDueOnTheDayItGoesTo() throws {
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2031, month: 3, day: 5)))
        let moved = DayMove.block("\t- [ ] Pay the rent [[2031-03-01]]\n\t\t- by bank\n", for: day)
        XCTAssertEqual(moved, "- [ ] Pay the rent [[2031-03-05]]\n\t- by bank\n")
        XCTAssertEqual(DayMove.block("Just words", for: day), "Just words\n")
        XCTAssertEqual(DayMove.words(of: "- [ ] Pay the rent\n\t- by bank"), "Pay the rent")
    }

    /// A title already taken got a numbered file: the link opens that one and
    /// reads as the title.
    func testATaggedLineLinksTheNoteItMade() {
        let line = TagLineConversion.convert(line: "- Lunch with Sam #meeting", tag: "meeting")
        XCTAssertEqual(TagLineConversion.link(line, to: "notes/Lunch with Sam.md").line, "- [[Lunch with Sam]] #meeting")
        XCTAssertEqual(TagLineConversion.link(line, to: "notes/Lunch with Sam 2.md").line, "- [[Lunch with Sam 2|Lunch with Sam]] #meeting")
    }
}
