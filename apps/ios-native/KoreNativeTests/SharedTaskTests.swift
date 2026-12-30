import XCTest
@testable import Kore_Native

// Tasks the user shares with their agents: the stamps on a task's line, what
// is written under it, and the user's steps (packages/core/src/tasks).

final class SharedTaskTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!
    private let now = Date(timeIntervalSince1970: 1_766_400_120) // 2025-12-22 10:42Z

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shared-tasks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    /// `source` after `step` on its first task.
    private func after(_ step: TaskStep, _ source: String) throws -> String {
        try source.write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        return try vault.take(step, on: task, now: now).after
    }

    /// `source` after its first task is approved as it reads.
    private func approved(_ source: String) throws -> String {
        try after(.approve(seen: TaskThread(at: 2, in: source as NSString)), source)
    }

    // MARK: The line

    func testALineSaysWhoHasItAndThatOnlyTheUserClosesIt() {
        let stamps = TaskStamps("[?] Proposal for Lume @ada [[2026-12-22]] @15:00 #approve ^t7k2m9")
        XCTAssertEqual(stamps, TaskStamps(assignee: "ada", needsApproval: true, id: "t7k2m9"))
    }

    func testANameInTheMiddleOfTheWordsIsOnlyAMention() {
        XCTAssertNil(TaskStamps("[ ] ask @ada about it").assignee)
        XCTAssertNil(TaskStamps("[ ] water the plants @repeat(weekly)").assignee)
        XCTAssertFalse(TaskStamps("[ ] read #approved").needsApproval)
    }

    func testATaskIsHandedOverWithItsDateStillLast() {
        XCTAssertEqual(TaskStamps.assigning("ada", in: "[ ] Call Lume [[2026-12-22]] @15:00 ^t7k2m9"),
                       "[ ] Call Lume @ada [[2026-12-22]] @15:00 ^t7k2m9")
        XCTAssertEqual(TaskStamps.assigning("bo", in: "[/] Call Lume @ada #approve ^t7k2m9"), "[/] Call Lume @bo #approve ^t7k2m9")
        XCTAssertEqual(TaskStamps.assigning(nil, in: "[ ] Call Lume @ada ^t7k2m9"), "[ ] Call Lume ^t7k2m9")
    }

    func testWordsThatEndWithANameKeepIt() throws {
        XCTAssertEqual(TaskStamps.assigning("leo", in: "[ ] Call @sam @ada ^t7k2m9"), "[ ] Call @sam @leo ^t7k2m9")
        XCTAssertEqual(TaskStamps.assigning(nil, in: "[ ] Call @sam @ada ^t7k2m9"), "[ ] Call @sam. ^t7k2m9", "Sam does not get it")
        try write("- [ ] Call @sam @ada ^t7k2m9\n", to: "Plan.md")
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        XCTAssertEqual(try vault.updateTask(task, text: task.editableWords, due: nil, time: nil, priority: 2).after, "- [ ] !! Call @sam @ada ^t7k2m9\n")
    }

    // MARK: Under the line

    func testABoxInCodeUnderTheTaskIsNoSubtask() {
        let source = "- [/] Script @ada ^t7k2m9\n  - ```md\n    - [ ] sample\n    ```\n  - then this\n  - [ ] sub\n"
        let thread = TaskThread(at: 2, in: source as NSString)
        XCTAssertTrue(thread.details.contains("then this"), "\(thread.details)")
        XCTAssertEqual((source as NSString).substring(from: thread.end), "  - [ ] sub\n")
    }

    func testTheThreadHoldsDetailsAndCommentsButNotSubtasks() {
        let source = """
            - [/] Proposal @ada ^t7k2m9
              - Fixed price per project
              - Then: send it
              - 2026-12-22 10:42Z, Ada: three packages, ready
              - [ ] a subtask
                - of the subtask
            - [ ] another
            """
        let thread = TaskThread(at: 2, in: source as NSString)
        XCTAssertEqual(thread.notes, ["Fixed price per project"])
        XCTAssertEqual(thread.lastStep, "send it")
        XCTAssertEqual(thread.comments.map(\.by), ["Ada"])
        XCTAssertEqual(thread.comments.first?.text, "three packages, ready")
    }

    // MARK: Steps

    func testApprovingClosesFinishedWork() throws {
        XCTAssertEqual(try approved("- [?] Proposal @ada #approve ^t7k2m9\n  - ready\n"),
                       "- [x] Proposal @ada ^t7k2m9\n  - ready\n")
    }

    func testApprovingGivesTheTaskBackWhenALastStepIsLeft() throws {
        XCTAssertEqual(try approved("- [?] Proposal @ada #approve ^t7k2m9\n  - Then: send it\n"),
                       "- [/] Proposal @ada ^t7k2m9\n  - Then: send it\n  - 2025-12-22 10:42Z, User: Approved\n")
    }

    func testOnlyApprovingClosesATaskThatWaits() throws {
        let source = "# Plan\n- [?] Proposal @ada #approve ^t7k2m9\n  - Then: send it\n\nafter\n"
        try write(source, to: "Plan.md")
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        XCTAssertThrowsError(try vault.toggleTask(task, to: true))
        XCTAssertEqual(try vault.read("Plan.md"), source)
        let edit = Vault.approval(at: task.offset, in: source, now: now)
        XCTAssertEqual((source as NSString).replacingCharacters(in: edit.range, with: edit.text), try vault.take(.approve(seen: vault.thread(of: task)), on: task, now: now).after, "its box in the note")
        XCTAssertLessThanOrEqual(NSMaxRange(edit.range), (source as NSString).range(of: "after").location)
    }

    func testTheNextOccurrenceOfARepeatingTaskAsksAgainAndHasNoID() throws {
        let next = try approved("- [?] Report @ada #approve @repeat(weekly) ^t7k2m9\n")
        XCTAssertTrue(next.hasPrefix("- [x] Report @ada @repeat(weekly) ^t7k2m9\n"), next)
        let spawned = try XCTUnwrap(next.components(separatedBy: "\n").first { $0.hasPrefix("+ [ ]") })
        XCTAssertTrue(spawned.contains("#approve"), spawned)
        XCTAssertFalse(spawned.contains("^"), "an id names one task: \(spawned)")
        XCTAssertEqual(TaskStamps(spawned).assignee, "ada")
        XCTAssertNotNil(TaskDates.due(spawned))
    }

    func testSendingBackSaysWhyBeforeTheSubtasks() throws {
        XCTAssertEqual(try after(.sendBack("Cheaper,\nplease"), "- [?] Proposal @ada #approve ^t7k2m9\n  - [ ] sub"),
                       "- [/] Proposal @ada #approve ^t7k2m9\n  - 2025-12-22 10:42Z, User: Cheaper, please\n  - [ ] sub")
    }

    func testHandingOverStartsTheTaskAgain() throws {
        XCTAssertEqual(try after(.handOver(to: "bo", "You know Lume"), "* [/] Proposal @ada ^t7k2m9"),
                       "* [ ] Proposal @bo ^t7k2m9\n  - 2025-12-22 10:42Z, User: You know Lume\n")
    }

    // MARK: Editing

    func testEditingWordsAndDateKeepsTheStamps() throws {
        try "- [/] Proposal @ada [[2026-12-22]] #approve ^t7k2m9\n".write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        XCTAssertEqual(task.words, "Proposal")
        XCTAssertEqual(task.due, TaskDates.iso.date(from: "2026-12-22"))
        let next = try vault.updateTask(task, text: "Proposal for Lume", due: TaskDates.iso.date(from: "2026-12-23"), time: "09:00", priority: 2).after
        XCTAssertEqual(next, "- [/] !! Proposal for Lume @ada [[2026-12-23]] @09:00 #approve ^t7k2m9\n")
    }

    func testANameTypedLastHandsTheTaskOver() {
        let line = Vault.taskLine(marker: "- [ ]", words: "Proposal @bo", due: nil, time: nil, priority: 0, stamps: TaskStamps(assignee: "ada", id: "t7k2m9"))
        XCTAssertEqual(line, "- [ ] Proposal @bo ^t7k2m9")
    }

    func testDeletingATaskTakesItsWordsAndLeavesItsSubtasks() throws {
        try "- [ ] Proposal @ada ^t7k2m9\n  - Fixed price\n  - [ ] sub\n- [ ] next\n".write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        XCTAssertEqual(try vault.removeTask(task).after, "  - [ ] sub\n- [ ] next\n")
    }

    func testDeletingACheckboxKeepsWhatIsUnderIt() throws {
        try write("- [ ] milk\n  - the blue one\n", to: "Plan.md")
        XCTAssertEqual(try vault.removeTask(XCTUnwrap(vault.tasks(in: "Plan.md").first)).after, "  - the blue one\n")
    }

    // MARK: The list

    private func write(_ text: String, to path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func testABareCheckboxInANoteIsAChecklist() throws {
        try write("""
            - [ ] milk
            - [ ] !! urgent
            - [ ] dated [[2026-12-22]]
            - [ ] given @ada
            - [ ] kept ^t7k2m9
            """, to: "Notes/List.md")
        try write("- [ ] jotted\n", to: vault.todayPath())
        XCTAssertEqual(Set(vault.openTasks().filter(\.isListed).map(\.words)), ["urgent", "dated", "given", "kept", "jotted"])
        XCTAssertEqual(vault.openTasks().filter { !$0.isListed }.map(\.words), ["milk"])
        XCTAssertFalse(vault.todayFirstTasks(limit: 20).contains { $0.words == "milk" })
    }

    func testTheListKnowsWhatWasLastSaid() throws {
        try write("- [/] Proposal @ada ^t7k2m9\n  - 2026-12-22 10:42Z, Ada: started\n  - 2026-12-22 11:00Z, Ada: two of three\n", to: "Plan.md")
        XCTAssertEqual(vault.openTasks().first?.update, "two of three")
    }

    // MARK: Views

    private let layout = DailyLayout.load(root: URL(fileURLWithPath: "/nonexistent-kore-vault"))

    private func item(_ raw: String, _ offset: Int, listed: Bool = true) -> TaskItem {
        TaskItem(notePath: "Plan.md", offset: offset, raw: raw, text: raw, noteTitle: "Plan", noteModified: .distantPast, isListed: listed)
    }

    private func today(_ raws: [String], person: TaskPerson = .everyone) -> [TaskGroup] {
        TaskView.today.groups(raws.enumerated().map { item($1, $0) }, layout: layout, person: person, projects: .none)
    }

    func testTodayStartsWithWhatWaitsForTheUser() {
        let day = "[[\(TaskDates.iso.string(from: .now))]]"
        let groups = today(["[/] writing @ada", "[ ] agent's \(day) @bo", "[ ] mine \(day)", "[ ] late [[2020-01-01]]", "[?] done @ada #approve"])
        XCTAssertEqual(groups.map(\.title), ["To approve", "Overdue", "Today"])
        XCTAssertEqual(groups[2].tasks.map(\.words), ["mine", "writing", "agent's"], "yours, at work, not started")
    }

    func testAgentsTasksNotStartedFoldFromThree() {
        let day = "[[\(TaskDates.iso.string(from: .now))]]"
        let raws = ["[ ] a @ada \(day)", "[ ] b @bo \(day)", "[ ] c @ada \(day)"]
        XCTAssertEqual(today(raws).first?.folded.count, 3)
        XCTAssertEqual(today(raws).first?.count, 3)
        XCTAssertEqual(today(Array(raws.prefix(2))).first?.folded.count, 0)
        XCTAssertEqual(today(raws, person: .agent("ADA")).first?.tasks.map(\.words), ["a", "c"], "asked for one agent, its tasks show")
    }

    func testTheFilterForYouHoldsApprovals() {
        let tasks = [item("[ ] mine", 0), item("[?] done @ada #approve", 1), item("[/] writing @bo", 2)]
        let shown = { TaskView.all.groups(tasks, layout: self.layout, person: $0, projects: .none).flatMap(\.tasks).map(\.words) }
        XCTAssertEqual(shown(.you), ["mine", "done"])
        XCTAssertEqual(shown(.agents), ["done", "writing"])
        XCTAssertEqual(TaskPerson.agents(in: tasks), ["ada", "bo"])
    }

    func testCheckboxesInNotesShowWhenAskedFor() {
        let tasks = [item("[ ] milk", 0, listed: false), item("[ ] mine", 1)]
        var filters = TaskFilters()
        XCTAssertEqual(TaskView.all.groups(tasks, layout: layout, filters: filters, projects: .none).flatMap(\.tasks).count, 1)
        filters.checkboxes = true
        XCTAssertEqual(TaskView.all.groups(tasks, layout: layout, filters: filters, projects: .none).flatMap(\.tasks).count, 2)
        XCTAssertEqual(TaskFilters(rawValue: filters.rawValue), filters)
        XCTAssertEqual(TaskFilters(rawValue: "111110"), TaskFilters(), "kept from before the filter")
    }

    // MARK: Staying on the list

    func testATaskAddedToANoteFromTheListStaysOnIt() throws {
        try "# Plan\n".write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        try vault.addTask(words: "Write the post", due: nil, time: nil, priority: 0, to: "Plan.md")
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        XCTAssertEqual(task.words, "Write the post")
        XCTAssertTrue(task.isListed)
        let today = vault.todayPath()
        try vault.addTask(words: "Buy bread", due: nil, time: nil, priority: 0, to: today)
        XCTAssertEqual(vault.tasks(in: today).first?.raw, "[ ] Buy bread", "a daily's tasks are listed as they are")
    }

    func testATaskStaysOnTheListWithoutItsDateOrItsAgent() throws {
        func edited(_ source: String, _ edit: (TaskItem) throws -> NoteChange) throws -> TaskItem {
            try source.write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
            _ = try edit(XCTUnwrap(vault.tasks(in: "Plan.md").first))
            return try XCTUnwrap(vault.tasks(in: "Plan.md").first)
        }
        let undated = try edited("- [ ] Call Lume [[2026-12-22]]\n") { try vault.updateTask($0, text: $0.editableWords, due: nil, time: nil, priority: 0) }
        XCTAssertTrue(undated.isListed)
        let mine = try edited("- [ ] Call Lume @ada\n") { try vault.take(.handOver(to: nil, "mine now"), on: $0, now: now) }
        XCTAssertNil(mine.assignee)
        XCTAssertTrue(mine.isListed)
        let checklist = try edited("- [ ] milk\n") { try vault.updateTask($0, text: "oat milk", due: nil, time: nil, priority: 0) }
        XCTAssertEqual(checklist.raw, "[ ] oat milk", "a checklist stays one")
    }

    func testAnApprovalIsTakenBackWhileTheNoteIsAsItLeftIt() throws {
        let source = "- [?] Proposal @ada #approve ^t7k2m9\n"
        let file = root.appendingPathComponent("Plan.md")
        try source.write(to: file, atomically: true, encoding: .utf8)
        let batch = vault.change(vault.tasks(in: "Plan.md")) { try vault.take(.approve(seen: vault.thread(of: $0)), on: $0, now: now) }
        try vault.undo(batch.changes)
        XCTAssertEqual(try vault.read("Plan.md"), source)
    }

    /// Between the user reading a step and approving it, an agent changed it.
    func testOnlyTheStepTheUserReadIsApproved() throws {
        let line = "- [?] Clean up @ada #approve ^t7k2m9\n"
        try write(line + "  - Then: archive the old list\n", to: "Plan.md")
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first), seen = try vault.thread(of: task)
        for changed in ["  - Then: delete the old list\n", "  - Then: archive the old list\n  - 2025-12-22 09:00Z, Ada: and the new one\n", ""] {
            try write(line + changed, to: "Plan.md")
            XCTAssertThrowsError(try vault.take(.approve(seen: seen), on: task, now: now), changed)
            XCTAssertEqual(try vault.read("Plan.md"), line + changed, "nothing is written")
        }
        try write("# Plan\n\nA new line\n" + line + "  - Then: archive the old list\n- [ ] another\n", to: "Plan.md")
        let step = TaskStep.approve(seen: seen)
        XCTAssertTrue(try vault.take(step, on: task, now: now).after.contains("- [/] Clean up @ada ^t7k2m9\n  - Then: archive the old list\n  - 2025-12-22 10:42Z, User: Approved\n"),
                      "an edit elsewhere in the note is no reason to ask again")
        XCTAssertEqual(step.outcome(for: task), "Approved. Then: archive the old list")
    }

    /// "Changed meanwhile" is said of a task that did: not of a note that can't be read.
    func testARefusalSaysWhetherTheTaskChanged() throws {
        let line = "- [?] Clean up @ada #approve ^t7k2m9\n"
        try write(line, to: "Plan.md")
        let task = try XCTUnwrap(vault.tasks(in: "Plan.md").first), step = TaskStep.approve(seen: try vault.thread(of: task))
        let take = { [vault, now] (step: TaskStep) in vault!.change([task]) { try vault!.take(step, on: $0, now: now) } }
        try write(line + "  - Then: delete the list\n", to: "Plan.md")
        XCTAssertTrue(take(step).isStale)
        try XCTUnwrap("- [?] Caf\u{e9}\n".data(using: .isoLatin1)).write(to: vault.url(for: "Plan.md"))
        for step in [step, .comment("Fine")] {
            let batch = take(step)
            XCTAssertEqual(batch.failed, 1)
            XCTAssertFalse(batch.isStale)
            XCTAssertNotNil(batch.refusal)
        }
    }

    func testAPageBehindItsFileSaysSo() throws {
        let shown = "- [?] Clean up @ada #approve ^t7k2m9\n  - Then: archive\n"
        try write("New\n" + shown, to: "Plan.md")
        XCTAssertNotNil(vault.approval(at: 2, in: shown, of: "Plan.md", base: shown))
        try write("- [?] Clean up @ada #approve ^t7k2m9\n  - Then: delete\n", to: "Plan.md")
        XCTAssertNil(vault.approval(at: 2, in: shown, of: "Plan.md", base: shown))
    }

    func testAnAgentsNameIsTypedAsPeopleWriteIt() {
        XCTAssertEqual(TaskStamps.naming(" @Ada Bot "), "Ada-Bot")
        XCTAssertNil(TaskStamps.naming("!!"))
        XCTAssertNil(TaskStamps.naming("Me"), "the task tools read it as whoever asks")
        XCTAssertNil(TaskStamps.naming(""))
    }

    func testAReplyIsSentOnceItSaysWhoAndWhy() {
        let task = TaskText.extract("- [/] Reply @ada ^t7k2m9\n", path: "Plan.md", title: "Plan", modified: now, openOnly: true)[0]
        var reply = TaskReply(.handOver, on: task, agents: ["ada", "claude-code"])
        reply.words = "You have the context"
        XCTAssertNil(reply.step, "nobody picked yet")
        reply.receiver = .agent("claude-code")
        XCTAssertEqual(reply.prompt(on: task), "What does Claude Code need to know?")
        XCTAssertEqual(reply.step, .handOver(to: "claude-code", "You have the context"))
        XCTAssertEqual(reply.arrival(on: task), "Claude Code will see this when it next checks its tasks.")
        reply.receiver = .user
        XCTAssertNil(reply.arrival(on: task), "the user has it already")
        reply.receiver = .typing("!!")
        XCTAssertNil(reply.step, "no name in it")
        XCTAssertNil(TaskReply(.comment, on: task, agents: []).step, "nothing written")
    }

    func testTheNotesLinkedUnderATaskShowOnce() throws {
        let source = "- [?] Reply @ada ^t7k2m9\n  - [[Draft reply]]\n  - Wanted by [[2026-12-24]]\n  - 2026-12-22 09:15Z, ada: see [[Draft reply]] and [[Lume|the client]]\n"
        XCTAssertEqual(TaskThread(at: 2, in: source as NSString).links, ["Draft reply", "Lume|the client"])
    }

    func testTheAgentChosenStaysAChoiceAfterTheirLastTask() {
        XCTAssertEqual(TaskPerson.choices(in: [], chosen: .agent("ada")).map(\.person), [.everyone, .you, .agents, .agent("ada")])
        for person in [TaskPerson.everyone, .you, .agents, .agent("ada")] { XCTAssertEqual(TaskPerson(rawValue: person.rawValue), person) }
    }
}
