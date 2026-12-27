import XCTest
@testable import Kore_Native

/// What Kore notifies about the tasks due, and when.
final class TaskReminderTests: XCTestCase {
    private var saved: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var now: Date { at("2026-06-10", 8) }

    override func setUp() {
        saved = DatePrefs.defaults
        DatePrefs.defaults = UserDefaults(suiteName: "reminders-\(UUID().uuidString)")!
        DatePrefs.taskReminders = true
    }

    override func tearDown() { DatePrefs.defaults = saved }

    private func at(_ day: String, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: TaskDates.iso.date(from: day)!)!
    }

    private func task(_ words: String, offset: Int = 0) -> TaskItem {
        TaskItem(notePath: "Plan.md", offset: offset, raw: "[ ] \(words)", text: TaskText.plain(words), noteTitle: "Plan", noteModified: .distantPast)
    }

    private func ahead(_ tasks: [TaskItem], now: Date? = nil) -> [TaskReminder] {
        TaskReminder.ahead(for: tasks, now: now ?? self.now, calendar: calendar)
    }

    func testATaskWithATimeRingsThenTheSoonestFirst() {
        let found = ahead([task("Call Ada [[2026-06-11]] @15:00", offset: 1), task("Ship [[2026-06-10]] @9:30", offset: 2),
                           task("Gone [[2026-06-10]] @7:00", offset: 3), task("Some day", offset: 4)])
        XCTAssertEqual(found.map(\.body), ["Ship · 09:30", "Call Ada · 15:00"])
        XCTAssertEqual(found.map(\.fire), [at("2026-06-10", 9, 30), at("2026-06-11", 15)])
        XCTAssertEqual(Set(found.map(\.id)).count, 2)
    }

    func testTheMorningLineCountsTheDaysTasksAndTheLateOnes() {
        let tasks = [task("Late [[2026-06-01]]", offset: 1), task("Today [[2026-06-10]]", offset: 2),
                     task("Tomorrow [[2026-06-11]]", offset: 3)]
        XCTAssertEqual(ahead(tasks), [TaskReminder(id: "summary", fire: at("2026-06-10", 9), title: "2 tasks due", body: "Late · Today")])
        // Past 9:00 it is the next morning's, with that day's tasks.
        XCTAssertEqual(ahead(tasks, now: at("2026-06-10", 10)),
                       [TaskReminder(id: "summary", fire: at("2026-06-11", 9), title: "3 tasks due", body: "Late · Today · Tomorrow")])
    }

    func testTheSystemsLimitKeepsTheSoonestAndTheMorningLine() {
        let timed = (0..<80).map { task("Task \($0) [[2026-06-11]] @\(10 + $0 / 60):\(String(format: "%02d", $0 % 60))", offset: $0) }
        let found = ahead(timed.reversed() + [task("Today [[2026-06-10]]", offset: 99)])
        XCTAssertLessThanOrEqual(found.count, 64)
        XCTAssertEqual(found.first?.body, "Task 0 · 10:00")
        XCTAssertEqual(found.last?.id, "summary")
    }

    func testNothingComesWhileTheSettingIsOff() {
        DatePrefs.taskReminders = false
        XCTAssertTrue(ahead([task("Ship [[2026-06-10]] @9:30")]).isEmpty)
    }

    func testATaskWithoutWordsSaysItsTime() {
        XCTAssertEqual(TaskReminder.body(words: "Call Ada", time: "15:00"), "Call Ada · 15:00")
        XCTAssertEqual(TaskReminder.body(words: "  ", time: "15:00"), "Open task at 15:00")
    }
}
