import XCTest

/// The Tauri flows Native Mac lacked (gap report 2026-12-21, rows V3 to V5):
/// an unlinked mention linked from the note's foot, a task moved to a
/// project's section, and the notes a chat reply read.
final class MissingFlowsUITests: KoreFlowTestCase {
    private var vault: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "") }

    /// Waits until the note on disk passes `check` (the app writes, the runner reads).
    private func waitForFile(_ rel: String, timeout: TimeInterval = 15, _ check: (String) -> Bool) -> String {
        let end = Date().addingTimeInterval(timeout)
        var text = ""
        repeat {
            text = (try? String(contentsOf: vault.appendingPathComponent(rel), encoding: .utf8)) ?? ""
            if check(text) { return text }
            usleep(300_000)
        } while Date() < end
        return text
    }

    /// Lighthouseflow is named in Harbor flow's prose: the row shows under the
    /// backlinks, Link writes `[[Lighthouseflow|lighthouseflow]]` and the row goes.
    func testAnUnlinkedMentionLinksFromTheNotesFoot() {
        let app = launch()
        quickOpen(app, "Lighthouseflow")
        let header = element(app, "unlinked.header")
        XCTAssertTrue(header.waitForExistence(timeout: 30), "the note lists its unlinked mention")
        let scroll = app.scrollViews["page.scroll"].firstMatch
        for _ in 0..<6 where !header.isHittable { scroll.scroll(byDeltaX: 0, deltaY: -800) }
        shot(app, "unlinked-mentions")
        let row = element(app, "unlinked.row")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the mention's row shows")
        rest(on: row)
        let link = element(app, "unlinked.link")
        XCTAssertTrue(link.waitForExistence(timeout: 10), "hovering the row shows its Link button")
        link.click()
        let text = waitForFile("Harbor flow.md") { $0.contains("[[Lighthouseflow") }
        print("[e2e] harbor after link: \(text)")
        XCTAssertTrue(text.contains("[[Lighthouseflow|lighthouseflow]]"), "the mention became a link, its words kept")
        XCTAssertTrue(header.waitForNonExistence(timeout: 10), "the linked mention left the list")
        shot(app, "unlinked-mentions-linked")
    }

    /// A task in Moveflow errands moves to the Moveflow project's Next
    /// section from its menu: out of its note, into the section.
    func testATaskMovesToAProjectSection() {
        let app = launch(["-kore.mac.tasksView", "all"])
        menu(app, "Tasks")
        let task = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'moveflowbox' OR label CONTAINS 'moveflowbox'")).firstMatch
        // The list makes its rows as they come into view, and this one is far down.
        let list = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        for _ in 0..<40 where !task.waitForExistence(timeout: 1) { list.scroll(byDeltaX: 0, deltaY: -240) }
        XCTAssertTrue(task.exists, "the Tasks page lists the seeded task")
        reveal(app, task)
        task.rightClick()
        let move = app.menuItems["Move to…"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 10), "the task menu offers Move to…")
        move.click()
        let rows = app.descendants(matching: .any).matching(identifier: "picker.row")
        let project = rows.matching(NSPredicate(format: "label == 'Moveflow'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 10), "the picker lists the Moveflow project")
        shot(app, "task-move-projects")
        project.click()
        let section = rows.matching(NSPredicate(format: "label == 'Next'")).firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 10), "the project's sections follow")
        shot(app, "task-move-sections")
        section.click()
        let target = waitForFile("Moveflow/Moveflow.md") { $0.contains("moveflowbox") }
        let source = waitForFile("Moveflow errands.md") { !$0.contains("moveflowbox") }
        print("[e2e] moveflow after move: \(target) | errands: \(source)")
        let next = target.range(of: "## Next")
        let moved = target.range(of: "- [ ] Pack the moveflowbox")
        XCTAssertNotNil(next, "the section is still there")
        XCTAssertNotNil(moved, "the task landed in the project")
        if let next, let moved { XCTAssertLessThan(next.lowerBound, moved.lowerBound, "under Next") }
        XCTAssertFalse(source.contains("moveflowbox"), "the task left its note")
        shot(app, "task-moved")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitForFile("Moveflow errands.md") { $0.contains("moveflowbox") }.contains("moveflowbox"), "⌘Z brings the task back")
        XCTAssertFalse(waitForFile("Moveflow/Moveflow.md") { !$0.contains("moveflowbox") }.contains("moveflowbox"), "and takes it out of the project")
    }

    /// Tasks from the keyboard: the row clicked is edited in place, ⌘-click
    /// adds a second one, `m` moves both to the project's Later section and
    /// the notice's Undo brings both back.
    func testTasksAreEditedAndMovedFromTheKeyboard() {
        let app = launch(["-kore.mac.tasksView", "all"])
        menu(app, "Tasks")
        app.buttons["Search tasks"].firstMatch.click()
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Search or #tag…'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the search field opens")
        search.click()
        search.typeText("keyflow")
        func task(_ word: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", word, word)).firstMatch
        }
        XCTAssertTrue(task("keyflowmap").waitForExistence(timeout: 30), "the Tasks page lists the seeded tasks")

        task("keyflowmap").click()
        let field = app.textFields["tasks.words"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "a click opens the row's words")
        shot(app, "task-edit-in-place")
        app.typeText(" twice")
        app.typeKey(.downArrow, modifierFlags: [])
        let edited = waitForFile("Keyflow errands.md") { $0.contains("- [ ] Fold the keyflowmap twice\n") }
        XCTAssertTrue(edited.contains("- [ ] Fold the keyflowmap twice\n"), "moving on keeps the words typed: \(edited)")

        XCUIElement.perform(withKeyModifiers: .command) { task("keyflowmap").click() }
        XCTAssertTrue(app.staticTexts["2 selected"].firstMatch.waitForExistence(timeout: 10), "the selection's bar counts both")
        shot(app, "tasks-selected")
        app.typeKey("m", modifierFlags: [])
        let rows = app.descendants(matching: .any).matching(identifier: "picker.row")
        let project = rows.matching(NSPredicate(format: "label == 'Moveflow'")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 10), "M opens the project picker")
        project.click()
        let section = rows.matching(NSPredicate(format: "label == 'Later'")).firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 10), "the project's sections follow")
        section.click()
        let target = waitForFile("Moveflow/Moveflow.md") { $0.contains("keyflowlamp") }
        XCTAssertTrue(target.contains("- [ ] Fold the keyflowmap twice\n- [ ] Charge the keyflowlamp\n"), "both land together, in order: \(target)")
        let source = waitForFile("Keyflow errands.md") { !$0.contains("keyflowlamp") }
        XCTAssertEqual(source, "# Keyflow errands\n\n- [ ] Water the keyflowplant\n", "both left their note, the third stayed")

        let undo = element(app, "notice.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "the notice offers Undo")
        shot(app, "tasks-moved")
        undo.click()
        XCTAssertEqual(waitForFile("Keyflow errands.md") { $0.contains("keyflowlamp") }, edited, "one Undo brings both back")
        XCTAssertFalse(waitForFile("Moveflow/Moveflow.md") { !$0.contains("keyflow") }.contains("keyflow"), "and takes both out of the project")
    }

    /// `[[` and `#` in a task's own field offer the vault's notes and tags:
    /// ↓ and Return belong to the card while it is open, to the rows after.
    /// ⇧⌘E opens the filters.
    func testATaskLinksANoteAndATagWhileItIsTyped() {
        let app = launch(["-kore.mac.tasksView", "all"])
        menu(app, "Tasks")
        app.buttons["Search tasks"].firstMatch.click()
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Search or #tag…'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the search field opens")
        search.click()
        search.typeText("linkflow")
        let task = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'linkflowchart' OR label CONTAINS 'linkflowchart'")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 30), "the Tasks page lists the seeded task")
        task.click()
        XCTAssertTrue(app.textFields["tasks.words"].firstMatch.waitForExistence(timeout: 10), "a click opens the row's words")

        app.typeText(" [[Harbor")
        let note = app.staticTexts.matching(NSPredicate(format: "value == 'Harbor flow' OR label == 'Harbor flow'")).firstMatch
        print("[e2e] note card read: \(note.waitForExistence(timeout: 5))")
        shot(app, "task-link-card")
        app.typeText("\r")
        sleep(1)
        app.typeText(" #linkflowt")
        let tag = app.staticTexts.matching(NSPredicate(format: "value == 'linkflowtag' OR label == 'linkflowtag'")).firstMatch
        print("[e2e] tag card read: \(tag.waitForExistence(timeout: 5))")
        shot(app, "task-tag-card")
        app.typeText("\r")
        sleep(1)
        app.typeKey(.downArrow, modifierFlags: [])
        let line = "- [ ] Read the linkflowchart [[Harbor flow]] #linkflowtag\n- [ ] File the linkflowmemo\n"
        let text = waitForFile("Linkflow errands.md") { $0.contains(line) }
        XCTAssertTrue(text.contains(line), "the row keeps the link and the tag: \(text)")

        app.typeKey("e", modifierFlags: [.command, .shift])
        let archived = app.menuItems["Show archived tasks"].firstMatch
        XCTAssertTrue(archived.waitForExistence(timeout: 10), "⇧⌘E opens the filters from the field")
        shot(app, "task-filters")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(archived.waitForNonExistence(timeout: 10), "Esc closes them")
        app.buttons["tasks.filters"].firstMatch.click()
        XCTAssertTrue(archived.waitForExistence(timeout: 10), "a click opens the same menu")
        archived.click()
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.menuItems["Clear filters"].firstMatch.waitForExistence(timeout: 10), "the choice was kept")
        app.menuItems["Clear filters"].firstMatch.click()
    }

    /// A reply that read the note beside the chat shows "1 note" over it,
    /// opens to the note, and the header's Notes in this chat lists it.
    func testAChatReplyShowsTheNotesItRead() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        quickOpen(app, "Project Atlas")
        sleep(1)
        menu(app, "Split Right")
        sleep(1)
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the chat opens")
        field.click()
        field.typeText("What's still open?\r")
        let pill = element(app, "chat.sources")
        XCTAssertTrue(pill.waitForExistence(timeout: 20), "the reply shows the notes it read")
        print("[e2e] sources pill: \(pill.label)")
        pill.click()
        let row = element(app, "chat.source")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the pill opens to the notes")
        shot(app, "chat-sources")
        let button = element(app, "chat.notesButton")
        XCTAssertTrue(button.exists, "the header has Notes in this chat")
        button.click()
        let overview = element(app, "chat.notesOverview")
        XCTAssertTrue(overview.waitForExistence(timeout: 5), "Notes in this chat opens")
        XCTAssertTrue(overview.descendants(matching: .any).matching(identifier: "chat.source").firstMatch.exists, "it lists the note")
        shot(app, "chat-notes-overview")
    }

    /// Similar notes open in a split of their own beside the day (Mario
    /// 2026-12-21), from View > Similar Notes as from •••.
    func testSimilarNotesOpenInASplitBesideTheDay() {
        let app = launch()
        XCTAssertTrue(element(app, "onThisDay.toggle").waitForExistence(timeout: 30), "today's daily opens")
        menu(app, "Similar Notes")
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Similar to'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the split says what it shows")
        let panes = app.descendants(matching: .any).matching(identifier: "page.scroll")
        print("[e2e] similar split: panes \(panes.count)")
        shot(app, "similar-notes-split")
    }

    /// Lock from AI on a day locks that day, not the note open before it
    /// (0.2.46 locked the other note, and AI could still read the day).
    func testLockingADayLocksThatDay() throws {
        let app = launch()
        XCTAssertTrue(element(app, "onThisDay.toggle").waitForExistence(timeout: 30), "today's daily opens")
        quickOpen(app, "Lighthouseflow")
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'tab.item' AND label == 'Lighthouseflow'")).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 30), "another note opens")
        sleep(1)
        menu(app, "Today")
        XCTAssertTrue(element(app, "onThisDay.toggle").waitForExistence(timeout: 30), "back on the day")
        let days = try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("daily").path)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd"
        let day = "daily/\(stamp.string(from: Date())).md"
        XCTAssertTrue(days.contains(String(day.dropFirst(6))), "today's file is in \(days)")
        let other = waitForFile("Lighthouseflow.md") { !$0.isEmpty }

        pageAction(app, "Lock from AI")
        XCTAssertTrue(waitForFile(day) { $0.contains("private: true") }.contains("private: true"), "the day is locked")
        XCTAssertEqual(waitForFile("Lighthouseflow.md") { $0 != other }, other, "the note open before is as it was")
        shot(app, "day-locked")
        pageAction(app, "Unlock")
        XCTAssertFalse(waitForFile(day) { !$0.contains("private: true") }.contains("private: true"), "and unlocked again")
    }

    /// One row of the page's ••• menu.
    private func pageAction(_ app: XCUIApplication, _ title: String) {
        app.buttons["More"].firstMatch.click()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR title == %@ OR value == %@", title, title, title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the page's menu has \(title)")
        row.click()
    }
}
