import XCTest
@testable import Kore_Native

// Tasks: the Projects view (task-views.ts), due times (task-due.ts) and
// their reminders.

final class TaskViewTests: XCTestCase {
    private let layout = DailyLayout.load(root: URL(fileURLWithPath: "/nonexistent-kore-vault"))
    private let now = Date()

    private func task(_ path: String, _ raw: String, offset: Int = 0, modified: Double = 0) -> TaskItem {
        TaskItem(notePath: path, offset: offset, raw: raw, text: TaskText.plain(String(raw.dropFirst(3))),
                 noteTitle: ((path as NSString).lastPathComponent as NSString).deletingPathExtension,
                 noteModified: Date(timeIntervalSince1970: modified))
    }

    private var today: String { layout.path(for: now) }
    private var yesterday: String { layout.path(for: now.addingTimeInterval(-86_400)) }

    // MARK: Projects

    func testFolderNotesAreProjects() {
        XCTAssertTrue(TaskProjects.isFolderNote("Projects/Kore/Kore.md"))
        XCTAssertFalse(TaskProjects.isFolderNote("Projects/Kore/Plan.md"))
        XCTAssertFalse(TaskProjects.isFolderNote("Kore.md"))
    }

    func testANoteUnderAProjectFolderGroupsUnderTheProject() {
        let notes = ["Projects/Kore/Kore.md", "Projects/Kore/Plan.md", "Solo.md"]
        let tasks = [task("Projects/Kore/Plan.md", "[ ] ship it", modified: 2), task("Projects/Kore/Kore.md", "[ ] brief", modified: 1), task("Solo.md", "[ ] alone", modified: 3)]
        let projects = TaskProjects.build(tasks: tasks, paths: notes) { _ in nil }
        let groups = TaskView.projects.groups(tasks, layout: layout, projects: projects)
        XCTAssertEqual(groups.map(\.title), ["Solo", "Kore"], "the newest first")
        XCTAssertEqual(groups[1].notePath, "Projects/Kore/Kore.md", "the header opens the folder note")
        XCTAssertEqual(groups[1].tasks.count, 2, "both notes' tasks")
    }

    func testADailyTaskThatLinksAProjectJoinsIt() {
        let notes = ["Projects/Kore/Kore.md", "People/Ada.md"]
        let linking = task(today, "[ ] call Ada about [[Kore]]")
        let person = task(today, "[ ] ping [[Ada]]", offset: 40)
        let dueStamp = task(today, "[ ] pay [[2026-12-10]]", offset: 80)
        let bare = task(today, "[ ] nothing", offset: 120)
        let tasks = [linking, person, dueStamp, bare]
        let resolve: (String) -> String? = { ["Kore": "Projects/Kore/Kore.md", "Ada": "People/Ada.md"][$0] }
        let projects = TaskProjects.build(tasks: tasks, paths: notes, resolve: resolve)
        let groups = TaskView.projects.groups(tasks, layout: layout, projects: projects)
        XCTAssertEqual(groups.map(\.title), ["Kore"], "only a link into a project counts; a person, a date or no link does not")
        XCTAssertEqual(groups.first?.tasks.map(\.id), [linking.id])
    }

    func testAProjectListsItsOwnTasksBeforeLinkedOnes() {
        let notes = ["Projects/Kore/Kore.md"]
        let own = task("Projects/Kore/Kore.md", "[ ] own", modified: 1)
        let fromToday = task(today, "[ ] today [[Kore]]")
        let fromYesterday = task(yesterday, "[ ] yesterday [[Kore]]")
        let tasks = [fromYesterday, fromToday, own]
        let projects = TaskProjects.build(tasks: tasks, paths: notes) { _ in "Projects/Kore/Kore.md" }
        let group = TaskView.projects.groups(tasks, layout: layout, projects: projects).first
        XCTAssertEqual(group?.tasks.map(\.id), [own.id, fromToday.id, fromYesterday.id])
    }

    func testWithoutProjectNotesARegularNoteIsItsOwnProject() {
        let tasks = [task("Notes/A.md", "[ ] a"), task(today, "[ ] daily")]
        let groups = TaskView.projects.groups(tasks, layout: layout, projects: .none)
        XCTAssertEqual(groups.map(\.title), ["A"], "a daily note's task is not a project's")
    }

    // MARK: Due time

    func testDueTimeIsReadSetAndRemoved() {
        let line = "- [ ] call Ada [[2026-12-10]] @9:05"
        XCTAssertEqual(TaskDates.dueStamp(line)?.time, "09:05")
        XCTAssertNil(TaskDates.dueStamp("- [ ] x [[2026-12-10]] @25:00")?.time, "an impossible hour is no time")
        let set = TaskDates.settingDue(TaskDates.iso.date(from: "2026-12-11"), time: "15:30", in: line)
        XCTAssertEqual(set, "- [ ] call Ada [[2026-12-11]] @15:30")
        XCTAssertEqual(TaskDates.settingDue(nil, in: set), "- [ ] call Ada")
    }

