import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// The calendar a date is picked on: its six weeks, and its keys.
@MainActor final class DateFieldTests: XCTestCase {
    private func day(_ text: String) throws -> Date { try XCTUnwrap(NoteProperties.isoDay.date(from: text)) }

    func testEveryMonthIsSixWholeWeeks() throws {
        for first in 1...7 {
            var calendar = Calendar(identifier: .gregorian)
            calendar.firstWeekday = first
            // February 2027 fills four weeks from a Monday, August 2026 six.
            for month in ["2027-02-10", "2026-08-31", "2026-12-23"] {
                let weeks = DateField.weeks(of: try day(month), calendar: calendar), days = weeks.flatMap { $0 }
                XCTAssertEqual(weeks.map(\.count), Array(repeating: 7, count: 6))
                XCTAssertEqual(calendar.component(.weekday, from: days[0]), first)
                XCTAssertTrue(days.contains(try day(month)))
                XCTAssertEqual(Set(days).count, 42, "no day twice")
            }
        }
    }

    func testTheArrowsWalkTheDaysAndReturnPicks() async throws {
        var picked: Date?, closed = 0
        let field = DateField(day: try day("2026-12-31"), pick: { picked = $0 }, clear: {}, close: { closed += 1 })
        let window = LiveWindow.make(field, size: NSSize(width: 280, height: 340), in: self)
        try await LiveWindow.live(0.4)
        // Into January, a week down, a day back.
        try LiveWindow.type(LiveWindow.right + LiveWindow.down + LiveWindow.left, in: window)
        try await LiveWindow.live(0.3)
        XCTAssertNil(picked, "walking picks nothing")
        try LiveWindow.type("\r", in: window)
        try await LiveWindow.live(0.3)
        XCTAssertEqual(picked.map(NoteProperties.isoDay.string), "2027-01-07")
        XCTAssertEqual(closed, 1)
    }
}
