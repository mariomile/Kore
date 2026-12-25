import XCTest
@testable import Kore_Native

/// The day a note holds is the day it is here, whatever day it is in Greenwich.
final class CivilDayTests: XCTestCase {
    private let rome = TimeZone(identifier: "Europe/Rome")!
    private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    func testAfterMidnightInRomeIsAlreadyTheNewDay() {
        // 00:30 on Christmas Day in Rome, still the 24th in Greenwich.
        XCTAssertEqual(CivilDay(moment("2026-12-24T23:30:00Z"), in: rome).stored, "2026-12-25")
        // In summer Rome is two hours ahead: 01:30 on the first of July.
        XCTAssertEqual(CivilDay(moment("2026-06-30T23:30:00Z"), in: rome).stored, "2026-07-01")
    }

    func testAnAfternoonInCaliforniaIsStillToday() {
        // 17:00 on the 24th in Los Angeles, already the 25th in Greenwich.
        XCTAssertEqual(CivilDay(moment("2026-12-25T01:00:00Z"), in: losAngeles).stored, "2026-12-24")
    }

    func testAWrittenDayReadsBackAsItself() throws {
        // Beirut's clocks skip midnight on 29 March 2026: the day still has a start.
        for name in ["Europe/Rome", "America/Los_Angeles", "Pacific/Kiritimati", "Asia/Beirut"] {
            let zone = try XCTUnwrap(TimeZone(identifier: name))
            for text in ["2026-12-25", "2026-03-29", "2028-02-29"] {
                let start = try XCTUnwrap(CivilDay(stored: text)?.start(in: zone))
                XCTAssertEqual(CivilDay(start, in: zone).stored, text, name)
            }
        }
    }

    private func moment(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
}
