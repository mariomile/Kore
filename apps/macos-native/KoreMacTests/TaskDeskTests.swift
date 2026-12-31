import AppKit
import XCTest
@testable import Kore_Native

/// Tasks from the keyboard, several at once (use-task-keyboard.ts,
/// use-list-selection.ts): what a key means, how a selection grows, and
/// that changes land on the tasks picked even as their lines move.
@MainActor
final class TaskDeskTests: XCTestCase {
    private func key(_ letter: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = [], _ context: TaskKey.Context = .init()) -> TaskKey? {
        TaskKey(keyCode: code, letter: letter, flags: flags, context: context)
    }

    func testLettersAreCommandsOnTheListAndWordsInTheField() {
        let list = TaskKey.Context(selected: 2), field = TaskKey.Context(editing: true, selected: 1)
        XCTAssertEqual(key("m", list), .moveTo)
        XCTAssertNil(key("m", field), "typed")
        XCTAssertEqual(key("M", [.command, .shift], field), .moveTo)
        XCTAssertNil(key("m"), "nothing selected")
        XCTAssertEqual(key("a", .command, list), .selectAll)
        XCTAssertNil(key("a", .command, field), "selects the words")
        XCTAssertEqual(key("\u{F700}", code: 126, [.shift, .numericPad, .function], field), .move(-1, extending: true))
        XCTAssertEqual(key("t", TaskKey.Context(awaitsView: true)), .show(.today))
        XCTAssertNil(key("t"))
        XCTAssertEqual(key(" ", code: 49, TaskKey.Context(selected: 1)), .open)
        XCTAssertNil(key(" ", code: 49, field), "typed")
        XCTAssertEqual(key("D", [.command, .shift], field), .open)
        XCTAssertNil(key(" ", code: 49, TaskKey.Context(selected: 1, onControls: true)), "presses the button")
        XCTAssertNil(key("\u{7F}", code: 51, list), "Backspace alone never deletes words")
        XCTAssertEqual(key("\u{7F}", code: 51, .command, list), .remove)
    }

    func testTheFiltersOpenFromTheListAndFromAField() {
        XCTAssertEqual(key("E", [.command, .shift]), .filters)
        XCTAssertEqual(key("e", [.command, .shift], TaskKey.Context(editing: true, selected: 1)), .filters)
        XCTAssertNil(key("e", .command))
    }

    func testAnOpenCardTakesOnlyItsOwnKeys() {
        for code: UInt16 in [125, 126, 36, 76, 48, 53] { XCTAssertTrue(MacLinkCompleter.takes(keyCode: code, flags: [.numericPad, .function])) }
        XCTAssertFalse(MacLinkCompleter.takes(keyCode: 36, flags: .command), "⌘↩ still completes the task")
        XCTAssertFalse(MacLinkCompleter.takes(keyCode: 125, flags: .shift), "⇧↓ still grows the selection")
        XCTAssertFalse(MacLinkCompleter.takes(keyCode: 0, flags: []))
    }

    func testANewTaskKeepsItsLinksWholeAndTakesALinkedDay() {
        let plan = QuickTask.parse("Read [[Plan for today v2]] tomorrow")
        XCTAssertEqual(plan.words, "Read [[Plan for today v2]]")
        XCTAssertNotNil(plan.due)
        let day = QuickTask.parse("Call Ada [[2026-11-09]] @15:00")
        XCTAssertEqual(day.words, "Call Ada")
        XCTAssertEqual(day.due.map(TaskDates.iso.string(from:)), "2026-11-09")
        XCTAssertEqual(day.time, "15:00")
        for typed in ["Call Ada [[2026-11-09]] p1", "p1 [[2026-11-09]] Call Ada", "Call Ada [[2026-11-09]] at 15 p1", "Call Ada tomorrow [[2026-11-09]] !!"] {
            let task = QuickTask.parse(typed)
            XCTAssertEqual(task.words, "Call Ada", typed)
            XCTAssertEqual(task.due.map(TaskDates.iso.string(from:)), "2026-11-09", typed)
            XCTAssertEqual(task.priority, 2, typed)
        }
        XCTAssertEqual(QuickTask.parse("[[Ada]] and [[Ada]]").words, "[[Ada]] and [[Ada]]")
    }

