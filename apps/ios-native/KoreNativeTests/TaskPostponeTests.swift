import XCTest
@testable import Kore_Native

/// The days a task's row can be dropped on, and how far the finger goes for each.
final class TaskPostponeTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func stops(due: Int? = nil, time: String? = nil, now: Date) -> [TaskPostpone] {
        TaskPostpone.stops(due: due.map { date($0) }, time: time, now: now, calendar: calendar)
    }

    // MARK: The row it leaves

    private func task(_ offset: Int, _ raw: String) -> TaskItem {
        TaskItem(notePath: "List.md", offset: offset, raw: raw, text: raw, noteTitle: "List", noteModified: .distantPast)
    }

    /// Ticked rows stay where they were, each under the one it was under.
    func testATickedRowStaysInItsPlace() {
        let rows = (0..<4).map { task($0, "[ ] \($0)") }
        let states = [rows[1].id: RowState(tick: .init(task: rows[1], above: rows[0].id)), rows[2].id: RowState(tick: .init(task: rows[2], above: rows[1].id))]
        XCTAssertEqual(RowState.rows([rows[0], rows[3]], states), rows)
    }

    /// What is done to one row says nothing of another: with a tick's list and
    /// a move's apart, taking one back showed all the others again.
    func testARowThatLeftHidesUntilItsNoteIsRead() {
        let one = task(0, "[ ] one"), two = task(9, "[ ] two"), dated = task(0, "[ ] one [[2026-12-31]]")
        var states = [one.id: RowState(left: one, isFlying: true), two.id: RowState(left: two)]
        XCTAssertEqual(RowState.rows([one, two], states), [])
        states[two.id]?.left = nil
        XCTAssertEqual(RowState.rows([one, two], states), [two], "only the one taken back")
        XCTAssertEqual(RowState.rows([dated], states), [], "still on its way")
        states[one.id]?.isFlying = false
        XCTAssertEqual(RowState.rows([one, two], states), [two], "listed as it was")
        XCTAssertEqual(RowState.rows([dated], states), [dated], "its note was read")
        XCTAssertEqual(RowState.settled(states, in: [one, two]), [one.id: RowState(left: one)])
        XCTAssertEqual(RowState.settled(states, in: [dated, two]), [:])
    }

    // 30 December 2026 is a Wednesday.
    func testTheNearestDaysComeFirst() {
        let found = stops(now: date(30, 10))
        XCTAssertEqual(found.map(\.id), [.tonight, .tomorrow, .monday, .pick])
        XCTAssertEqual(found.map(\.day), [date(30), date(31), calendar.date(byAdding: .day, value: 5, to: date(30)), nil])
        XCTAssertEqual(found.map(\.time), ["19:00", nil, nil, nil])
    }

    func testADayTheTaskHasOrThatIsOverIsNoStop() {
        XCTAssertEqual(stops(now: date(30, 19)).map(\.id), [.tomorrow, .monday, .pick], "the evening began")
        XCTAssertEqual(stops(due: 30, time: "20:00", now: date(30, 10)).map(\.id), [.tomorrow, .monday, .pick], "it is tonight already")
        XCTAssertEqual(stops(due: 30, time: "09:00", now: date(30, 10)).map(\.id), [.tonight, .tomorrow, .monday, .pick])
        XCTAssertEqual(stops(due: 31, now: date(30, 10)).map(\.id), [.tonight, .monday, .pick])
        XCTAssertEqual(stops(now: date(27, 10)).map(\.id), [.tonight, .tomorrow, .pick], "on a Sunday, Monday is tomorrow")
        XCTAssertEqual(stops(now: date(28, 10))[2].day, calendar.date(byAdding: .day, value: 7, to: date(28)), "on a Monday, the next one")
    }

    func testWhereATaskShowsOnceMoved() {
        let now = date(30, 10)
        func home(_ day: Int, _ view: TaskView, working: Bool = false) -> TaskPostpone.Home {
            TaskPostpone.home(of: date(day), working: working, in: view, now: now, calendar: calendar)
        }
        XCTAssertEqual(home(30, .today), .group("today"))
        XCTAssertEqual(home(31, .today), .view(.upcoming))
        XCTAssertEqual(home(31, .today, working: true), .group("today"), "an agent's task under way stays in Today")
        XCTAssertEqual(home(31, .upcoming, working: true), .group("2026-12-31"))
        XCTAssertEqual(home(31, .upcoming), .group("2026-12-31"))
        XCTAssertEqual(home(30, .upcoming), .view(.today))
        XCTAssertEqual([home(30, .all), home(31, .all)], [.group("current"), .group("upcoming")])
        XCTAssertEqual(home(31, .inbox), .view(.upcoming))
        XCTAssertEqual(home(31, .projects), .here)
    }

    /// The group a move names is the one the view then lists it in.
    func testTheViewsListItThere() {
        let now = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: .now)!
        for stop in TaskPostpone.stops(due: nil, time: nil, now: now) {
            guard let day = stop.day else { continue }
            let task = TaskItem(notePath: "Plan.md", offset: 0, raw: "[ ] Call Ada [[\(TaskDates.iso.string(from: day))]]", text: "Call Ada", noteTitle: "Plan", noteModified: .now)
            for view in [TaskView.today, .upcoming, .all] {
                let groups = view.groups([task], layout: .standard, now: now, projects: .none).map(\.id)
                switch TaskPostpone.home(of: day, in: view, now: now) {
                case .group(let id): XCTAssertEqual(groups, [id], "\(stop.title) in \(view)")
                case .view(let other): XCTAssertEqual([groups.count, other.groups([task], layout: .standard, now: now, projects: .none).count], [0, 1], "\(stop.title) in \(view)")
                case .here: XCTFail("\(view) goes by days")
                }
            }
        }
    }

    /// Today lists an agent's task under way whatever its day: that is where the move says it stays.
    func testAWorkingTaskStaysInTodayWhateverItsDay() {
        let now = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: .now)!
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let task = TaskItem(notePath: "Plan.md", offset: 0, raw: "[/] Call Ada @claude [[\(TaskDates.iso.string(from: tomorrow))]]", text: "Call Ada @claude", noteTitle: "Plan", noteModified: .now)
        XCTAssertEqual(TaskView.today.groups([task], layout: .standard, now: now, projects: .none).map(\.id), ["today"])
        XCTAssertEqual(TaskPostpone.home(of: tomorrow, working: task.assignee != nil && task.isInProgress, in: .today, now: now), .group("today"))
    }

    func testTheRowFollowsTheFingerThenReachesEveryStop() {
        XCTAssertEqual(TaskPostpone.slide(-20, room: 200, stops: 4), 0)
        XCTAssertEqual(TaskPostpone.slide(40, room: 200, stops: 4), 40, "with the finger up to the first stop")
        for room in stride(from: CGFloat(190), through: 380, by: 10) {
            let far = TaskPostpone.slide(room, room: room, stops: 4)
            XCTAssertEqual(TaskPostpone.index(at: far, of: 4), 3, "from \(room) points off the edge the last one is reached")
            let steps = stride(from: CGFloat(0), through: room, by: 1).map { TaskPostpone.slide($0, room: room, stops: 4) }
            XCTAssertEqual(steps, steps.sorted(), "it never goes back")
        }
        XCTAssertNil(TaskPostpone.index(at: 63, of: 4))
        XCTAssertEqual(TaskPostpone.index(at: 64, of: 4), 0)
    }
}
