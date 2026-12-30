import XCTest

/// The chat beside a note (Mario 2026-12-20): Chat opened in a split reads
/// the note next to it, shown as a pill over the field that can be taken
/// off; the model chip opens the menu of each engine's current models, and a
/// pick moves to the chip. The demo engine answers, so nothing leaves the runner.
final class ChatFlowUITests: KoreFlowTestCase {
    func testAChatInASplitReadsTheNoteBesideIt() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        quickOpen(app, "Project Atlas")
        sleep(1)
        menu(app, "Split Right")
        sleep(1)
        menu(app, "Chat")

        let pill = element(app, "chat.context.note")
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the note beside the chat rides its context")
        // A Mac static text carries its words in its value.
        let named = (pill.value as? String).map { $0 + pill.label } ?? pill.label
        XCTAssertTrue(named.contains("Project Atlas"), "the pill names the note: \(named)")
        XCTAssertTrue(element(app, "chat.empty").exists, "a new chat shows its empty page")
        shot(app, "chat-split-empty")

        // The model chip opens the menu; a pick moves to the chip.
        let chip = element(app, "chat.model")
        XCTAssertTrue(chip.exists, "the model chip")
        chip.click()
        let sonnet = element(app, "model-claude-cli/sonnet")
        XCTAssertTrue(sonnet.waitForExistence(timeout: 10), "Claude Code's current models")
        XCTAssertTrue(element(app, "model-codex-cli/gpt-6.3-astra").exists, "Codex's newest model")
        XCTAssertTrue(element(app, "model-apple/apple").exists, "the on-device model")
        shot(app, "chat-model-menu")
        sonnet.click()
        XCTAssertTrue(chip.label.contains("Sonnet 5.6") || app.descendants(matching: .any)["Model: Sonnet 5.6"].waitForExistence(timeout: 5),
                      "the chip shows the pick: \(chip.label)")

        // A message carries the split's note; the answer comes back.
        let field = element(app, "chat.composer")
        field.click()
        field.typeText("What's still open?\r")
        sleep(4)
        XCTAssertFalse(element(app, "chat.empty").exists, "the conversation replaced the empty page")
        shot(app, "chat-split-reply")
        // In a narrow pane the answer is a little longer than the page.
        let question = app.staticTexts.matching(NSPredicate(format: "value CONTAINS 'Attached: Project Atlas'")).firstMatch
        XCTAssertTrue(question.exists, "the question")
        let asked = question.frame
        XCTAssertTrue(self.named(app, "Stop").waitForNonExistence(timeout: 40), "the answer ends")
        for second in 1...4 {
            sleep(1)
            let status = element(app, "chat.status").frame, end = app.buttons["Copy reply"].firstMatch.frame
            print("[e2e] split \(second): question \(question.frame), status \(status), end \(end), arrow \(element(app, "chat-scroll-to-end").exists)")
        }
        shot(app, "chat-split-answered")
        XCTAssertEqual(question.frame.minY, asked.minY, accuracy: 2, "the page stayed where it was")
        XCTAssertEqual(question.frame.maxX, asked.maxX, accuracy: 1, "nor did it move sideways")

        // Taking the note off empties the context.
        let close = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Leave Project Atlas out'")).firstMatch
        if close.waitForExistence(timeout: 3) {
            close.click()
            XCTAssertFalse(element(app, "chat.context.note").waitForExistence(timeout: 2), "the pill went")
        }

