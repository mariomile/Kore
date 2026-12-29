import XCTest

/// Kore's pickers, not system menus (Mario 2026-12-20, "questi vanno fatti
/// per bene con il nostro design system, come tauri"): Add tag and a select
/// value open a search with the choices under it, and the tab strip's +
/// asks what the new tab opens.
final class PickerFlowUITests: KoreFlowTestCase {
    func testAddTagOpensThePickerAndCreatesATypedTag() {
        let app = launch()
        quickOpen(app, "Compass")
        let add = app.buttons["Add tag"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15), "the note's tags have their +")
        add.click()
        let field = app.popovers.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Add tag opens Kore's picker, a search field first")
        shot(app, "picker-tags")
        field.typeText("roadmap")
        let create = app.popovers.descendants(matching: .any).matching(identifier: "picker.row")
            .matching(NSPredicate(format: "label == 'Create #roadmap'")).firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5), "a typed name offers Create #roadmap")
        shot(app, "picker-tags-create")
        field.typeText("\r")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the pick closes the picker")
        XCTAssertTrue(app.staticTexts["roadmap"].firstMatch.waitForExistence(timeout: 10), "the note carries #roadmap")
    }

    func testASelectValueOpensItsOptionsInColour() {
        let app = launch()
        quickOpen(app, "Compass")
        let priority = app.buttons["Priority"].firstMatch
        XCTAssertTrue(priority.waitForExistence(timeout: 15), "the note shows its Priority")
        priority.click()
        let rows = app.popovers.descendants(matching: .any).matching(identifier: "picker.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "the value opens Kore's option picker")
        let labels = rows.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(["Low", "Medium", "High"].allSatisfy(labels.contains), "the type's options are listed: \(labels)")
        shot(app, "picker-select")
        rows.matching(NSPredicate(format: "label == 'High'")).firstMatch.click()
        let picked = NSPredicate(format: "value == 'High'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: picked, evaluatedWith: priority)], timeout: 10), .completed,
                       "the pick is the note's Priority: \(priority.value ?? "nil")")
    }

    /// Options wider than the picker (an episode's `runs:`) once pushed the
    /// field and every row off its left edge (Mario 2026-12-22).
    func testLongOptionsStayInsideThePicker() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            for (note, body, shotName) in [("Episode flow", "Episode flow body", "picker-runs"), ("Long option flow", "Long option body", "picker-long")] {
                quickOpen(app, note)
                let text = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", body, body)).firstMatch
                XCTAssertTrue(text.waitForExistence(timeout: 30), "\(note) opens")
                let runs = app.buttons["runs"].firstMatch
                XCTAssertTrue(runs.waitForExistence(timeout: 30), "\(note) shows its runs")
                runs.click()
                let picker = app.popovers.firstMatch
                let field = picker.textFields.firstMatch
                XCTAssertTrue(field.waitForExistence(timeout: 10), "the value opens its picker")
                let rows = picker.descendants(matching: .any).matching(identifier: "picker.row").allElementsBoundByIndex
                XCTAssertGreaterThan(rows.count, 3, "the options and Clear are listed")
                shot(app, "\(shotName)-\(theme)")
                let edges = picker.frame
                XCTAssertGreaterThan(field.frame.minX, edges.minX, "the field starts inside the picker: \(field.frame) in \(edges)")
                for row in rows {
                    XCTAssertGreaterThan(row.frame.minX, edges.minX, "\(row.label) starts inside the picker: \(row.frame) in \(edges)")
                    XCTAssertLessThan(row.frame.maxX, edges.maxX, "\(row.label) ends inside the picker: \(row.frame) in \(edges)")
                    XCTAssertEqual(row.frame.minX, rows[0].frame.minX, accuracy: 1, "the rows share their left edge")
                }
                app.typeKey(.escape, modifierFlags: [])
                XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Esc closes the picker")
            }
            app.terminate()
        }
    }

    func testTheTabStripPlusAsksWhatTheTabOpens() {
        let app = launch(["-kore.mac.sidebarTabs", "NO"])
        let plus = element(app, "tabs.new")
        XCTAssertTrue(plus.waitForExistence(timeout: 30), "the tab strip has its +")
        plus.click()
        let rows = app.popovers.descendants(matching: .any).matching(identifier: "picker.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "the + opens a picker")
        let labels = rows.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels, ["Today", "Chat", "Notes", "Tasks", "Graph", "Canvases"], "the kinds a tab opens on")
        shot(app, "picker-new-tab")
        rows.matching(NSPredicate(format: "label == 'Canvases'")).firstMatch.click()
        XCTAssertTrue(element(app, "canvas.new").waitForExistence(timeout: 15), "the new tab opens on Canvases")
        let tabs = app.descendants(matching: .any).matching(identifier: "tab.item").allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(tabs.contains("Canvases"), "a Canvases tab is on the strip: \(tabs)")
    }
}

/// Agents' work since you last wrote, over today's daily (Tauri's AwayCard,
/// Mario 2026-12-20: "su native abbiamo questo?").
final class AwayCardFlowUITests: KoreFlowTestCase {
    func testWhileYouWereAwayListsTheAgentsAndKeepClearsIt() {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let app = launch(["-KoreAgentInkSeed", vault + "/.ink-seed.json"])
        let card = element(app, "away.card")
        if !card.waitForExistence(timeout: 30) {
            shot(app, "away-missing")
            let words = app.staticTexts.allElementsBoundByIndex.prefix(40).map { "\($0.label)|\(($0.value as? String) ?? "")" }
            print("[e2e] away missing, texts: \(words)")
        }
        XCTAssertTrue(card.exists, "today's daily shows While you were away")
        let summary = element(app, "away.summary")
        let words = "\(summary.label) \((summary.value as? String) ?? "")"
        print("[e2e] away summary: \(words)")
        XCTAssertTrue(words.contains("Claude") && words.contains("Codex"), "one sentence per agent")
        shot(app, "away-card")
        card.buttons["Undo"].firstMatch.click()
        let rows = app.popovers.descendants(matching: .any).matching(identifier: "picker.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "two agents: Undo asks whose work")
        // The vault's history holds another agent's work (ActivityUndoFlowUITests'),
        // listed here too until something commits as the owner.
        let agents = rows.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(agents.filter { $0 != "Flow agent" }.sorted(), ["Claude", "Codex"])
        shot(app, "away-card-undo")
        app.typeKey(.escape, modifierFlags: [])
        card.buttons["Keep"].firstMatch.click()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "Keep clears the card")
    }

