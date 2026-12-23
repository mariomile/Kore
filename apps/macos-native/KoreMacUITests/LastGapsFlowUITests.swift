import XCTest

/// The last things Tauri did in a note and around it that the Mac did not:
/// a click on a tag, a link's look, a block dropped on a day, the pages
/// behind the back arrow, and a type folder's files.
final class LastGapsFlowUITests: KoreBlockFlowTestCase {
    /// A click on a tag opens it; on a day it first asks, and the line can
    /// become a note of its own that keeps the tag.
    func testAClickOnATagOpensItOrTurnsTheLineIntoANote() {
        let app = launch()
        let daily = app.textViews.firstMatch
        XCTAssertTrue(daily.waitForExistence(timeout: 30), "today's daily has its editor")
        daily.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r\r\r#tagturn Lunch with Sam\r\rAfter lunch.")
        _ = waitForFile("#tagturn") { $0.contains("After lunch.") }
        start(of: "Lunch with Sam", app, in: daily).click()
        choose(app, "Turn this line into a #tagturn note", typed: "turn", shot: "tag-menu")
        let day = waitForFile("[[Lunch with Sam]] #tagturn") { !$0.isEmpty }
        XCTAssertTrue(day.contains("After lunch."), "the line became a link that keeps its tag, the rest of the day stays: \(day.suffix(200))")
        let made = app.textViews.matching(NSPredicate(format: "NOT (value CONTAINS 'After lunch.')")).firstMatch
        XCTAssertTrue(made.waitForExistence(timeout: 10), "the new note opens")
        shot(app, "tag-note-made")

        quickOpen(app, "Tag click flow")
        let note = editor(app, holding: "Before the tag")
        start(of: "#tagclick", app, in: note).click()
        XCTAssertTrue(note.waitForNonExistence(timeout: 10), "off a day the click leaves the note at once")
        XCTAssertTrue(named(app, "Tag click flow").waitForExistence(timeout: 10), "for the tag's page, which lists it")
        shot(app, "tag-page")
    }