    private func key(_ letter: String, _ context: TaskKey.Context) -> TaskKey? { key(letter, code: 0, [], context) }
    private func key(_ letter: String, code: UInt16, _ context: TaskKey.Context) -> TaskKey? { key(letter, code: code, [], context) }

    func testShiftGrowsAndShrinksTheRunFromItsAnchor() {
        let order = ["a", "b", "c", "d"]
        var rows = RowSelection()
        rows.move(1, extending: false, order: order)
        XCTAssertEqual(rows.sole, "a")
        rows.select("b")
        rows.move(1, extending: true, order: order)
        rows.move(1, extending: true, order: order)
        XCTAssertEqual(rows.kept(in: order), ["b", "c", "d"])
        rows.move(-1, extending: true, order: order)
        XCTAssertEqual(rows.kept(in: order), ["b", "c"])
        _ = rows.click("a", order: order, flags: .shift)
        XCTAssertEqual(rows.kept(in: order), ["a", "b"], "the other way from the same anchor")
    }

    // MARK: On a vault

    private var root: URL!
    private var store: VaultStore?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        store = nil
        VaultIndex.forget(root)
        try? FileManager.default.removeItem(at: root)
    }

    /// A desk over the tasks of one note, read from its file. The desk holds its store weakly,
    /// as a page's does: the test keeps it.
    private func desk(_ note: String) async throws -> TaskDesk {
        try note.write(to: root.appendingPathComponent("List.md"), atomically: true, encoding: .utf8)
        let store = VaultStore(vault: Vault(root: root), id: UUID().uuidString)
        await store.loadTasks()
        let desk = TaskDesk()
        desk.attach(store, nil)
        desk.show((store.tasks ?? []).sorted { $0.offset < $1.offset })
        self.store = store
        return desk
    }

    private var note: String { (try? String(contentsOf: root.appendingPathComponent("List.md"), encoding: .utf8)) ?? "" }

    func testPriorityCyclesTheWholeSelectionTwice() async throws {
        let desk = try await desk("- [ ] one\n- [ ] same\n- [ ] same\n")
        desk.selectAll()
        desk.cycleSelectionPriority()
        desk.cycleSelectionPriority()
        await desk.settled()
        XCTAssertEqual(note, "- [ ] !! one\n- [ ] !! same\n- [ ] !! same\n")
        XCTAssertEqual(desk.selection.count, 3, "still selected though every line moved")
    }

    /// The tick's own write reloads the list at once: the row was gone before
    /// its tick was seen.
    func testATickedTaskIsShownTickedBeforeItLeaves() async throws {
        let desk = try await desk("- [ ] one\n- [ ] two\n")
        let task = try XCTUnwrap(store?.tasks?.first { $0.text == "one" }), clicked = ContinuousClock.now
        desk.tick(task)
        await desk.settled()
        XCTAssertEqual(note, "- [x] one\n- [ ] two\n")
        XCTAssertEqual(desk.ticking, [task.id: true])
        let seen = await desk.ticksSeen()
        XCTAssertTrue(seen)
        XCTAssertGreaterThanOrEqual(clicked.duration(to: .now), .milliseconds(450))
        let called = Task { await desk.ticksSeen() }
        called.cancel()
        let answer = await called.value
        XCTAssertFalse(answer, "a page that closes loads nothing")
    }

    func testTypedWordsAreKeptWhenTheSelectionMovesOn() async throws {
        let desk = try await desk("- [ ] one\n- [ ] two\n")
        desk.move(1, extending: false)
        XCTAssertEqual(desk.draft, "one")
        desk.draft = "one, at length"
        desk.move(1, extending: false)
        await desk.settled()
        XCTAssertEqual(note, "- [ ] one, at length\n- [ ] two\n")
        XCTAssertEqual(desk.editing?.text, "two", "the next row is being edited, at its new place")
        desk.draft = "gone"
        desk.cancel()
        await desk.settled()
        XCTAssertEqual(note, "- [ ] one, at length\n- [ ] two\n", "Esc writes nothing")
    }

    func testADayLinkedInTheFieldIsTheTasksDueDate() async throws {
        let desk = try await desk("- [ ] one\n- [ ] two [[2026-11-09]] @15:00\n")
        desk.move(1, extending: false)
        desk.draft = "one [[2026-12-25]]"
        desk.move(1, extending: false)
        await desk.settled()
        XCTAssertEqual(note, "- [ ] one [[2026-12-25]]\n- [ ] two [[2026-11-09]] @15:00\n", "the day typed is not taken out")
        desk.draft = "two [[2026-11-10]]"
        desk.clear()
        await desk.settled()
        XCTAssertEqual(note, "- [ ] one [[2026-12-25]]\n- [ ] two [[2026-11-10]] @15:00\n", "it replaces the day before, at the same time")
    }

    /// The menu's days are the iPhone's: tonight brings its time, any other
    /// day keeps each task's own, and one still to pick opens the month.
    func testADayFromTheMenuIsGivenToTheWholeSelection() async throws {
        let desk = try await desk("- [ ] one [[2026-12-28]] @09:00\n- [ ] two\n")
        let morning = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 9)))
        let stops = TaskPostpone.stops(due: nil, time: nil, now: morning)
        XCTAssertEqual(stops.map(\.title), ["Tonight", "Tomorrow", "Monday", "Pick a day"])
        func give(_ stop: Int) async throws {
            // The page shows the rows as they are after each change.
            desk.show((store?.tasks ?? []).sorted { $0.offset < $1.offset })
            desk.selectAll()
            desk.postpone(try XCTUnwrap(desk.selected.first), to: stops[stop])
            await desk.settled()
        }
        try await give(1)
        XCTAssertEqual(note, "- [ ] one [[2026-12-31]] @09:00\n- [ ] two [[2026-12-31]]\n")
        try await give(0)
        XCTAssertEqual(note, "- [ ] one [[2026-12-30]] @19:00\n- [ ] two [[2026-12-30]] @19:00\n")
        XCTAssertNil(desk.panel)
        try await give(3)
        XCTAssertEqual(desk.panel?.kind, .schedule)
        XCTAssertEqual(desk.panel?.tasks.count, 2)
    }

    func testANewTaskWithNoDayPickedKeepsTheOneItLinks() throws {
        let vault = Vault(root: root)
        try "".write(to: root.appendingPathComponent("List.md"), atomically: true, encoding: .utf8)
        try vault.addTask(words: "Call Ada [[2026-11-09]] @15:00", due: nil, time: nil, priority: 0, to: "List.md")
        XCTAssertTrue(note.contains("- [ ] Call Ada [[2026-11-09]] @15:00"), note)
    }

    func testDeletingTheSelectionLeavesTheRest() async throws {
        let desk = try await desk("- [ ] same\n- [ ] keep\n- [ ] same\n")
        desk.selectAll()
        desk.move(-1, extending: true)
        desk.removeSelection()
        await desk.settled()
        XCTAssertEqual(note, "- [ ] same\n")
        XCTAssertTrue(desk.selection.isEmpty)
    }

    func testAWaitingTaskIsApprovedOnlyOnceItIsOpen() async throws {
        let desk = try await desk("- [?] Reply @ada ^t7k2m1\n  - Then: Ada sends it\n- [ ] mine\n")
        desk.selectAll()
        desk.completeSelection()
        await desk.settled()
        XCTAssertTrue(note.contains("- [?] Reply"), "never approved among others")
        desk.move(1, extending: false)
        XCTAssertNil(desk.editing, "Space is not typed into its words")
        desk.completeSelection()
        await desk.settled()
        XCTAssertNotNil(desk.opened, "opened to read first")
        desk.completeSelection()
        await desk.settled()
        XCTAssertTrue(note.contains("- [?] Reply"), "not before its panel shows what it asks")
        _ = await desk.read(try XCTUnwrap(desk.selected.first))
        desk.completeSelection()
        await desk.settled()
        XCTAssertTrue(note.contains("- [/] Reply @ada ^t7k2m1"), "back to the agent for its last step: \(note)")
        XCTAssertNil(desk.opened)
    }

    /// The step changed after the panel showed it: ⌘↩ approves what is on
    /// screen or nothing, and the panel opens again on what it asks now.
    func testAStepThatChangedUnderTheUserIsNotApproved() async throws {
        let desk = try await desk("- [?] Clean up @ada ^t7k2m1\n  - Then: archive the old list\n")
        let task = try XCTUnwrap(store?.tasks?.first)
        desk.open(task.id)
        _ = await desk.read(task)
        let now = "- [?] Clean up @ada ^t7k2m1\n  - Then: delete the old list\n"
        try now.write(to: root.appendingPathComponent("List.md"), atomically: true, encoding: .utf8)
        desk.completeSelection()
        await desk.settled()
        XCTAssertEqual(note, now)
        XCTAssertEqual(desk.opened, task.id)
        let shown = await desk.read(task)
        XCTAssertEqual(shown?.thread.lastStep, "delete the old list")
        desk.completeSelection()
        await desk.settled()
        XCTAssertTrue(note.contains("- [/] Clean up"), note)
    }

    func testOnlyATaskThatChangedIsSaidToHaveChanged() async throws {
        let desk = try await desk("- [?] Clean up @ada ^t7k2m1\n")
        let task = try XCTUnwrap(store?.tasks?.first), read = await desk.read(task), seen = try XCTUnwrap(read?.thread)
        let approve = TaskDesk.Change.step(.approve(seen: seen), on: task), vault = Vault(root: root)
        let run = { (change: TaskDesk.Change) in change.failure(vault.change([task]) { try change.edit(vault, $0) }) }
        let file = root.appendingPathComponent("List.md")
        try "- [?] Clean up @ada ^t7k2m1\n  - Then: delete the list\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(run(approve), TaskDesk.changed)
        try XCTUnwrap("- [?] Caf\u{e9}\n".data(using: .isoLatin1)).write(to: file)
        XCTAssertEqual(run(approve), "Couldn’t change a task. Try again.")
        XCTAssertEqual(run(.step(.comment("Fine"), on: task)), "Couldn’t change a task. Try again.")
    }

    func testWordsThatCouldNotBeSentAreStillThere() async throws {
        let desk = try await desk("- [?] Reply @ada ^t7k2m1\n")
        let task = try XCTUnwrap(store?.tasks?.first)
        desk.open(task.id)
        desk.reply = TaskReply(.sendBack, on: task, agents: ["ada"])
        desk.reply.words = "Shorter"
        let file = root.appendingPathComponent("List.md")
        try "- [x] Reply @ada ^t7k2m1\n".write(to: file, atomically: true, encoding: .utf8)
        desk.take(.sendBack("Shorter"), on: task)
        await desk.settled()
        XCTAssertEqual(note, "- [x] Reply @ada ^t7k2m1\n")
        XCTAssertEqual(desk.reply.words, "Shorter")
    }

    func testACommentKeepsTheTaskOpenAndAnArrowClosesIt() async throws {
        let desk = try await desk("- [ ] mine\n- [/] Report @bo ^t7k2m1\n")
        let report = try XCTUnwrap(store?.tasks?.first { $0.assignee == "bo" })
        desk.click(report.id, flags: [])
        XCTAssertEqual(desk.opened, report.id)
        desk.reply.words = "Friday is fine"
        desk.take(.comment("Friday is fine"), on: report)
        await desk.settled()
        XCTAssertEqual(desk.reply, TaskReply(), "sent")
        XCTAssertTrue(note.contains(", User: Friday is fine\n"), note)
        XCTAssertNotNil(desk.opened)
        desk.move(-1, extending: false)
        XCTAssertNil(desk.opened)
        XCTAssertEqual(desk.editing?.text, "mine")
    }
}
