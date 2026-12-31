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

    private func source(day: Date = Calendar.current.startOfDay(for: Date()), tasks: Int = 1, person: TaskPerson = .everyone, pins: Set<String> = []) -> TaskListing.Source {
        TaskListing.Source(store: ObjectIdentifier(self), tasks: tasks, pins: pins, filters: TaskFilters(), person: person, day: day, daily: "daily|yyyy-MM-dd")
    }

    func testTypingTenCharactersGroupsNothingAgain() {
        let tasks = (0..<200).map { task($0, $0 % 3 == 0 ? "ship the beta #launch" : "write notes #docs") }
        let listing = TaskListing(), page = TaskListing.Page()
        for typed in ["", "s", "sh", "shi", "ship", "ship ", "ship t", "ship th", "ship the", "ship the ", "ship the b"] {
            listing.update(source(), open: tasks, done: [], layout: layout, now: Date())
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
        listing.update(source(), open: tasks, done: [], layout: layout, now: Date())
        listing.update(source(), open: tasks, done: [], layout: layout, now: Date())
        XCTAssertEqual(listing.groupings, 1)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
        listing.update(source(day: tomorrow), open: tasks, done: [], layout: layout, now: tomorrow)
        XCTAssertEqual(listing.groupings, 2, "midnight regroups without a save")
        listing.update(source(day: tomorrow, tasks: 2), open: tasks, done: [], layout: layout, now: tomorrow)
        XCTAssertEqual(listing.groupings, 3)
    }

    /// Each note an agent wrote grouped every task again, on a page nobody saw.
    func testAWrittenNoteGroupsNothingAgainUntilItIsPinned() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("task-pins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            VaultIndex.forget(root)
            try? FileManager.default.removeItem(at: root)
        }
        try "# A\n".write(to: root.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.load()
        let listing = TaskListing(), tasks = [task(0, "a", note: "A.md")]
        func show() { listing.update(source(pins: listing.pins(in: store)), open: tasks, done: [], layout: layout, now: Date()) }
        show()
        store.didSave(path: "B.md", text: "# B\n")
        show()
        XCTAssertEqual(listing.groupings, 1)
        store.didSave(path: "A.md", text: "---\npinned: true\n---\n# A\n")
        show()
        XCTAssertEqual(listing.groupings, 2)
    }

    func testTwoPagesKeepTheirOwnSearch() {
        let listing = TaskListing(), left = TaskListing.Page(), right = TaskListing.Page()
        listing.update(source(), open: [task(0, "alpha"), task(1, "beta")], done: [], layout: layout, now: Date())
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
        listing.update(source(), open: tasks, done: [], layout: layout, now: Date())
        XCTAssertEqual(listing.open, 4, "a bare checkbox is a checklist, not a task")
        XCTAssertEqual(listing.people.agents, ["ada", "bo"])
        let today = try XCTUnwrap(listing.byView[.today])
        XCTAssertEqual(today.map(\.id), ["approve", "today"])
        XCTAssertEqual(today.last?.folded.count, 3)
        let found = TaskListing.narrowed(today, .init(view: .today, text: "report quay"))
        XCTAssertEqual(found.flatMap(\.tasks).count, 1, "found though its row was folded")
        listing.update(source(person: .you), open: tasks, done: [], layout: layout, now: Date())
        XCTAssertEqual(listing.open, 1, "what waits for an ok is the user's")
    }
}
