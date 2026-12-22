import XCTest
@testable import Kore_Native

/// The month view's day tiles (core's day-digests.ts), read from files.
final class DayDigestTests: XCTestCase {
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

    func testMonthGridIsWholeWeeks() {
        let dec = DateComponents(calendar: .current, year: 2026, month: 12, day: 15).date!
        let weeks = MonthGrid.weeks(of: dec)
        XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })
        XCTAssertTrue(weeks.flatMap { $0 }.contains { Calendar.current.component(.day, from: $0) == 31 && Calendar.current.component(.month, from: $0) == 12 })
        XCTAssertEqual(Calendar.current.component(.weekday, from: weeks[0][0]), DatePrefs.calendar.firstWeekday)
    }
}
