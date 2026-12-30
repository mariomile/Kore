import XCTest
@testable import Kore_Native

/// Typing in Tasks' search narrows the view on screen only (second Astra
/// report, item 4): the vault's tasks are grouped and their tags scanned once.
@MainActor
final class TaskListingTests: XCTestCase {
    private let layout = DailyLayout.load(root: FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString)"))

    private func task(_ n: Int, _ text: String, note: String = "Projects/A.md") -> TaskItem {
        TaskItem(notePath: note, offset: n, raw: "- [ ] " + text, text: text, noteTitle: "A", noteModified: Date())
    }

    private func source(day: Date = Calendar.current.startOfDay(for: Date()), tasks: Int = 1, notes: Int = 1, person: TaskPerson = .everyone) -> TaskListing.Source {
        TaskListing.Source(store: ObjectIdentifier(self), tasks: tasks, notes: notes, filters: TaskFilters(), person: person, day: day, daily: "daily|yyyy-MM-dd")
    }

    func testTypingTenCharactersGroupsNothingAgain() {
        let tasks = (0..<200).map { task($0, $0 % 3 == 0 ? "ship the beta #launch" : "write notes #docs") }
        let listing = TaskListing(), page = TaskListing.Page()
        for typed in ["", "s", "sh", "shi", "ship", "ship ", "ship t", "ship th", "ship the", "ship the ", "ship the b"] {
            listing.update(source(), open: tasks, done: [], layout: layout, now: Date(), paths: { [] }, resolve: { _ in nil }) { [] }
            let shown = page.groups(.init(view: .all, text: typed), in: listing).flatMap(\.tasks)
            let expected = TaskListing.narrowed(listing.byView[.all] ?? [], .init(view: .all, text: typed)).flatMap(\.tasks)
            XCTAssertEqual(shown.map(\.id), expected.map(\.id), typed)
        }
        XCTAssertEqual(listing.groupings, 1, "grouped once, before the first keystroke")
        XCTAssertEqual(page.narrowings, 10, "one narrowing per keystroke, for the view on screen")
        XCTAssertEqual(listing.tags.map(\.tag), ["docs", "launch"])
    }

    func testANewDayOrNewTasksGroupAgain() {
        let listing = TaskListing(), tasks = [task(0, "a")]
        listing.update(source(), open: tasks, done: [], layout: layout, now: Date(), paths: { [] }, resolve: { _ in nil }) { [] }
        listing.update(source(), open: tasks, done: [], layout: layout, now: Date(), paths: { [] }, resolve: { _ in nil }) { [] }
        XCTAssertEqual(listing.groupings, 1)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
        listing.update(source(day: tomorrow), open: tasks, done: [], layout: layout, now: tomorrow, paths: { [] }, resolve: { _ in nil }) { [] }
        XCTAssertEqual(listing.groupings, 2, "midnight regroups without a save")
        listing.update(source(day: tomorrow, tasks: 2), open: tasks, done: [], layout: layout, now: tomorrow, paths: { [] }, resolve: { _ in nil }) { [] }
        XCTAssertEqual(listing.groupings, 3)
    }

    func testTheFolderNotesAreLookedForOnlyWhenTheNotesChange() {
        let listing = TaskListing(), open = [task(0, "a", note: "Projects/Kore/Plan.md")]
        var paths = ["Projects/Kore/Kore.md"], looks = 0
        let title = { (source: TaskListing.Source) -> String? in
            listing.update(source, open: open, done: [], layout: self.layout, now: Date(), paths: { looks += 1; return paths }, resolve: { _ in nil }) { [] }
            return listing.byView[.projects]?.first?.title
        }
        for tasks in 1...3 { XCTAssertEqual(title(source(tasks: tasks)), "Kore") }
        XCTAssertEqual(looks, 1, "a tick looks for nothing")
        paths = []
        XCTAssertEqual(title(source(tasks: 3, notes: 2)), "A")
        XCTAssertEqual(looks, 2)
    }