    /// Right-click a link: Show link as rewrites it, light and dark.
    func testShowLinkAsRewritesTheLink() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
            quickOpen(app, "Link look \(theme)")
            let note = editor(app, holding: "Before the link")
            let link = start(of: "Example", app, in: note)
            link.rightClick()
            choose(app, "Card", typed: "card", shot: "link-look-menu-\(theme)")
            let text = waitForFile("Before the \(theme) link") { $0.contains("\n\nhttps://example.com/look\n\n") }
            XCTAssertTrue(text.contains("\n\nhttps://example.com/look\n\n"), "the link is an address on its own line: \(text)")
            sleep(2)
            shot(app, "link-look-card-\(theme)")
            start(of: "example.com/look", app, in: note).rightClick()
            choose(app, "Plain link", typed: "plain", shot: "link-look-menu-card-\(theme)")
            XCTAssertTrue(waitForFile("Before the \(theme) link") { $0.contains("<https://example.com/look>") }.contains("<https://example.com/look>"), "from the card back to a plain link")
            app.terminate()
        }
    }

    /// A block carried by its handle to a day in the sidebar moves to that
    /// day's note, its due date with it, and the notice takes it back.
    func testABlockDroppedOnADayMovesThere() {
        let app = launch(["-KoreDayDrop"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Day drop flow")
        let note = editor(app, holding: "Daydrop stays")
        // The coming weeks: 35 days, one of which is ten days from now.
        let days = app.descendants(matching: .any).matching(identifier: "daydrop.day")
        XCTAssertEqual(days.count, 35, "five weeks show")
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        let target = Calendar.current.date(byAdding: .day, value: 10, to: .now) ?? .now
        format.dateFormat = "yyyy-MM-dd"
        let name = format.string(from: target)
        let first = DateInterval(start: Calendar.current.startOfDay(for: .now), end: target).duration
        print("[e2e] day drop: \(name), \(first) s ahead, labels \(days.allElementsBoundByIndex.map(\.label))")
        format.dateFormat = "MMM d"
        let cell = days.matching(NSPredicate(format: "label ENDSWITH %@", " " + format.string(from: target))).firstMatch
        XCTAssertTrue(cell.exists, "\(name) is among them")
        shot(app, "day-drop-card")
        let spot = cell.frame, window = app.windows.firstMatch
        let grip = grip(app, on: "Daydrop task", in: note)
        let end = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.midX - window.frame.minX, dy: spot.midY - window.frame.minY))
        drag(from: grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), to: end)
        XCTAssertTrue(element(app, "notice.undo").waitForExistence(timeout: 5), "a notice offers Undo")
        shot(app, "day-drop-moved")
        let landed = self.note(holding: "Daydrop task")
        XCTAssertEqual(landed?.path, "daily/\(name).md", "the block is in that day's note: \(landed?.text ?? "nowhere")")
        XCTAssertTrue(landed?.text.contains("Daydrop child") == true, "with what is nested under it")
        XCTAssertFalse(file(holding: "Daydrop stays")?.contains("Daydrop task") ?? true, "and gone from here")
        XCTAssertFalse(days.firstMatch.exists, "the calendar left with the drag")
        element(app, "notice.undo").click()
        let back = waitForFile("Daydrop stays") { $0.contains("Daydrop task") }
        XCTAssertTrue(back.contains("- [ ] Daydrop task\n\t- Daydrop child"), "Undo brings it back: \(back)")
        XCTAssertFalse(((try? String(contentsOfFile: vault + "/daily/\(name).md", encoding: .utf8)) ?? "").contains("Daydrop task"), "and takes it out of the day")
    }

    /// Right-click on Back lists the pages behind, nearest first, and one
    /// click goes straight to it; Forward then lists the ones ahead.
    func testTheArrowsListTheirPages() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        for title in ["Swipe flow alpha", "Swipe flow beta", "Peek target"] {
            quickOpen(app, title)
            sleep(1)
        }
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back'")).firstMatch.rightClick()
        choose(app, "Swipe flow alpha", typed: "swipe flow a", shot: "history-back")
        XCTAssertTrue(editor(app, holding: "Swipeflow alpha body").exists, "two pages back at once")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Forward'")).firstMatch.rightClick()
        choose(app, "Peek target", typed: "peek", shot: "history-forward")
        XCTAssertTrue(editor(app, holding: "The peeked note").exists, "and two ahead")
    }

    /// The folder a type keeps its notes in shows its loose files under the
    /// type's notes; a plain folder lists them among its notes.
    func testFoldersListTheirFiles() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme, "-kore.mac.notesLayout", "list"])
            let home = element(app, "sidebar.folder.Projects")
            XCTAssertTrue(home.waitForExistence(timeout: 30), "the sidebar lists the type's folder")
            home.click()
            let file = app.descendants(matching: .any).matching(identifier: "folder.file").matching(NSPredicate(format: "label CONTAINS 'Files flow brief'")).firstMatch
            XCTAssertTrue(file.waitForExistence(timeout: 15), "the type's page lists the folder's PDF")
            sleep(1)
            shot(app, "type-folder-files-\(theme)")
            if theme == "dark" {
                file.click()
                XCTAssertTrue(file.waitForNonExistence(timeout: 10), "a click opens it")
            } else {
                element(app, "sidebar.folder.Card flow").click()
                XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Harbor report'")).firstMatch.waitForExistence(timeout: 15), "a plain folder's list has its files")
                shot(app, "folder-list-files")
            }
            app.terminate()
        }
    }

    // MARK: Helpers

    private var vault: String { ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? "" }

    private func editor(_ app: XCUIApplication, holding words: String) -> XCUIElement {
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 20), "the note with \(words) opens")
        return editor
    }

    /// Inside the first word of the line holding `words`: just right of its handle.
    private func start(of words: String, _ app: XCUIApplication, in editor: XCUIElement) -> XCUICoordinate {
        grip(app, on: words, in: editor).coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 24, dy: 0))
    }

    /// Picks `title` in the menu open now, pictured first. Where macOS 27
    /// keeps the menu out of the app's elements, `typed` selects it.
    private func choose(_ app: XCUIApplication, _ title: String, typed: String, shot name: String) {
        let item = app.menuItems[title].firstMatch
        let listed = item.waitForExistence(timeout: 4)
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = name
        screen.lifetime = .keepAlways
        add(screen)
        if listed { return item.click() }
        app.typeText(typed)
        app.typeKey(.return, modifierFlags: [])
        // The menu fades out, and takes a click that comes before it is gone.
        sleep(1)
    }
}
