import XCTest
@testable import Kore_Native

/// All notes in groups of days, and the sentence its rows show.
final class DayGroupsTests: XCTestCase {
    private struct Row: Equatable { let name: String, date: Date; var pinned = false }

    private let calendar = Calendar(identifier: .gregorian)
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func groups(_ rows: [Row], now: Date) -> [String] {
        DayGroups.of(rows, now: now, calendar: calendar, date: \.date, pinned: \.pinned)
            .map { "\($0.label): \($0.items.map(\.name).joined(separator: " "))" }
    }

    func testNewestFirstReadsAsDaysThenMonths() {
        let rows = [
            Row(name: "a", date: at(2026, 12, 23, 23)), Row(name: "b", date: at(2026, 12, 23, 0)),
            Row(name: "c", date: at(2026, 12, 22)),
            Row(name: "d", date: at(2026, 12, 21)), Row(name: "e", date: at(2026, 12, 17, 0)),
            Row(name: "f", date: at(2026, 12, 16, 23)), Row(name: "g", date: at(2026, 12, 1, 0)),
            Row(name: "h", date: at(2026, 11, 30)),
            Row(name: "i", date: at(2025, 12, 31)),
        ]
        XCTAssertEqual(groups(rows, now: at(2026, 12, 23, 12)),
                       ["Today: a b", "Yesterday: c", "Last 7 days: d e", "December: f g", "November: h", "December 2025: i"])
    }

    func testAClockAheadIsStillToday() {
        XCTAssertEqual(groups([Row(name: "a", date: at(2026, 12, 25))], now: at(2026, 12, 23)), ["Today: a"])
    }

    func testOldestFirstKeepsItsOrder() {
        let rows = [Row(name: "a", date: at(2026, 11, 2)), Row(name: "b", date: at(2026, 12, 2)), Row(name: "c", date: at(2026, 12, 23))]
        XCTAssertEqual(groups(rows, now: at(2026, 12, 23)), ["November: a", "December: b", "Today: c"])
    }

    func testPinnedNotesLeadUnderTheirOwnName() {
        let rows = [Row(name: "a", date: at(2025, 3, 1), pinned: true), Row(name: "b", date: at(2026, 12, 23))]
        XCTAssertEqual(groups(rows, now: at(2026, 12, 23)), ["Pinned: a", "Today: b"])
    }

    func testNothingIsNoGroup() {
        XCTAssertEqual(groups([], now: at(2026, 12, 23)), [])
    }

    func testARowsSentenceHasNoTags() {
        for (preview, said) in [
            ("#launch Ship the offline map to ten hikers.", "Ship the offline map to ten hikers."),
            ("Cut every word. #writing #type/book", "Cut every word."),
            ("The #book was good.", "The book was good."),
            ("Issue #12 and C# stay.", "Issue #12 and C# stay."),
            ("Read [the page](https://kore.test/a#part) first", "Read [the page](https://kore.test/a#part) first"),
            ("#team, #design", ""),
            ("No tags here", "No tags here"),
        ] { XCTAssertEqual(PreviewLine.withoutTags(preview), said) }
    }
}