    /// Undo after writing in both notes an agent touched: the line it added
    /// goes, the note it made stays, and so does every typed word.
    func testUndoKeepsWhatWasTypedInTheAgentsNotes() {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        func file(_ name: String) -> String { (try? String(contentsOfFile: "\(vault)/\(name).md", encoding: .utf8)) ?? "" }
        func waitFor(_ name: String, until done: (String) -> Bool) -> String {
            for _ in 0..<40 where !done(file(name)) { usleep(250_000) }
            return file(name)
        }
        let app = launch(["-KoreAgentInkSeed", vault + "/.ink-seed-undo.json"])
        for (name, words) in [("Away edited flow", "Typed in the edited note"), ("Away made flow", "Typed in the made note")] {
            quickOpen(app, name)
            let editor = app.textViews.firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 15), "\(name) opens")
            sleep(1)
            editor.click()
            app.typeKey(.downArrow, modifierFlags: .command)
            app.typeText("\r\(words)")
            XCTAssertTrue(waitFor(name) { $0.contains(words) }.contains(words), "the typed line is saved in \(name)")
        }

        menu(app, "Today")
        let card = element(app, "away.card")
        XCTAssertTrue(card.waitForExistence(timeout: 15), "today's daily shows While you were away")
        card.buttons["Undo"].firstMatch.click()
        // Runs of the other flow still there: Undo asks whose work.
        let row = app.popovers.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'picker.row' AND label == 'Gemini'")).firstMatch
        if row.waitForExistence(timeout: 3) { row.click() }
        XCTAssertTrue(named(app, "Undo Gemini’s changes?").waitForExistence(timeout: 10), "Undo asks first")
        shot(app, "away-undo-ask")
        app.typeKey(.return, modifierFlags: [])

        let said = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'you added to it since' OR value CONTAINS 'you added to it since'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 5), "Kore says which note it left, and why")
        shot(app, "away-undo-done")
        let edited = waitFor("Away edited flow") { !$0.contains("Left by the agent.") }
        XCTAssertFalse(edited.contains("Left by the agent."), "the agent's line is out: \(edited)")
        XCTAssertTrue(edited.contains("Written before the agent.") && edited.contains("Typed in the edited note"), "the rest stays: \(edited)")
        let made = file("Away made flow")
        XCTAssertTrue(made.contains("Made by the agent.") && made.contains("Typed in the made note"), "the note written in stays whole: \(made)")
    }
}

/// Callouts as one tinted block with real bullets (Mario 2026-12-20, "da
/// migliorare visualizzazione Callout").
final class CalloutFlowUITests: KoreFlowTestCase {
    func testACalloutWithAListOpens() {
        let app = launch()
        quickOpen(app, "Callout sample")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 15), "the note opens")
        sleep(1)
        let text = (app.textViews.firstMatch.value as? String) ?? ""
        XCTAssertTrue(text.contains("> - 401 means who are you"), "the file keeps its Markdown")
        shot(app, "callout-list")
        // Opening a note names the window after it: the traffic lights stay on
        // the title bar's line (AppKit put them back in the corner).
        let window = app.windows.firstMatch, close = window.buttons[XCUIIdentifierCloseWindow]
        XCTAssertEqual(close.frame.midY - window.frame.minY, 22, accuracy: 4, "the traffic lights sit on the 44 pt title bar's line")
        // A link that opens its line: its pill on the text column, the grip clear of it (Mario 2026-12-20).
        XCTAssertTrue(text.contains("[Sahil Bloom on Twitter / X]"), "the mention line is there")
        app.textViews.firstMatch.typeKey(.downArrow, modifierFlags: .command)
        sleep(1)
        shot(app, "mention-line-start")
    }
}

/// A note card dragged onto a folder moves there (Mario 2026-12-20: "qui
/// devo poter draggare le note nei folder").
final class NoteDragFlowUITests: KoreFlowTestCase {
    func testDraggingANoteCardOntoASidebarFolderMovesIt() {
        let app = launch(["-kore.mac.notesLayout", "cards"])
        let inbox = element(app, "sidebar.folder.Inbox")
        XCTAssertTrue(inbox.waitForExistence(timeout: 30), "the sidebar lists Inbox")
        inbox.click()
        let cards = app.descendants(matching: .any).matching(identifier: "note.card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15), "Inbox shows its note as a card")
        sleep(1)
        let before = cards.count
        let target = element(app, "sidebar.folder.Archive")
        XCTAssertTrue(target.waitForExistence(timeout: 10), "the sidebar lists Archive")
        cards.firstMatch.click(forDuration: 0.6, thenDragTo: target)
        let end = Date().addingTimeInterval(10)
        while cards.count == before, Date() < end { usleep(300_000) }
        print("[e2e] cards before \(before) after \(cards.count)")
        XCTAssertEqual(cards.count, before - 1, "the note left Inbox")
        shot(app, "note-drag-moved")
        target.click()
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10), "Archive shows its notes")
    }
}
