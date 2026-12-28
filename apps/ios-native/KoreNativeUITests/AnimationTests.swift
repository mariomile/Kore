import XCTest

/// Kore's animations on the real app, each held to 120 Hz (MotionCheck). One
/// that is over a frame today carries its own `limit`, which only goes down.
/// Run on ci/make-vault.py's vault, on a Release build: a Debug one is too slow
/// to say anything about a frame.
final class AnimationTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        _ = MotionCheck.launch(app)
    }

    private func tab(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func rest(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func button(_ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    /// A failed animation leaves its screen: what was over the page, or where it was.
    override func record(_ issue: XCTIssue) {
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "failed-" + name.filter { $0.isLetter || $0.isNumber }
        screen.lifetime = .keepAlways
        add(screen)
        super.record(issue)
    }

    /// The daily notes as they were, once the test is over: the next one
    /// counts on the task ticked here.
    private func putBackDays() throws {
        let days = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["KORE_VAULT"])).appendingPathComponent("daily")
        let kept = try FileManager.default.contentsOfDirectory(at: days, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }.map { ($0, try Data(contentsOf: $0)) }
        addTeardownBlock { for (file, text) in kept { try text.write(to: file) } }
    }

    /// Opens a note written for this test, gone after it.
    private func open(note title: String, _ text: String) throws {
        let vault = try XCTUnwrap(ProcessInfo.processInfo.environment["KORE_VAULT"])
        let path = "Projects/\(title).md"
        try "# \(title)\n\n\(text)".write(toFile: vault + "/" + path, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: vault + "/" + path) }
        var link = URLComponents(string: "korenative://open")!
        link.queryItems = [URLQueryItem(name: "path", value: path)]
        app.open(try XCTUnwrap(link.url))
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 8), "the note opens")
        rest(2)
    }

    func testTabs() {
        // Each page once first: the check is the motion, not the first build.
        for name in ["Notes", "Tasks", "Daily"] { tab(name).tap(); rest(1) }
        let notes = tab("Notes"), daily = tab("Daily"), tasks = tab("Tasks")
        assertSmooth("Tab press", back: { daily.tap() }) { notes.tap() }
        XCTAssertTrue(notes.isSelected)
        assertSmooth("Slide along the tab bar", back: { notes.tap() }) {
            notes.press(forDuration: 0.6, thenDragTo: tasks, withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTAssertTrue(tasks.isSelected)
    }

    func testDaily() {
        let window = app.windows.firstMatch
        // Across the day's title: on a block, a swipe left selects the block.
        let left = window.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.23))
        let right = window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.23))
        assertSmooth("Swipe to another day", back: { right.press(forDuration: 0.02, thenDragTo: left) }) {
            left.press(forDuration: 0.02, thenDragTo: right)
        }
        let close = app.buttons["month-zoom-close"].firstMatch
        let pinch = { window.pinch(withScale: 0.4, velocity: -1.5) }
        assertSmooth("Pinch out to the month", back: { close.tap() }, pinch)
        XCTAssertTrue(close.waitForExistence(timeout: 3), "the month shows")
        assertSmooth("Month closes", back: pinch) { close.tap() }
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        pinch()
        rest(1)
        assertSwitches("Another month", any("Next month"), any("Previous month"))
    }

    func testWeekStrip() {
        // Two days of this week, whichever day it runs.
        let calendar = Calendar.current
        let near = calendar.component(.weekday, from: .now) == 2 ? 1 : -1
        let label = { (day: Int) in calendar.date(byAdding: .day, value: day, to: .now)!.formatted(date: .complete, time: .omitted) }
        assertSwitches("Day picked in the week strip", app.buttons[label(0)].firstMatch, app.buttons[label(near)].firstMatch)
        guard let strip = spot(app.buttons[label(0)].firstMatch, "Strip turns to another week") else { return }
        let edge = app.windows.firstMatch.frame, height = strip.screenPoint.y
        let at = { (x: Double) in
            self.app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: edge.width * x, dy: height))
        }
        assertSmooth("Strip turns to another week", back: { at(0.8).press(forDuration: 0.02, thenDragTo: at(0.2)) }) {
            at(0.2).press(forDuration: 0.02, thenDragTo: at(0.8))
        }
    }

    // MARK: Notes and tasks

    func testPins() {
        tab("Notes").tap()
        rest(1.5)
        if !app.buttons["Edit"].firstMatch.exists {
            button("Add folder or type").tap()
            rest(1)
            button("Person").tap()
            app.buttons["Done"].firstMatch.tap()
            rest(1)
        }
        // Edit and Done share a place.
        assertToggles("Pins' handles", app.buttons["Edit"].firstMatch)
    }

    func testTasks() throws {
        try putBackDays()
        tab("Tasks").tap()
        rest(1.5)
        assertSwitches("Tasks view changes", button("Today, "), button("Inbox, "))
        guard let tick = spot(app.buttons["Mark as done"].firstMatch, "Task ticked") else { return }
        let undo = app.buttons["Undo"].firstMatch
        // A second press opens the task again, in the same place.
        assertSmooth("Task ticked", back: tick.press, tick.press)
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "the tick can be undone")
        rest(1)
        let ticked = button("Archive 1 completed")
        guard let archive = spot(ticked, "Ticked task leaves the list") else { return }
        assertSmooth("Ticked task leaves the list", archive.press)
        XCTAssertTrue(ticked.waitForNonExistence(timeout: 2), "the ticked task is archived")
    }

    // MARK: A note

    func testBlocks() throws {
        try open(note: "Motion blocks", "- First idea\n- Second idea\n- Third idea\n- Fourth idea\n\nThe last words.\n")
        let page = app.coordinate(withNormalizedOffset: .zero)
        // The first line under a note's title, and rows of a list below it.
        let at = { (x: Double, y: Double) in page.withOffset(CGVector(dx: x, dy: y)) }
        let first = 205.0
        assertSmooth("Block lifts, rows make room, block lands", back: {
            at(200, first + 68).press(forDuration: 0.7, thenDragTo: at(200, first - 8), withVelocity: .slow, thenHoldForDuration: 0.4)
        }) {
            at(200, first).press(forDuration: 0.7, thenDragTo: at(200, first + 80), withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        let menu = any("block-hold-menu")
        assertSmooth("Block menu opens under a hold", back: { at(200, 760).tap() }) { at(300, first).press(forDuration: 1) }
        XCTAssertTrue(menu.waitForExistence(timeout: 2), "the block's menu")
        assertSmooth("Block menu closes") { at(200, 760).tap() }
        XCTAssertTrue(menu.waitForNonExistence(timeout: 2))
        assertSmooth("Block slides to be selected") {
            at(300, first).press(forDuration: 0.02, thenDragTo: at(150, first), withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        let done = app.buttons["Done, 1 block selected"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 3), "the slide selects the block")
        guard let end = spot(done, "Selection ends") else { return }
        assertSmooth("Selection ends", end.press)
    }

    func testOutline() throws {
        let chapters = (1...12).map { "## Chapter \($0)\n\n" + String(repeating: "Words of the chapter. ", count: 20) }
        try open(note: "Motion outline", chapters.joined(separator: "\n\n") + "\n")
        for _ in 0..<2 { app.swipeUp(velocity: .fast) }
        rest(1.5)
        guard let title = spot(app.buttons["note-bar-title"].firstMatch, "Outline opens") else { return }
        let away = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93))
        // Under the card, which is most of the screen: on it a tap is a pick.
        assertSmooth("Outline opens", back: away.press, title.press)
        XCTAssertTrue(app.otherElements["outline-panel"].firstMatch.waitForExistence(timeout: 2), "the outline")
        assertSmooth("Outline closes", away.press)
    }

    func testSlashMenu() throws {
        try open(note: "Motion slash", "\n")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard")
        rest(1)
        guard let slash = spot(app.descendants(matching: .any)["format-slash"].firstMatch, "Slash menu opens") else { return }
        let delete = app.keys["delete"].firstMatch
        guard let erase = spot(delete, "Slash menu closes") else { return }
        assertSmooth("Slash menu opens", back: erase.press, slash.press)
        XCTAssertTrue(any("slash.heading2").exists, "the slash menu")
        assertSmooth("Slash menu closes", erase.press)
    }

    // MARK: Chat

    func testNoteRowSlidesOpen() throws {
        // A note written now sits first in the newest-first list. The app
        // opens again to find it there.
        let vault = try XCTUnwrap(ProcessInfo.processInfo.environment["KORE_VAULT"])
        let note = vault + "/Projects/Slide me.md"
        try "# Slide me\n\nA row to slide open.\n".write(toFile: note, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: note) }
        _ = MotionCheck.launch(app)
        tab("Notes").tap()
        rest(1)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        if all.waitForExistence(timeout: 3) { all.tap() }
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Slide me'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 8), "the new note's row")
        rest(1.5) // the list's scroll settles, or it takes the swipe
        let row = try XCTUnwrap(rows.allElementsBoundByIndex.first { $0.isHittable }, "the new note's row is on screen")
        // Points of the window: the open row hides its label, and what is
        // found by it may be the title alone, too short to slide along.
        let window = app.windows.firstMatch, y = row.frame.midY, corner = window.coordinate(withNormalizedOffset: .zero)
        let right = corner.withOffset(CGVector(dx: window.frame.width * 0.85, dy: y))
        let left = corner.withOffset(CGVector(dx: window.frame.width * 0.15, dy: y))
        // A tap closes the row: sliding it back is the page's own way back.
        assertSmooth("Note row slides open", back: { left.tap() }) {
            right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(app.buttons["Move to Trash"].firstMatch.exists)
    }

    func testChatDrawer() {
        tab("Chat").tap()
        rest(1.5)
        let chats = app.buttons["Chats"].firstMatch
        XCTAssertTrue(chats.waitForExistence(timeout: 4), "the chat's header")
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5))
        assertSmooth("Chat drawer opens", back: { edge.tap() }) { chats.tap() }
        assertSmooth("Chat drawer closes", back: { chats.tap() }) { edge.tap() }
        assertToggles("Add menu", app.buttons["Add"].firstMatch)
    }
}
