import XCTest
@testable import Kore_Native

/// The month view's day tiles (core's day-digests.ts), read from files.
final class DayDigestTests: XCTestCase {
    func testAMeetingIsOnFromItsStartUntilItsEnd() {
        let start = Date(timeIntervalSince1970: 1_000), end = Date(timeIntervalSince1970: 4_000)
        func moment(_ at: TimeInterval) -> DayMoment { DayMoment(start: start, end: end, at: Date(timeIntervalSince1970: at)) }
        XCTAssertEqual(moment(999), .ahead)
        XCTAssertEqual(moment(1_000), .now)
        XCTAssertEqual(moment(3_999), .now)
        XCTAssertEqual(moment(4_000), .past)
    }

    func testAnEmptyWeekAsksForWordsUntilItIsOver() {
        let now = Date(timeIntervalSince1970: 1_798_027_200) // Wed 23 Dec 2026
        let week = IsoWeek(date: now)
        XCTAssertEqual(week.key, "2026-W52")
        XCTAssertEqual(week.prompt(now: now), "What matters this week?")
        XCTAssertEqual(week.adding(weeks: 1).prompt(now: now), "What matters this week?")
        XCTAssertEqual(week.adding(weeks: -1).prompt(now: now), "Nothing written this week")
    }

    func testDigestsCountTheDailyItsTasksDueTasksAndNotesMade() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let layout = DailyLayout.load(root: root)
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let iso = TaskDates.iso
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write(layout.path(for: today), "Coffee with Ada.\n\n- [x] Budget\n- [ ] Brief\n- [-] Launch\n")
        try write("Projects/Atlas.md", "---\ncreated: \(iso.string(from: today))T09:00\n---\n# Atlas\n")
        try write("Projects/Old.md", "---\ndate: 2001-01-01\n---\n# Old\n")
        let due = TaskItem(notePath: "Projects/Atlas.md", offset: 0, raw: "- [ ] Ship [[\(iso.string(from: tomorrow))]]", text: "Ship", noteTitle: "Atlas", noteModified: .now)
        let notes = [NoteSummary(path: "Projects/Atlas.md", title: "Atlas", preview: "", modified: .now, folder: "Projects"),
                     NoteSummary(path: "Projects/Old.md", title: "Old", preview: "", modified: .now, folder: "Projects"),
                     NoteSummary(path: layout.path(for: today), title: "Today", preview: "", modified: .now, folder: "")]
        let d = vault.dayDigests([today, tomorrow], layout: layout, openTasks: [due], notes: notes)
        XCTAssertEqual(d[today]?.preview, "Coffee with Ada. Budget Brief Launch")
        XCTAssertEqual(d[today]?.tasksDone, 1)
        XCTAssertEqual(d[today]?.tasksTotal, 2)
        XCTAssertEqual(d[today]?.notesMade, 1, "a daily note is not a note made")
        XCTAssertEqual(d[tomorrow]?.tasksDue, 1)
        XCTAssertEqual(d[tomorrow]?.hasNote, false)
    }

    func testADaySaysWhatIsDoneThenDueOrOpenThenMade() {
        let day = DayDigest(date: .now, tasksDone: 2, tasksTotal: 5, notesMade: 1, hasNote: true)
        XCTAssertEqual(day.marks.map(\.words), ["2 done", "3 open", "1 note"])
        XCTAssertEqual(DayDigest(date: .now, tasksTotal: 3, tasksDue: 4, notesMade: 2).marks.map(\.words), ["4 due", "2 notes"], "due tasks stand for the open ones")
        XCTAssertEqual(DayDigest(date: .now, hasNote: true).marks, [])
    }

    func testAMonthAddsUpInOneSentence() {
        let days = [DayDigest(date: .now, preview: "Coffee", tasksDone: 1), DayDigest(date: .now, tasksDone: 1, notesMade: 1)]
        XCTAssertEqual(days.monthSentence, "1 day written, 2 tasks done, 1 note made")
        XCTAssertEqual([DayDigest]().monthSentence, "0 days written, 0 tasks done, 0 notes made")
    }

    func testMonthGridIsWholeWeeks() {
        let dec = DateComponents(calendar: .current, year: 2026, month: 12, day: 15).date!
        let weeks = MonthGrid.weeks(of: dec)
        XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })
        XCTAssertTrue(weeks.flatMap { $0 }.contains { Calendar.current.component(.day, from: $0) == 31 && Calendar.current.component(.month, from: $0) == 12 })
        XCTAssertEqual(Calendar.current.component(.weekday, from: weeks[0][0]), DatePrefs.calendar.firstWeekday)
    }

    /// A page asks its prompt until something is written under its title.
    func testAnEmptyPageAsksItsPrompt() {
        for text in ["", "- ", "# Week 51\n\n- [ ] ", "---\ntype: week\n---\n", "---\ntype: week\n---\n\n- "] {
            XCTAssertTrue(NoteText.asksPrompt(text as NSString), text)
        }
        for text in ["words", "words ", "- one\n- ", "# Week 51", "# Week 51 ", "- [x] ", "---\ntype: week\n---\nwords\n"] {
            XCTAssertFalse(NoteText.asksPrompt(text as NSString), text)
        }
    }

    /// Each half names what it needs: the month when it changes, the year when it does.
    func testAWeeksDatesNameEveryMonthAndYearInThem() throws {
        func range(_ day: String) throws -> String {
            IsoWeek(date: try XCTUnwrap(CivilDay(stored: day)?.start())).range
        }
        for (day, words) in [("2026-12-09", ["7", "13", "2026"]), ("2026-10-01", ["28", "4", "2026"]), ("2026-12-31", ["28", "3", "2026", "2027"])] {
            let range = try range(day)
            let numbers = range.split { !$0.isNumber }.map(String.init)
            XCTAssertEqual(numbers.sorted(), words.sorted(), range)
        }
    }
}