        // One more pane: the question still reads as a line, not a word on each.
        menu(app, "Split Right")
        sleep(1)
        shot(app, "chat-narrowest")
        XCTAssertGreaterThan(question.frame.width, 60, "the bubble keeps room for its words")
    }

    /// Chat opened on a note is about it, with no split.
    func testAChatOpenedOnANoteIsAboutIt() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        quickOpen(app, "Project Atlas")
        sleep(1)
        menu(app, "Chat")
        let pill = element(app, "chat.context.note")
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "the note rides the chat")
        let named = (pill.value as? String).map { $0 + pill.label } ?? pill.label
        XCTAssertTrue(named.contains("Project Atlas"), "the pill names the note: \(named)")
        shot(app, "chat-on-note")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Leave Project Atlas out'")).firstMatch.click()
        XCTAssertTrue(pill.waitForNonExistence(timeout: 5), "✕ takes it off")
        // From a page that is no note, the chat is about the whole vault.
        menu(app, "New Chat")
        menu(app, "All Notes")
        sleep(1)
        menu(app, "Chat")
        XCTAssertTrue(element(app, "chat.composer").waitForExistence(timeout: 10), "the chat is back")
        XCTAssertFalse(pill.exists, "no note from All notes")
    }

    /// A table in an answer is a table, on a wide page and in a narrow split,
    /// and what follows a step is a paragraph of its own.
    func testAnAnswersTableIsATable() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the chat opens")
        field.click()
        field.typeText("Show a table of my types\r")
        func said(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
        }
        let status = element(app, "chat.status")
        XCTAssertTrue(status.waitForExistence(timeout: 10), "one line says what the AI does now")
        shot(app, "chat-status")
        XCTAssertTrue(element(app, "chat.table").waitForExistence(timeout: 20), "the table")
        XCTAssertTrue(said("That's all of them.").waitForExistence(timeout: 1), "the answer comes whole, its last words with its table")
        XCTAssertFalse(said("|---").exists, "no raw table")
        XCTAssertFalse(said("first.Here").exists, "a paragraph after the step")
        shot(app, "chat-table")
        XCTAssertTrue(named(app, "Worked \u{00B7} 1 step").waitForExistence(timeout: 5), "the line ends on what it did")
        status.click()
        XCTAssertTrue(element(app, "chat.steps").waitForExistence(timeout: 5), "a click opens the steps")
        shot(app, "chat-steps")
        status.click()
        menu(app, "Split Right")
        sleep(1)
        shot(app, "chat-table-narrow")
    }

    /// A question goes to the top and stays there; ↓ shows over an answer
    /// longer than the page, goes to its end, and leaves.
    func testAQuestionGoesToTheTopAndTheArrowToTheEnd() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the chat opens")
        func said(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
        }
        let latest = element(app, "chat-scroll-to-end"), window = app.windows.firstMatch.frame
        for question in ["Show a table of my types", "Summarize my week", "Plan my day, slowly"] {
            field.click()
            field.typeText(question + "\r")
            XCTAssertTrue(said(question).waitForExistence(timeout: 5), question)
            sleep(1)
            let asked = said(question).frame.minY
            XCTAssertLessThan(asked, window.minY + 180, "\(question): at the top")
            shot(app, "chat-asked")
            XCTAssertTrue(named(app, "Stop").waitForNonExistence(timeout: 40), "the answer ends")
            sleep(1)
            XCTAssertEqual(said(question).frame.minY, asked, accuracy: 2, "\(question): the page stayed where it was")
        }
        shot(app, "chat-answered")
        // Back up at the first question, the last answer is far below.
        app.scrollViews.containing(.any, identifier: "chat.status").firstMatch.scroll(byDeltaX: 0, deltaY: 1500)
        XCTAssertTrue(latest.waitForExistence(timeout: 5), "↓ over text still to read")
        shot(app, "chat-arrow")
        for _ in 0..<2 where latest.exists { latest.click(); sleep(1) }
        XCTAssertFalse(latest.exists, "at the end ↓ leaves")
    }

    /// Return sends while an answer is on its way, Esc stops it, and words not
    /// sent are still there after another page.
    func testWritingWhileItAnswersAndLeavingWithWordsNotSent() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the chat opens")
        func words() -> String { field.value as? String ?? "" }
        field.click()
        field.typeText("Plan my day, slowly\r")
        XCTAssertTrue(named(app, "Stop").waitForExistence(timeout: 5), "the answer is on its way")
        field.typeText("Only the tasks, slowly\r")
        XCTAssertTrue(named(app, "Only the tasks, slowly").waitForExistence(timeout: 5), "Return sent it")
        XCTAssertEqual(words(), "", "and emptied the field")
        XCTAssertTrue(named(app, "Stop").exists, "the new answer is on its way")

        field.typeText("And after lunch")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(named(app, "Stop").waitForNonExistence(timeout: 3), "Esc stopped it")
        XCTAssertEqual(words(), "And after lunch", "the words stay")
        shot(app, "chat-stopped-with-words")

        quickOpen(app, "Project Atlas")
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "another page")
        menu(app, "Chat")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "back in the chat")
        XCTAssertEqual(words(), "And after lunch")
        sleep(1)
        // No click: the chat opens with the keyboard in its field.
        app.typeText(" too")
        XCTAssertEqual(words(), "And after lunch too", "typing goes on after the kept words")
        menu(app, "New Chat")
        sleep(1)
        XCTAssertEqual(words(), "", "a new chat doesn't take another's words")
    }

    /// A note and a picture an answer points at are a card and a picture,
    /// and a picture on the web stays a link.
    func testAnAnswerShowsItsNoteAndItsPicture() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the chat opens")
        field.click()
        field.typeText("Show the plan as a card\r")
        func said(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
        }
        XCTAssertTrue(said("That's the whole plan.").waitForExistence(timeout: 40), "the answer ends")
        let card = element(app, "chat.note-card"), picture = element(app, "chat.picture")
        XCTAssertTrue(card.exists, "the note's card")
        XCTAssertTrue(picture.waitForExistence(timeout: 5), "the picture")
        XCTAssertGreaterThan(picture.frame.height, 100, "it is drawn, not named")
        XCTAssertTrue(said("World map").exists, "the picture on the web is a link")
        for raw in ["::note", "![", "---"] { XCTAssertFalse(said(raw).exists, "no raw \(raw)") }
        shot(app, "chat-embeds")
        card.click()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "the card opens its note")
        shot(app, "chat-embeds-opened")
    }

    /// The notes an answer rests on read by title in a row under their point,
    /// a day in a title stays in it, and a click opens the note.
    func testAnAnswersSourcesReadAsNotes() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the chat opens")
        field.click()
        field.typeText("My week with its sources\r")
        func said(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
        }
        XCTAssertTrue(said("That's the week.").waitForExistence(timeout: 40), "the answer ends")
        func source(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier == 'chat.source' AND label == %@", "Open \(title)")).firstMatch
        }
        for title in ["A shared oven", "Project Atlas", "Oven notes 2026-12-21"] { XCTAssertTrue(source(title).exists, title) }
        for raw in ["0930", "kore-note", "]("] { XCTAssertFalse(said(raw).exists, "no raw \(raw)") }
        XCTAssertFalse(source("Ada Lovelace").exists, "a long row folds")
        shot(app, "chat-sources")
        element(app, "chat.sources.more").click()
        XCTAssertTrue(source("Ada Lovelace").waitForExistence(timeout: 5), "and opens")
        shot(app, "chat-sources-all")
        source("Project Atlas").click()
        XCTAssertTrue(source("Project Atlas").waitForNonExistence(timeout: 10), "a click opens the note")
        shot(app, "chat-sources-opened")
    }

    /// The notes an answer used are a row of cards under it: they come as they
    /// are read, one is as large as another, a button brings the rest, one no
    /// longer there says so, and a click opens the note.
    func testAnAnswersNotesAreCardsUnderIt() {
        let app = launch(["-KoreDemoChat", "YES", "-chat.name", "Mario"])
        menu(app, "Chat")
        let field = element(app, "chat.composer")
        XCTAssertTrue(field.waitForExistence(timeout: 15), "the chat opens")
        field.click()
        field.typeText("My day, with the notes used\r")
        func card(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier == 'chat.note' AND label BEGINSWITH %@", title)).firstMatch
        }
        let atlas = card("Project Atlas")
        XCTAssertTrue(atlas.waitForExistence(timeout: 20), "the cards come as the notes are read")
        XCTAssertTrue(app.buttons["Copy reply"].firstMatch.waitForExistence(timeout: 40), "the answer ends")
        XCTAssertEqual(element(app, "chat.status").label, "Read 6 notes")
        sleep(2)
        let row = element(app, "chat.notes")
        app.scrollViews.containing(.any, identifier: "chat.notes").firstMatch.scroll(byDeltaX: 0, deltaY: -2000)
        sleep(1)
        shot(app, "chat-note-cards")
        for title in ["Project Atlas", "Ada Lovelace"] {
            XCTAssertEqual(card(title).frame.width, 168, accuracy: 1, title)
            XCTAssertEqual(card(title).frame.height, 196, accuracy: 1, title)
        }
        let copy = app.buttons["Copy reply"].firstMatch
        XCTAssertGreaterThan(copy.frame.minY, atlas.frame.maxY, "the actions are under the cards")
        row.hover()
        let more = app.buttons["More notes"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "the row goes on")
        shot(app, "chat-note-cards-hover")
        more.click()
        XCTAssertTrue(app.buttons["Previous notes"].firstMatch.waitForExistence(timeout: 5), "and back")
        if more.exists { more.click() }
        sleep(1)
        shot(app, "chat-note-cards-end")
        XCTAssertFalse(more.exists, "nothing after the last card")
        XCTAssertTrue(element(app, "chat.note-quiet").exists, "a note no longer there says so")
        card("Writing well").click()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "a click opens the note")
    }

    /// Settings > AI in Kore picks the model new chats start on, and takes a
    /// model out of the chat's menu.
    func testSettingsPickTheDefaultAndTheShownModels() {
        let app = launch(["-KoreDemoChat", "YES"])
        menu(app, "Settings…")
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", "AI in Kore", "AI in Kore")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "Settings opens")
        page.click()
        let standard = element(app, "model-default")
        XCTAssertTrue(standard.waitForExistence(timeout: 10), "the default model's menu")
        shot(app, "settings-models")
        pick(app, "Sonnet 5.6", from: standard)
        XCTAssertTrue(element(app, "chat.effort").waitForExistence(timeout: 5), "Sonnet takes an effort")
        element(app, "model-shown-claude-cli/haiku").click()
        app.typeKey(.escape, modifierFlags: [])
        let left = standard.waitForNonExistence(timeout: 5)
        shot(app, "settings-after-escape")
        XCTAssertTrue(left, "Escape puts Settings away")

        menu(app, "Chat")
        let chip = element(app, "chat.model")
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "the model chip")
        let options = named(app, "Chat options"), split = named(app, "Split")
        XCTAssertTrue(options.exists && split.exists, "the chat's options and the pane's split")
        XCTAssertFalse(options.frame.intersects(split.frame), "each has its own place: \(options.frame) \(split.frame)")
        XCTAssertTrue(named(app, "Model: Sonnet 5.6").exists, "a new chat starts on the default: \(chip.label)")
        chip.click()
        XCTAssertTrue(element(app, "model-claude-cli/sonnet").waitForExistence(timeout: 10), "the menu opens")
        XCTAssertFalse(element(app, "model-claude-cli/haiku").exists, "the hidden model left the menu")
        shot(app, "chat-menu-after-settings")
    }
}
