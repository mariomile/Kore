import XCTest
@testable import Kore_Native

/// The Incoming backlinks ⋯ sorts (core's backlink-sort.ts).
final class BacklinkSortTests: XCTestCase {
    private func link(_ title: String, mentions: Int, day: Int) -> Backlink {
        Backlink(note: NoteSummary(path: title + ".md", title: title, preview: "", modified: .distantPast, folder: ""), quotes: [],
                 mentions: mentions, date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400))
    }

    func testPickFlipsTheActiveFieldAndStartsOthersNaturally() {
        XCTAssertEqual(BacklinkSort.pick("date-desc", .date), "date-asc")
        XCTAssertEqual(BacklinkSort.pick("date-asc", .date), "date-desc")
        XCTAssertEqual(BacklinkSort.pick("date-desc", .title), "title-asc")
        XCTAssertEqual(BacklinkSort.pick("title-asc", .mentions), "mentions-desc")
    }

    func testSorted() {
        let a = link("Alpha", mentions: 1, day: 3), b = link("beta", mentions: 4, day: 1), c = link("Gamma", mentions: 2, day: 2)
        XCTAssertEqual(BacklinkSort.sorted([a, b, c], by: "date-desc").map(\.note.title), ["Alpha", "Gamma", "beta"])
        XCTAssertEqual(BacklinkSort.sorted([c, b, a], by: "title-asc").map(\.note.title), ["Alpha", "beta", "Gamma"])
        XCTAssertEqual(BacklinkSort.sorted([a, b, c], by: "mentions-desc").map(\.note.title), ["beta", "Gamma", "Alpha"])
        XCTAssertEqual(BacklinkSort.sorted([a, b, c], by: "mentions-asc").map(\.note.title), ["Alpha", "Gamma", "beta"])
    }

    /// A day is listed by the name it shows, not by its file's.
    func testDaysSortByTheirShownName() {
        let day = link("2025-12-22", mentions: 1, day: 1), note = link("Alpha", mentions: 1, day: 2)
        XCTAssertEqual(day.note.sourceTitle, DatePrefs.dayLabel(try! XCTUnwrap(NoteSummary.day(titled: "2025-12-22"))))
        XCTAssertEqual(BacklinkSort.sorted([day, note], by: "title-asc").map(\.note.title), ["Alpha", "2025-12-22"])
    }

    func testARowsDetailIsItsDateOrItsCount() {
        let note = link("Alpha", mentions: 1, day: 3)
        XCTAssertEqual(note.detail(sortedBy: .date, isDaily: false), DatePrefs.shortDate(note.date))
        XCTAssertNil(note.detail(sortedBy: .title, isDaily: true), "its name is its date")
        XCTAssertEqual(note.detail(sortedBy: .mentions, isDaily: true), "1 mention")
        XCTAssertEqual(link("Beta", mentions: 4, day: 1).detail(sortedBy: .mentions, isDaily: false), "4 mentions")
    }
}