    /// As on the iPhone: a project's tasks are one group, the ones a daily note links to it too.
    func testProjectsGatherTheirFoldersAndTheTasksThatLinkThem() throws {
        let day = "daily/2026-12-28.md"
        let open = [task(0, "in the project", note: "Projects/Kore/Kore.md"), task(1, "in its folder", note: "Projects/Kore/Plan.md"),
                    task(2, "from a day [[Kore]]", note: day), task(3, "on its own", note: "Notes/Trip.md"), task(4, "no project", note: day)]
        let done = TaskItem(notePath: day, offset: 5, raw: "- [x] ticked [[Kore]]", text: "ticked", noteTitle: "A", noteModified: Date())
        let paths = open.map(\.notePath)
        let listing = TaskListing()
        listing.update(source(), open: open, done: [done], layout: layout, now: Date(),
                       paths: { paths }, resolve: { $0 == "Kore" ? "Projects/Kore/Kore.md" : nil }) { [] }
        let groups = try XCTUnwrap(listing.byView[.projects])
        XCTAssertEqual(groups.map(\.title).sorted(), ["A", "Kore"])
        XCTAssertEqual(groups.first { $0.title == "Kore" }?.tasks.map(\.offset), [0, 1, 2])
        let counts = TaskView.counts(open, layout: layout, projects: TaskProjects.build(tasks: open, folderNotes: TaskProjects.folderNotes(in: paths)) { $0 == "Kore" ? "Projects/Kore/Kore.md" : nil })
        for view in TaskView.allCases where view != .done {
            XCTAssertEqual(listing.byView[view]?.reduce(0) { $0 + $1.count }, counts[view], "the chip says the iPhone's number, \(view)")
        }
    }

    func testTheSearchFindsANotesTasksByItsTitle() {
        let tasks = [TaskItem(notePath: "Trip.md", offset: 0, raw: "- [ ] pack", text: "pack", noteTitle: "Lisbon trip", noteModified: Date()), task(1, "call")]
        let all = [TaskGroup(id: "all", title: "All", notePath: nil, tasks: tasks)]
        XCTAssertEqual(TaskListing.narrowed(all, .init(view: .all, text: "lisbon pack")).flatMap(\.tasks).map(\.text), ["pack"])
    }

    func testTwoPagesKeepTheirOwnSearch() {
        let listing = TaskListing(), left = TaskListing.Page(), right = TaskListing.Page()
        listing.update(source(), open: [task(0, "alpha"), task(1, "beta")], done: [], layout: layout, now: Date(), paths: { [] }, resolve: { _ in nil }) { [] }
        for _ in 0..<3 {
            XCTAssertEqual(left.groups(.init(view: .all, text: "alpha"), in: listing).flatMap(\.tasks).map(\.text), ["alpha"])
            XCTAssertEqual(right.groups(.init(view: .all, text: "beta"), in: listing).flatMap(\.tasks).map(\.text), ["beta"])
        }
        XCTAssertEqual(left.narrowings + right.narrowings, 2, "neither pane undoes the other's work")
    }

    func testTheListNarrowsToOnePersonAndNeverHidesAMatch() throws {
        let day = TaskDates.iso.string(from: Date())
        let note = "- [?] Proposal @ada ^t7k2m1\n" + ["pier", "quay", "dock"].map { "- [ ] Report on the \($0) @bo [[\(day)]] ^\($0)\n" }.joined() + "- [ ] bare\n"
        let tasks = TaskText.extract(note, path: "Plan.md", title: "Plan", modified: Date(), openOnly: true)
        let listing = TaskListing()
        listing.update(source(), open: tasks, done: [], layout: layout, now: Date(), paths: { [] }, resolve: { _ in nil }) { [] }
        XCTAssertEqual(listing.open, 4, "a bare checkbox is a checklist, not a task")
        XCTAssertEqual(listing.people.agents, ["ada", "bo"])
        let today = try XCTUnwrap(listing.byView[.today])
        XCTAssertEqual(today.map(\.id), ["approve", "today"])
        XCTAssertEqual(today.last?.folded.count, 3)
        let found = TaskListing.narrowed(today, .init(view: .today, text: "report quay"))
        XCTAssertEqual(found.flatMap(\.tasks).count, 1, "found though its row was folded")
        listing.update(source(person: .you), open: tasks, done: [], layout: layout, now: Date(), paths: { [] }, resolve: { _ in nil }) { [] }
        XCTAssertEqual(listing.open, 1, "what waits for an ok is the user's")
    }
}