    func testReminderBody() {
        XCTAssertEqual(TaskReminders.body(words: "Call Ada", time: "15:00"), "Call Ada · 15:00")
        XCTAssertEqual(TaskReminders.body(words: "  ", time: "15:00"), "Open task at 15:00")
    }

    // MARK: Views

    func testTodayHoldsOverdueAndDailyCaptures() {
        let overdue = task("Notes/A.md", "[ ] late [[2020-01-01]]")
        let jotted = task(today, "[ ] jotted")
        let old = task(yesterday, "[ ] undated old")
        let groups = TaskView.today.groups([overdue, jotted, old], layout: layout, now: now)
        XCTAssertEqual(groups.map(\.title), ["Overdue", "Today"])
        XCTAssertEqual(TaskView.inbox.groups([overdue, jotted, old], layout: layout, now: now).flatMap(\.tasks).map(\.id), [old.id])
    }

    func testEveryViewCountsItsTasks() {
        let notes = ["Projects/Kore/Kore.md"]
        let tasks = [task(yesterday, "[ ] captured"), task(today, "[ ] now [[Kore]]"), task("Solo.md", "[ ] late [[2020-01-02]]"), task("Solo.md", "[ ] whenever", offset: 30)]
        let projects = TaskProjects.build(tasks: tasks, paths: notes) { $0 == "Kore" ? notes[0] : nil }
        XCTAssertEqual(TaskView.counts(tasks, layout: layout, projects: projects), [.inbox: 1, .today: 2, .upcoming: 0, .projects: 3, .all: 4])
    }

    func testABoardsProjectsBelongToItsTasks() {
        let source = TaskBoard.Source(tasks: 2, notes: 1, layout: 0, day: Calendar.current.startOfDay(for: now))
        let linking = task(today, "[ ] call [[Kore]]", offset: 40)
        let board = TaskBoard.make(source, open: [linking], done: nil, layout: layout, paths: ["Projects/Kore/Kore.md"]) { _ in "Projects/Kore/Kore.md" }
        XCTAssertEqual(board.projects.linked[linking.id]?.path, "Projects/Kore/Kore.md")
        XCTAssertEqual(board.counts[.projects], 1)
        XCTAssertTrue(board.lists(linking))
        var ticked = linking
        ticked.checked = true
        XCTAssertFalse(board.lists(ticked), "no ticked tasks were asked for")
    }

    func testPriorityIsOneOrTwoBangsBeforeASpaceOrTheEnd() {
        let raws = ["! a": 1, "!! a": 2, "\t!\ta": 1, "!": 1, "!!\r": 2, "!!! a": 0, "!a": 0, "a !": 0, "": 0, "é ! a": 0]
        for (text, level) in raws {
            let task = TaskItem(notePath: "A.md", offset: 0, raw: "[ ] " + text, text: text, noteTitle: "A", noteModified: .distantPast)
            XCTAssertEqual(task.priority, level, text.debugDescription)
        }
    }

    func testEveryViewCountsItsTasks() {
        let notes = ["Projects/Kore/Kore.md"]
        let tasks = [task(yesterday, "[ ] captured"), task(today, "[ ] now [[Kore]]"), task("Solo.md", "[ ] late [[2020-01-02]]"), task("Solo.md", "[ ] whenever", offset: 30)]
        let projects = TaskProjects.build(tasks: tasks, paths: notes) { $0 == "Kore" ? notes[0] : nil }
        XCTAssertEqual(TaskView.counts(tasks, layout: layout, projects: projects), [.inbox: 1, .today: 2, .upcoming: 0, .projects: 3, .all: 4])
    }

    func testABoardsProjectsBelongToItsTasks() {
        let source = TaskBoard.Source(tasks: 2, notes: 1, layout: 0, day: Calendar.current.startOfDay(for: now))
        let linking = task(today, "[ ] call [[Kore]]", offset: 40)
        let board = TaskBoard.make(source, open: [linking], done: nil, layout: layout, paths: ["Projects/Kore/Kore.md"]) { _ in "Projects/Kore/Kore.md" }
        XCTAssertEqual(board.projects.linked[linking.id]?.path, "Projects/Kore/Kore.md")
        XCTAssertEqual(board.counts[.projects], 1)
        XCTAssertTrue(board.lists(linking))
        var ticked = linking
        ticked.checked = true
        XCTAssertFalse(board.lists(ticked), "no ticked tasks were asked for")
    }

    func testPriorityIsOneOrTwoBangsBeforeASpaceOrTheEnd() {
        let raws = ["! a": 1, "!! a": 2, "\t!\ta": 1, "!": 1, "!!\r": 2, "!!! a": 0, "!a": 0, "a !": 0, "": 0, "é ! a": 0]
        for (text, level) in raws {
            let task = TaskItem(notePath: "A.md", offset: 0, raw: "[ ] " + text, text: text, noteTitle: "A", noteModified: .distantPast)
            XCTAssertEqual(task.priority, level, text.debugDescription)
        }
    }
}
