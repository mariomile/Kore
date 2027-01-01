import XCTest

/// The UX pass's gestures on the real app (Mario 2026-12-20): hold a block
/// still for its menu or move it, swipe a note row left for Pin, Move and
/// Delete, hold a tab and slide along the bar, the title rising into the
/// bar, and the chat's "Previous message" pill and ↓.
final class GesturesTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "" }

    override func setUp() {
        continueAfterFailure = true
        try? "# Blocks\n\n- First idea\n- Second idea\n  - child of second\n- [ ] Call Anna\nPlain paragraph here\n"
            .write(toFile: vault + "/Blocks.md", atomically: true, encoding: .utf8)
        let long = (1...40).map { "Line \($0) of a long note, long enough to scroll the title away." }.joined(separator: "\n\n")
        try? FileManager.default.createDirectory(atPath: vault + "/Projects", withIntermediateDirectories: true)
        try? "# Long read\n\n\(long)\n".write(toFile: vault + "/Projects/Long read.md", atomically: true, encoding: .utf8)
    }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-KoreVaultPath", vault.isEmpty ? "/nonexistent" : vault, "-list.openOnFolders", "NO", "-editor.textSize", "17"] + extra
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func open(_ path: String) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        app.open(URL(string: "korenative://open?path=\(encoded)")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(1.8)
    }

    private func read(_ path: String) -> String {
        (try? String(contentsOfFile: vault + "/" + path, encoding: .utf8)) ?? ""
    }

    private func waitFor(_ path: String, _ predicate: (String) -> Bool) -> Bool {
        for _ in 0..<20 where !predicate(read(path)) { p(0.3) }
        return predicate(read(path))
    }

    /// A finger sliding a row left, as a person does: down, then sideways.
    private func slideLeft(_ row: XCUIElement) {
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let to = row.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.1)
        p(0.6)
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The rows of Blocks.md on an iPhone 17 Pro (BlockTests' defaults).
    private func row(_ n: Int) -> CGFloat {
        CGFloat(Double(env["KORE_ROW_\(n)"] ?? "") ?? [0, 197, 231, 263, 297, 322][n])
    }

    // MARK: Blocks

    func testHoldStillOpensTheBlockMenu() {
        launch()
        open("Blocks.md")
        pt(200, row(1)).press(forDuration: 1.0)
        let menu = any("block-hold-menu")
        XCTAssertTrue(menu.waitForExistence(timeout: 3), "a hold that rests brings the block's menu")
        p(0.5)
        shot("g-block-menu")
        XCTAssertTrue(app.buttons["block-menu-Turn into"].exists, "the menu has the bar's verbs")
        // The bar's order, then More's, and Delete apart below (Mario 2026-12-21).
        let order = ["Turn into", "Move", "Date", "Ask AI", "Zoom", "Duplicate", "Copy", "Copy link", "Delete"]
            .map { app.buttons["block-menu-\($0)"].firstMatch.frame.minY }
        XCTAssertEqual(order, order.sorted(), "the verbs run in the bar's order: \(order)")
        XCTAssertGreaterThan(order[8] - order[7], order[7] - order[6] + 8, "Delete sits in a card of its own, apart from Copy link")
        app.buttons["block-menu-Duplicate"].firstMatch.tap()
        XCTAssertTrue(waitFor("Blocks.md") { $0.components(separatedBy: "- First idea").count == 3 }, "Duplicate copied the block:\n\(read("Blocks.md"))")
        p(0.8)
        XCTAssertFalse(menu.exists, "the menu closed after Duplicate")
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "and the selection ended, the tab bar is back")

        // A tap off the menu closes it and the selection.
        pt(200, row(4)).press(forDuration: 1.0)
        XCTAssertTrue(menu.waitForExistence(timeout: 3), "the menu again")
        pt(200, 80).tap()
        p(0.8)
        XCTAssertFalse(menu.exists, "a tap on the blurred page closes the menu")
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "nothing stays selected")
    }

    func testHoldAndMoveDragsWithoutTheMenu() {
        launch()
        open("Blocks.md")
        // Long enough for the menu to come up first (0.35 s + 0.22 s).
        pt(200, row(5)).press(forDuration: 0.9, thenDragTo: pt(200, row(1) - 6), withVelocity: .slow, thenHoldForDuration: 0.4)
        p(1)
        XCTAssertFalse(any("block-hold-menu").exists, "moving the finger sends the menu away")
        let moved = waitFor("Blocks.md") { text in
            guard let plain = text.range(of: "Plain paragraph here"), let second = text.range(of: "- Second idea") else { return false }
            return plain.lowerBound < second.lowerBound
        }
        XCTAssertTrue(moved, "the block moved up:\n\(read("Blocks.md"))")
        shot("g-block-dragged")
    }

    func testBlockMenuTurnIntoOpensTheSheet() {
        launch()
        open("Blocks.md")
        // On a word: its link is the menu's first row, the block's verbs follow.
        pt(120, row(5)).press(forDuration: 1.0)
        XCTAssertTrue(any("block-hold-menu").waitForExistence(timeout: 3), "a hold on a word brings the block's menu")
        app.buttons["block-menu-Turn into"].firstMatch.tap()
        let todo = app.buttons["To-do"].firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 4), "Turn into opens the bar's sheet")
        shot("g-block-turn-into")
        todo.tap()
        XCTAssertTrue(waitFor("Blocks.md") { $0.contains("- [ ] Plain paragraph here") }, "the sheet acted on the held block:\n\(read("Blocks.md"))")
    }

    // MARK: Note rows

    func testNoteRowSwipesLeftToRoundButtons() {
        try? "# Swipe me\n\nA row to slide open.\n".write(toFile: vault + "/Projects/Swipe me.md", atomically: true, encoding: .utf8)
        launch()
        app.buttons["Notes"].firstMatch.tap()
        p(1)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        if all.waitForExistence(timeout: 3) { all.tap() }
        p(1.5)
        // A note written now sits first in the newest-first list.
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Swipe me'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "the new note's row")
        guard let swiped = rows.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            shot("g-row-list")
            return XCTFail("no Swipe me row on screen: \(rows.debugDescription)")
        }
        p(1.5) // the list's scroll settles, or it takes the swipe
        slideLeft(swiped)
        XCTAssertTrue(app.buttons["Pin"].firstMatch.waitForExistence(timeout: 5), "Pin")
        XCTAssertTrue(app.buttons["Move to…"].firstMatch.exists, "Move to")
        XCTAssertTrue(app.buttons["Move to Trash"].firstMatch.exists, "Move to Trash")
        shot("g-row-swipe")
        app.buttons["Pin"].firstMatch.tap()
        XCTAssertTrue(waitFor("Projects/Swipe me.md") { $0.contains("pinned: true") }, "Pin pinned the note:\n\(read("Projects/Swipe me.md"))")
        p(1)
        // Put it back for the next run on this vault (pinned, the row moved).
        if let again = rows.allElementsBoundByIndex.first(where: { $0.isHittable }) { slideLeft(again) }
        p(0.8)
        if app.buttons["Unpin"].firstMatch.exists { app.buttons["Unpin"].firstMatch.tap() }
        XCTAssertTrue(waitFor("Projects/Swipe me.md") { !$0.contains("pinned: true") }, "Unpin")
    }

    /// A row far down the list slides open as the first ones do.
    func testNoteRowSwipesAfterScrollingToTheEnd() {
        let folder = vault + "/Swipe rows"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: folder) }
        for n in 10...40 { try? "# Row \(n)\n\nOne of many.\n".write(toFile: "\(folder)/Row \(n).md", atomically: true, encoding: .utf8) }
        launch()
        app.buttons["Notes"].firstMatch.tap()
        p(1)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        if all.waitForExistence(timeout: 3) { all.tap() }
        p(1.5)
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        p(2)
        shot("g-row-list-end")
        // A row's title: each text of a note row is a button of its own, and
        // the other tabs' rows, still built behind, start further right.
        let title = app.buttons.allElementsBoundByIndex.first {
            let frame = $0.frame
            return frame.midY > 300 && frame.midY < 600 && frame.minX > 28 && frame.minX < 44 && frame.height > 17 && frame.height < 24
        }
        guard let title else {
            return XCTFail("no note row on screen: \(app.buttons.debugDescription)")
        }
        let origin = app.coordinate(withNormalizedOffset: .zero), y = title.frame.midY, width = app.frame.width
        origin.withOffset(CGVector(dx: width * 0.85, dy: y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: width * 0.15, dy: y)), withVelocity: .default, thenHoldForDuration: 0.1)
        p(0.6)
        XCTAssertTrue(app.buttons["Move to Trash"].firstMatch.waitForExistence(timeout: 5), "the row slid open")
        shot("g-row-swipe-end")
    }

    // MARK: Tab bar

    func testHoldATabAndSlideAlongTheBar() {
        launch()
        let notes = app.buttons["Notes"].firstMatch
        let daily = app.buttons["Daily"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 5), "the bar")
        // Hold Notes, slide to Daily, let go: Daily is open, no menu left over it.
        notes.press(forDuration: 0.6, thenDragTo: daily, withVelocity: .slow, thenHoldForDuration: 0.5)
        p(0.6)
        let menu = any("tab-hold-menu")
        XCTAssertFalse(menu.exists, "letting go after a slide closes the menu")
        XCTAssertTrue(daily.isSelected, "on the tab under the finger")
        shot("g-tab-slide")
        // Held still and let go: no menu left either.
        daily.press(forDuration: 0.8)
        p(0.6)
        XCTAssertFalse(menu.exists, "letting go of a hold kept still closes the menu")
        XCTAssertTrue(daily.isSelected, "on the tab it held")
        shot("g-tab-held")

        // From another tab, hold Daily and slide up onto Yesterday (the seventh
        // row up from the bar: the +, Record, then the days), let go: that day opens.
        app.buttons["Tasks"].firstMatch.tap()
        p(0.8)
        let start = daily.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let over = start.withOffset(CGVector(dx: 0, dy: -326))
        start.press(forDuration: 0.6, thenDragTo: over, withVelocity: .slow, thenHoldForDuration: 0.4)
        p(1.2)
        XCTAssertFalse(menu.exists, "letting go on a row closes the menu")
        XCTAssertTrue(daily.isSelected, "and opens it: Daily is the tab now")
        let yesterday = (Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now).formatted(date: .complete, time: .omitted)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", yesterday)).firstMatch.isSelected, "on yesterday")
        shot("g-tab-slide-opened")

        // Slide onto Tasks: the page switches as the finger goes (Mario
        // 2026-12-21), and letting go on it leaves no menu.
        let tasks = app.buttons["Tasks"].firstMatch
        notes.press(forDuration: 0.6, thenDragTo: tasks, withVelocity: .slow, thenHoldForDuration: 0.4)
        p(0.8)
        XCTAssertTrue(tasks.isSelected, "sliding onto Tasks opens Tasks")
        XCTAssertFalse(menu.exists, "no menu left on Tasks")
        shot("g-tab-slide-tasks")

        // Held still on Chat and let go: Chat opens, as a held tab's page does.
        app.buttons["Chat"].firstMatch.press(forDuration: 0.8)
        p(1)
        XCTAssertFalse(menu.exists, "no menu left on Chat")
        XCTAssertFalse(tasks.isHittable, "Chat is open")
        shot("g-tab-chat")
    }

    // MARK: Title

    func testTitleRisesIntoTheBar() {
        launch()
        open("Projects/Long read.md")
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(bar.buttons["Open folder Projects"].waitForExistence(timeout: 4), "the folder in the bar at first")
        shot("g-title-top")
        let editor = app.textViews.firstMatch
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(forDuration: 0.05, thenDragTo: editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        p(1)
        XCTAssertTrue(bar.staticTexts["Long read"].exists, "scrolled, the title is in the bar")
        shot("g-title-in-bar")
    }

    // MARK: Chat

    func testChatPreviousMessageAndLatest() {
        launch(["-KoreDemoChat", "YES", "-chat.previousLinger", "8"])
        app.buttons["Chat"].firstMatch.tap()
        p(1.5)
        let first = app.buttons["Summarize my week"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 4), "the suggestions")
        first.tap()
        p(4)
        for n in 1...3 {
            pt(150, 759).tap()
            p(0.6)
            app.typeText("And then \(n)?")
            app.buttons["Send"].firstMatch.tap()
            p(4)
        }
        if app.keyboards.firstMatch.exists { pt(200, 300).press(forDuration: 0.05, thenDragTo: pt(200, 500)) }
        p(0.6)
        // Back up through the replies. Each drag rests before it lets go: how
        // far a flick runs on changes with the Mac, from 20 to 140 pt.
        pt(200, 300).press(forDuration: 0.05, thenDragTo: pt(200, 600), withVelocity: .slow, thenHoldForDuration: 0.3)
        p(0.4)
        let previous = app.buttons["chat-previous-message"].firstMatch
        let latest = app.buttons["chat-scroll-to-end"].firstMatch
        // The pill fades once the scroll stops (8 s here, 2.5 s in the app).
        XCTAssertTrue(previous.waitForExistence(timeout: 2), "going up, the Previous message pill shows")
        XCTAssertTrue(latest.exists, "away from the end, ↓ shows")
        shot("g-chat-jumps")
        // The pill fades a moment after the scroll stops: a short drag brings
        // it back and leaves the start of that reply above the page.
        pt(200, 300).press(forDuration: 0.05, thenDragTo: pt(200, 330), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(previous.waitForExistence(timeout: 2), "the pill again")
        // The reply on screen began above it: the page comes down to its start.
        let question = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'And then 2?'")).firstMatch
        XCTAssertTrue(question.exists, "the question under that reply")
        let before = question.frame.minY
        previous.tap()
        p(0.8)
        shot("g-chat-previous")
        XCTAssertGreaterThan(question.frame.minY, before + 24, "Previous message brings the reply's start on screen")
        XCTAssertTrue(latest.exists, "still away from the end")
        // To the start of the last answer, then to the end if it goes on below.
        latest.tap()
        p(1.2)
        if latest.exists { latest.tap(); p(1.2) }
        XCTAssertFalse(latest.exists, "at the end, ↓ goes away")
    }
}
