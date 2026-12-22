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
        XCTAssertEqual(Set(rows.allElementsBoundByIndex.map(\.label)), ["Claude", "Codex"])
        shot(app, "away-card-undo")
        app.typeKey(.escape, modifierFlags: [])
        card.buttons["Keep"].firstMatch.click()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "Keep clears the card")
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
