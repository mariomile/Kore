import XCTest

/// Tasks that hold a post, a video or a picture (ci/seed-flows.py, "Embedflow
/// tasks"): each row reads as words and a line per embed, and an edit keeps
/// what the note stores beside the post.
final class TaskEmbedFlowUITests: KoreFlowTestCase {
    private var note: String {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        return (try? String(contentsOf: URL(fileURLWithPath: vault).appendingPathComponent("Embedflow tasks.md"), encoding: .utf8)) ?? ""
    }

    private func text(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", words, words)).firstMatch
    }

    private func openTasks(_ extra: [String] = []) -> XCUIApplication {
        let app = launch(["-kore.mac.tasksView", "all"] + extra)
        menu(app, "Tasks")
        app.buttons["Search tasks"].firstMatch.click()
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Search or #tag…'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the search field opens")
        search.click()
        // The post's own words: they find the task that is only the post too.
        search.typeText("embedflow")
        XCTAssertTrue(text(app, "Build an embedflow bar for Embedflow home like").waitForExistence(timeout: 30), "the Tasks page lists the seeded tasks")
        return app
    }

    func testRowsReadAsWordsAndEditingKeepsTheSnapshot() {
        let app = openTasks()
        XCTAssertTrue(text(app, "Ada Lovelace · An embedflow bar").exists, "the post on one line")
        XCTAssertTrue(text(app, "Flow video").exists, "the video by its title")
        XCTAssertTrue(text(app, "Drop the embedflow column, then give the buttons room.").exists, "the picture is out of the words")
        for raw in ["snapshot", "Pasted image", "!["] { XCTAssertFalse(text(app, raw).exists, "no row shows \(raw)") }
        shot(app, "task-embeds")

        text(app, "Build an embedflow bar for Embedflow home like").click()
        let field = app.textFields["tasks.words"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "a click opens the row's words")
        XCTAssertFalse((field.value as? String ?? "").contains("snapshot"), "the field hides the stored data: \(field.value ?? "")")
        shot(app, "task-embeds-editing")
        app.typeText(" soon")
        app.typeKey(.return, modifierFlags: [])
        let deadline = Date().addingTimeInterval(15)
        while !note.contains(" soon"), Date() < deadline { Thread.sleep(forTimeInterval: 0.3) }
        let line = note.components(separatedBy: "\n").first { $0.contains("embedflow bar") } ?? ""
        XCTAssertTrue(line.contains("status/1868000000000000001)<!-- {\"snapshot\"") && line.hasSuffix("--> soon ^em0001"), "the edit kept the snapshot: \(line)")
    }

    func testABacklinkQuotesTheTaskAsWords() {
        let app = launch()
        quickOpen(app, "Embedflow home")
        // The list opens folded, its header line alone.
        let header = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Incoming backlink' OR title BEGINSWITH 'Incoming backlink'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 30), "the note lists its backlink")
        header.click()
        let quote = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ada Lovelace · An embedflow bar'")).firstMatch
        XCTAssertTrue(quote.waitForExistence(timeout: 10), "the backlink quotes the post on one line")
        for raw in ["snapshot", "- [ ]"] { XCTAssertFalse(quote.label.contains(raw), "no \(raw) in the quote") }
        shot(app, "task-embeds-backlink")
    }

    func testRowsInTheDarkTheme() {
        shot(openTasks(["-kore.mac.theme", "dark"]), "task-embeds-dark")
    }
}
