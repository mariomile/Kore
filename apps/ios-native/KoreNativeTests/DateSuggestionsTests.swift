import XCTest
@testable import Kore_Native

// Ported from core's indexing/date-suggestions.test.ts: today is Wednesday,
// 1 January 2020, day/month dates and a Monday week start unless a case says
// otherwise.

final class DateSuggestionsTests: XCTestCase {
    private typealias S = DateSuggestions.Suggestion

    private func gen(_ query: String, dayFirst: Bool = true, firstWeekday: Int = 2) -> [S] {
        DateSuggestions.suggestions(query, context: .init(today: "2020-01-01", firstWeekday: firstWeekday, dayFirst: dayFirst))
    }

    func testEmptyOrShort() {
        XCTAssertEqual(gen(""), [])
        XCTAssertEqual(gen("   "), [])
        XCTAssertEqual(gen("to"), [])
    }

    func testRelative() {
        XCTAssertEqual(gen("3 days ago"), [S(date: "2019-12-29", phrase: "3 days ago")])
        XCTAssertEqual(gen("three days ago"), [S(date: "2019-12-29", phrase: "3 days ago")])
        XCTAssertEqual(gen("1"), [S(date: "2020-01-02", phrase: "1 day from now"), S(date: "2020-01-08", phrase: "1 week from now"), S(date: "2020-02-01", phrase: "1 month from now")])
        XCTAssertEqual(gen("one day"), [S(date: "2020-01-02", phrase: "1 day from now"), S(date: "2019-12-31", phrase: "1 day ago")])
        XCTAssertEqual(gen("3 d"), [S(date: "2020-01-04", phrase: "3 days from now"), S(date: "2019-12-29", phrase: "3 days ago")])
        XCTAssertEqual(gen("3 w"), [S(date: "2020-01-22", phrase: "3 weeks from now"), S(date: "2019-12-11", phrase: "3 weeks ago")])
        XCTAssertEqual(gen("17 years"), [])
        XCTAssertEqual(gen("1000 years"), [])
        XCTAssertEqual(gen("December 2"), [S(date: "2020-12-02", phrase: "December 2")])
    }

    func testPhrases() {
        XCTAssertEqual(gen("today"), [S(date: "2020-01-01", phrase: "Today")])
        XCTAssertEqual(gen("yesterday"), [S(date: "2019-12-31", phrase: "Yesterday")])
        XCTAssertEqual(gen("tomorrow"), [S(date: "2020-01-02", phrase: "Tomorrow")])
        XCTAssertEqual(gen("this monday"), [S(date: "2020-01-06", phrase: "This Monday")])
        XCTAssertEqual(gen("next fri"), [S(date: "2020-01-10", phrase: "Next Friday")])
        XCTAssertEqual(gen("mon"), [S(date: "2020-01-06", phrase: "This Monday"), S(date: "2020-01-13", phrase: "Next Monday"), S(date: "2019-12-30", phrase: "Last Monday")])
    }

    func testWeekStart() {
        XCTAssertEqual(gen("this week", firstWeekday: 2).first, S(date: "2019-12-30", phrase: "This Week"))
        XCTAssertEqual(gen("next week", firstWeekday: 2).first, S(date: "2020-01-06", phrase: "Next Week"))
        XCTAssertEqual(gen("this week", firstWeekday: 1).first, S(date: "2019-12-29", phrase: "This Week"))
        XCTAssertEqual(gen("next week", firstWeekday: 1).first, S(date: "2020-01-05", phrase: "Next Week"))
        XCTAssertEqual(gen("this week", firstWeekday: 7).first, S(date: "2019-12-28", phrase: "This Week"))
        XCTAssertEqual(gen("next week", firstWeekday: 7).first, S(date: "2020-01-04", phrase: "Next Week"))
        XCTAssertEqual(gen("this weekend", firstWeekday: 2), [S(date: "2020-01-04", phrase: "This Weekend")])
        XCTAssertEqual(gen("this weekend", firstWeekday: 1), [S(date: "2020-01-04", phrase: "This Weekend")])
        XCTAssertEqual(gen("this weekend", firstWeekday: 7), [S(date: "2020-01-03", phrase: "This Weekend")])
        XCTAssertEqual(gen("this monday", firstWeekday: 1), [S(date: "2020-01-06", phrase: "This Monday")])
    }

    func testTypedDates() {
        XCTAssertEqual(gen("2026-06-19"), [S(date: "2026-06-19", phrase: nil)])
        XCTAssertEqual(gen("2026-02-31"), [])
        XCTAssertEqual(gen("12/10"), [S(date: "2020-10-12", phrase: "12/10"), S(date: "2020-12-10", phrase: "12/10")])
        XCTAssertEqual(gen("12/25", dayFirst: false), [S(date: "2020-12-25", phrase: "12/25")])
        XCTAssertEqual(gen("12/25"), [S(date: "2020-12-25", phrase: "12/25")])
        XCTAssertEqual(gen("1/2", dayFirst: false), [S(date: "2020-01-02", phrase: "1/2"), S(date: "2020-02-01", phrase: "1/2")])
        XCTAssertEqual(gen("23/2/2023"), [S(date: "2023-02-23", phrase: "23/2/2023")])
        XCTAssertEqual(gen("12/25/23", dayFirst: false), [])
        XCTAssertEqual(gen("1/2/99"), [])
    }

    func testMonthNames() {
        XCTAssertEqual(gen("December 2nd"), [S(date: "2020-12-02", phrase: "December 2nd")])
        XCTAssertEqual(gen("2nd December"), [S(date: "2020-12-02", phrase: "2nd December")])
        XCTAssertEqual(gen("Dec 2"), [S(date: "2020-12-02", phrase: "Dec 2")])
        XCTAssertEqual(gen("31th December"), [S(date: "2020-12-31", phrase: "31th December")])
        XCTAssertEqual(gen("March 3 2024"), [S(date: "2024-03-03", phrase: "March 3 2024")])
        XCTAssertEqual(gen("December"), [])
    }
}
