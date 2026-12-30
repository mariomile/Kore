import XCTest

/// Typing in the chat on the real app: the header stays below the status bar
/// and the composer above the keys, ↓ keeps away from a chat already at its
/// end, and a tap, a scroll or a pull on the composer lowers the keyboard.
final class ChatKeyboardUITests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var keyboard: XCUIElement { app.keyboards.firstMatch }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25)
        Thread.sleep(forTimeInterval: 1.2)
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the composer")
    }

    private var field: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue IN %@", ["Ask your notes anything…", "Reply…"])).firstMatch
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func type() {
        field.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 6), "the keyboard is up")
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func pageFits(_ when: String) {
        XCTAssertGreaterThan(app.buttons["Close"].firstMatch.frame.minY, 50, "\(when): the header is below the status bar")
        XCTAssertLessThanOrEqual(app.buttons["Add"].firstMatch.frame.maxY, keyboard.frame.minY, "\(when): the composer's buttons are above the keys")
    }

    private func drag(from start: CGVector, by distance: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: .zero).withOffset(start)
        origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: distance)))
    }

    func testTypingKeepsThePageInPlaceAndTheKeyboardGoes() {
        type()
        pageFits("a new chat")
        shot("chat-keyboard-new")

        // Pulled down from the composer's own row.
        let row = app.buttons["Add"].firstMatch.frame
        drag(from: CGVector(dx: app.frame.midX, dy: row.midY), by: 160)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "a pull on the composer's row lowers the keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 2), "and Chat stays open")
        type()
        drag(from: CGVector(dx: field.frame.midX, dy: field.frame.midY), by: 200)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "a pull on the text field lowers the keyboard")
        XCTAssertTrue(field.waitForExistence(timeout: 2), "and Chat stays open")

        type()
        app.typeText("What is open today?")
        app.buttons["Send"].firstMatch.tap()
        if !keyboard.exists { type() }
        let latest = app.buttons["chat-scroll-to-end"].firstMatch
        XCTAssertFalse(latest.exists, "a short chat has nothing further down")
        shot("chat-keyboard-thinking")
        // Not by Send: the keyboard has one of its own.
        XCTAssertTrue(app.buttons["chat-copy-reply"].firstMatch.waitForExistence(timeout: 20), "the reply ends")
        Thread.sleep(forTimeInterval: 1)
        pageFits("a chat with a reply")
        XCTAssertTrue(latest.exists, "the answer goes on under the composer")
        shot("chat-keyboard-reply")

        // The empty strip beside the text, away from links and buttons.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: 220)).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "a tap on the page lowers the keyboard")

        type()
        // Beside ↓, which stands in the middle over the composer.
        drag(from: CGVector(dx: 40, dy: field.frame.minY - 60), by: -120)
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4), "reading on lowers the keyboard")
        XCTAssertTrue(field.exists, "and Chat stays open")
        shot("chat-keyboard-gone")
    }

    /// A table in an answer is a table that fits the phone or scrolls.
    func testAnAnswersTableIsATable() {
        type()
        app.typeText("Show a table of my types")
        app.buttons["Send"].firstMatch.tap()
        func said(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        }
        let table = app.descendants(matching: .any).matching(identifier: "chat.table").firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 20), "the table")
        // Watched while it arrives: the pipes never show as words.
        let end = said("That's all of them."), raw = said("| Type"), limit = Date().addingTimeInterval(30)
        while !end.exists, Date() < limit { XCTAssertFalse(raw.exists, "no raw table while it arrives") }
        XCTAssertTrue(end.exists, "the answer ends")
        XCTAssertFalse(said("|---").exists, "no raw table")
        XCTAssertFalse(said("first.Here").exists, "a paragraph after the step")
        shot("chat-table")
    }

    /// A note and a picture an answer points at are a card and a picture,
    /// and a picture on the web stays a link.
    func testAnAnswerShowsItsNoteAndItsPicture() throws {
        let picture = URL(fileURLWithPath: try XCTUnwrap(env["KORE_VAULT"])).appendingPathComponent("assets/atlas.png")
        try FileManager.default.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        let size = CGSize(width: 900, height: 600), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        try UIGraphicsImageRenderer(size: size, format: format).pngData {
            UIColor.systemTeal.setFill(); $0.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill(); $0.cgContext.fillEllipse(in: CGRect(x: 300, y: 150, width: 300, height: 300))
        }.write(to: picture)
        defer { try? FileManager.default.removeItem(at: picture) }

        type()
        app.typeText("Show the plan as a card")
        app.buttons["Send"].firstMatch.tap()
        func said(_ words: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        }
        XCTAssertTrue(said("That's the whole plan.").waitForExistence(timeout: 40), "the answer ends")
        let card = app.buttons["Open Project Atlas"].firstMatch
        XCTAssertTrue(card.exists, "the note's card")
        let drawn = app.descendants(matching: .any).matching(identifier: "chat.picture").firstMatch
        XCTAssertTrue(drawn.waitForExistence(timeout: 5), "the picture")
        XCTAssertGreaterThan(drawn.frame.height, 180, "it is drawn, not named")
        XCTAssertTrue(said("World map").exists, "the picture on the web is a link")
        for raw in ["::note", "![", "---"] { XCTAssertFalse(said(raw).exists, "no raw \(raw)") }
        shot("chat-embeds")
        card.tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Atlas'")).firstMatch.waitForExistence(timeout: 8), "the card opens its note")
    }

    /// The notes an answer rests on read by title under their point, a long
    /// list folds, and a tap opens the note.
    func testAnAnswersSourcesReadAsNotes() throws {
        // A note whose file name is a moment and a slug, as agents write them:
        // there before the app opens the vault.
        app.terminate()
        let file = URL(fileURLWithPath: try XCTUnwrap(env["KORE_VAULT"])).appendingPathComponent("Inbox/2026-12-21-0930-one-oven-for-two-shops.md")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# A shared oven\nThe trial runs in two shops.\n".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        app.launch()
        XCTAssertTrue(app.buttons["Chat"].firstMatch.waitForExistence(timeout: 25))
        Thread.sleep(forTimeInterval: 1.2)
        app.buttons["Chat"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the composer")

        type()
        app.typeText("My week with its sources")
        app.buttons["Send"].firstMatch.tap()
        func said(_ words: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        }
        XCTAssertTrue(said("That's the week.").waitForExistence(timeout: 40), "the answer ends")
        func source(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier == 'chat.source' AND label == %@", "Open \(title)")).firstMatch
        }
        for title in ["A shared oven", "Project Atlas", "Oven notes 2026-12-21"] {
            XCTAssertTrue(source(title).exists, title)
            XCTAssertGreaterThanOrEqual(source(title).frame.height, 43.5, "\(title): a full touch target")
        }
        for raw in ["0930", "kore-note", "]("] { XCTAssertFalse(said(raw).exists, "no raw \(raw)") }
        XCTAssertFalse(source("Ada Lovelace").exists, "a long list folds")
        shot("chat-sources")
        app.buttons["chat.sources.more"].firstMatch.tap()
        XCTAssertTrue(source("Ada Lovelace").waitForExistence(timeout: 5), "and opens")
        shot("chat-sources-all")
        source("Project Atlas").tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Atlas'")).firstMatch.waitForExistence(timeout: 8), "a tap opens the note")
    }

    /// The notes an answer used are a row of cards under it, all one size: a
    /// swipe brings the rest, one no longer there says so, a tap opens the note.
    func testAnAnswersNotesAreCardsUnderIt() {
        type()
        app.typeText("My day, with the notes used")
        app.buttons["Send"].firstMatch.tap()
        func card(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier == 'chat.note' AND label BEGINSWITH %@", title)).firstMatch
        }
        let atlas = card("Project Atlas")
        XCTAssertTrue(atlas.waitForExistence(timeout: 20), "the cards come as the notes are read")
        XCTAssertTrue(app.buttons["chat-copy-reply"].firstMatch.waitForExistence(timeout: 40), "the answer ends")
        XCTAssertEqual(app.buttons["chat.status"].firstMatch.label, "Read 6 notes")
        if keyboard.exists { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 6, dy: 220)).tap() }
        Thread.sleep(forTimeInterval: 2)
        shot("chat-note-cards")
        XCTAssertEqual(atlas.frame.width, 164, accuracy: 1)
        XCTAssertEqual(atlas.frame.height, 204, accuracy: 1)
        XCTAssertGreaterThan(app.buttons["chat-copy-reply"].firstMatch.frame.midY, atlas.frame.maxY, "the actions are under the cards")
        let latest = app.buttons["chat-scroll-to-end"].firstMatch
        XCTAssertTrue(latest.exists, "the cards go on under the composer")
        latest.tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertLessThan(atlas.frame.maxY, app.buttons["Add"].firstMatch.frame.minY, "↓ brings the cards in sight")
        let quiet = app.descendants(matching: .any).matching(identifier: "chat.note-quiet").firstMatch
        // Off to the side it has no point to press, and asking for one fails.
        func quietInSight() -> Bool { quiet.exists && !quiet.frame.isEmpty && app.frame.contains(quiet.frame) }
        let y = atlas.frame.midY
        for _ in 0..<4 where !quietInSight() { drag(from: CGVector(dx: app.frame.maxX - 40, dy: y), sideways: -280) }
        Thread.sleep(forTimeInterval: 1)
        shot("chat-note-cards-end")
        XCTAssertTrue(quietInSight() && quiet.isHittable, "a note no longer there says so")
        card("Writing well").tap()
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Short sentences'")).firstMatch.waitForExistence(timeout: 8), "a tap opens the note")
    }

    private func drag(from start: CGVector, sideways distance: CGFloat) {
        let origin = app.coordinate(withNormalizedOffset: .zero).withOffset(start)
        origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: distance, dy: 0)))
    }
}
