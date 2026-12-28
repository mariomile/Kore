import XCTest
@testable import Kore_Native

/// What Memory says about an agent's session and what it left behind.
final class MemoryWordsTests: XCTestCase {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 18))!
    private let isoTime = ISO8601DateFormatter()

    private func at(_ day: Int, _ hour: Int, _ minute: Int) -> String {
        isoTime.string(from: Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!)
    }

    private func session(_ started: String?, minutes: Int? = nil, touched: [String] = []) -> MemoryEpisode {
        MemoryEpisode(path: "System/memory/episodes/a.md", title: "Planned the guide", summary: "", agent: "claude-code", started: started,
                      ended: nil, durationMin: minutes, touched: touched, learned: [], runKeys: [])
    }

    func testASessionSaysWhoWhenAndHowLong() {
        XCTAssertEqual(MemoryWords.meta(session(at(23, 17, 35), minutes: 35), now: now), "Claude Code, today at 5:35pm, 35 min")
        XCTAssertEqual(MemoryWords.meta(session(at(22, 9, 5)), now: now), "Claude Code, yesterday at 9:05am")
        XCTAssertEqual(MemoryWords.meta(session(at(4, 9, 5)), now: now), "Claude Code, Dec 4 at 9:05am")
        XCTAssertEqual(MemoryWords.meta(session(nil), now: now), "Claude Code")
        XCTAssertEqual(MemoryWords.row(session(at(23, 17, 35), touched: ["A.md", "B.md"])), "Claude Code, 5:35pm, 2 notes")
        XCTAssertEqual(MemoryWords.row(session(at(23, 17, 35), touched: ["A.md"])), "Claude Code, 5:35pm, 1 note")
    }

    func testWhatWaitsSaysWhatItIsAndWhereItGoes() {
        func entry(_ kind: String, _ target: String) -> MemoryTransit {
            MemoryTransit(path: "a.md", agent: "codex", kind: kind, text: "x", target: target, since: nil)
        }
        XCTAssertEqual(MemoryWords.waiting(entry("fact", "[[People/Ada Lovelace]]")), "A fact from Codex, for Ada Lovelace")
        XCTAssertEqual(MemoryWords.waiting(entry("observation", "preferences")), "A preference from Codex, for preferences")
        XCTAssertEqual(MemoryWords.waiting(entry("idea", "?")), "An idea from Codex")
    }

    func testAnOpenLoopSaysWhoItWaitsFor() {
        func loop(_ status: String, owner: String?, state: String? = nil) -> MemoryLoop {
            MemoryLoop(id: "loop-1", title: "x", status: status, opened: nil, resurface: nil, owner: owner, state: state)
        }
        XCTAssertEqual(MemoryWords.waitsFor(loop("waiting-user", owner: "user")), "Waiting on you")
        XCTAssertEqual(MemoryWords.waitsFor(loop("open", owner: "claude-code", state: "in-progress")), "Claude Code, In progress")
        XCTAssertNil(MemoryWords.waitsFor(loop("open", owner: "user", state: "open")))
    }

    func testDaysReadAsPeopleWriteThem() {
        XCTAssertEqual(MemoryWords.day("2026-12-28", now: now), "Dec 28")
        XCTAssertEqual(MemoryWords.day("2027-01-04", now: now), "Jan 4, 2027")
        XCTAssertEqual(MemoryWords.day("soon", now: now), "soon")
        XCTAssertNil(MemoryWords.day(nil, now: now))
        XCTAssertEqual(MemoryWords.moment(at(23, 17, 36), now: now), "Today, 5:36pm")
        XCTAssertEqual(MemoryWords.moment(at(21, 3, 0), now: now), "Dec 21, 3:00am")
        XCTAssertEqual(MemoryWords.moment("2026-12-21T03:00", now: now), "2026-12-21 03:00")
    }

    func testALineGoesOneNewlineUnderTheFilesLast() {
        for end in ["", "\n", "\n\n", "  \n"] {
            XCTAssertEqual(MemoryWriter.endingInNewline("- One" + end) + "- Two\n", "- One\n- Two\n", end.debugDescription)
        }
    }
}
