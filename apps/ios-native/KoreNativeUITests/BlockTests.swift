import XCTest

/// Block selection on the note page (bench/screenshots/v20-blocks-*): swipe a
/// block left to select it and get the action bar, swipe right to complete a
/// task. The vault needs `Blocks.md` as bench/blocks.sh writes it; the rows sit
/// at `KORE_ROW_<n>` points from the top (defaults fit an iPhone 17 Pro).
final class BlockTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        // Each test starts from the same note (no tags: no type row above the text).
        try? "# Blocks\n\n- First idea\n- Second idea\n  - child of second\n- [ ] Call Anna\nPlain paragraph here\n"
            .write(toFile: (env["KORE_VAULT"] ?? "") + "/Blocks.md", atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
        open("Blocks.md")
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func row(_ n: Int) -> CGFloat {
        CGFloat(Double(env["KORE_ROW_\(n)"] ?? "") ?? [0, 197, 231, 263, 297, 322][n])
    }

    private func swipe(row n: Int, left: Bool) {
        let y = row(n)
        let (from, to): (CGFloat, CGFloat) = left ? (300, 150) : (100, 250)
        pt(from, y).press(forDuration: 0.02, thenDragTo: pt(to, y), withVelocity: .slow, thenHoldForDuration: 0.1)
        p(0.8)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func open(_ path: String) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        app.open(URL(string: "korenative://open?path=\(encoded)")!)
        allowLink()
    }

    /// A link followed from outside, the app still running: `app.open` launches it anew.
    private func followLink(to path: String) {
        XCUIDevice.shared.system.open(URL(string: "korenative://open?path=\(path)")!)
        allowLink()
    }

    private func allowLink() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(1.8)
    }

    private var file: String {
        (try? String(contentsOfFile: (env["KORE_VAULT"] ?? "") + "/Blocks.md", encoding: .utf8)) ?? ""
    }

    private func waitForFile(_ predicate: (String) -> Bool) -> Bool {
        for _ in 0..<20 where !predicate(file) { p(0.3) }
        return predicate(file)
    }

    func testSelectTurnIntoAndDate() {
        shot("v20-blocks-page")
        swipe(row: 2, left: true)
        let turn = app.buttons["Turn into"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 4), "the action bar replaces the tab bar")
        shot("v20-blocks-selected")
        // How many and Done stand in the top bar, the note's way back stays.
        XCTAssertLessThan(app.buttons["Done, 1 block selected"].firstMatch.frame.maxY, row(1), "Done is in the top bar")
        XCTAssertTrue(app.staticTexts["block-selection-count"].firstMatch.exists, "the count is in the top bar")
        XCTAssertTrue(app.buttons["back-history"].firstMatch.exists, "Back stays")
        XCTAssertFalse(app.buttons["Note actions"].firstMatch.exists, "Done takes the place of the note's actions")
        // A tap on another block adds it.
        pt(200, row(5)).tap()
        p(0.6)
        shot("v20-blocks-two")
        XCTAssertTrue(app.buttons["Done, 2 blocks selected"].exists, "the tap added a block")
        pt(200, row(5)).tap()
        p(0.6)
        turn.tap()
        p(1.2)
        shot("v20-blocks-turn-into")
        app.buttons["To-do"].firstMatch.tap()
        XCTAssertTrue(waitForFile { $0.contains("- [ ] Second idea") }, "Turn into To-do rewrote the line: \(file)")
        app.buttons["Date"].firstMatch.tap()
        p(1.2)
        shot("v20-blocks-date")
        app.buttons["Tomorrow"].firstMatch.tap()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now)!.localDay
        XCTAssertTrue(waitForFile { $0.contains("- [ ] Second idea [[\(tomorrow)]]") }, "Date added the day: \(file)")
        shot("v20-blocks-dated")
        app.buttons["Done, 1 block selected"].firstMatch.tap()
        p(0.8)
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "Done brings the tab bar back")
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.exists, "and the note's actions")
    }

    /// Today is the day it is on the phone, at any hour the test runs: the app
    /// starts in a time zone where the day now is not Greenwich's.
    func testTodayIsThePhonesDayNotGreenwichs() throws {
        let zone = try XCTUnwrap(["Pacific/Kiritimati", "Pacific/Pago_Pago"].compactMap(TimeZone.init(identifier:))
            .first { Date.now.day(in: $0) != Date.now.day(in: .gmt) })
        app.launchEnvironment["TZ"] = zone.identifier
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        open("Blocks.md")
        swipe(row: 2, left: true)
        app.buttons["Date"].firstMatch.tap()
        let today = app.buttons["Today"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 4), "the sheet offers Today")
        today.tap()
        let day = Date.now.day(in: zone)
        XCTAssertTrue(waitForFile { $0.contains("- [ ] Second idea [[\(day)]]") }, "Today in \(zone.identifier) is \(day): \(file)")
    }

    /// Turn into: Callout, from the bar's sheet, then back to text (Mario 2026-12-22).
    func testTurnIntoCallout() {
        swipe(row: 2, left: true)
        let turn = app.buttons["Turn into"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 4), "the action bar is there")
        turn.tap()
        let callout = app.buttons["Callout"].firstMatch
        XCTAssertTrue(callout.waitForExistence(timeout: 4), "the sheet offers Callout")
        p(0.8)
        shot("callout-sheet")
        callout.tap()
        XCTAssertTrue(waitForFile { $0.contains("- First idea\n> [!NOTE]\n> Second idea\n> - child of second\n- [ ] Call Anna") }, "the block and its child went in: \(file)")
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.exists, "the callout is one selected block")
        p(0.6)
        shot("callout-selected")
        turn.tap()
        p(1)
        shot("callout-sheet-pressed")
        // The dimmed page closes the sheet.
        pt(200, 480).tap()
        p(0.8)
        app.buttons["Done, 1 block selected"].firstMatch.tap()
        p(1)
        shot("callout-page")
        swipe(row: 2, left: true)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "a swipe takes the whole callout")
        turn.tap()
        p(1)
        app.buttons["Text"].firstMatch.tap()
        XCTAssertTrue(waitForFile { $0.contains("- First idea\nSecond idea\n- child of second\n- [ ] Call Anna") }, "Text opens it back: \(file)")
    }

    /// Turn into: the kinds the Mac has (Mario 2026-12-22): a numbered list
    /// from two blocks, a heading level, and code with its way back.
    func testTurnIntoNumberedHeadingAndCode() {
        swipe(row: 4, left: true)
        let turn = app.buttons["Turn into"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 4), "the action bar is there")
        func pick(_ name: String, shot tag: String? = nil) {
            turn.tap()
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 4), "the sheet offers \(name)")
            p(0.8)
            if let tag { shot(tag) }
            button.tap()
            p(0.8)
        }
        pick("Heading 1")
        XCTAssertTrue(waitForFile { $0.contains("# Call Anna\nPlain paragraph here") }, "a level 1 heading: \(file)")
        pick("Text", shot: "kinds-sheet-heading")
        XCTAssertTrue(waitForFile { $0.contains("\nCall Anna\nPlain paragraph here") }, "text again: \(file)")
        pt(200, row(5)).tap()
        p(0.6)
        XCTAssertTrue(app.buttons["Done, 2 blocks selected"].firstMatch.exists, "two blocks")
        pick("Numbered list")
        XCTAssertTrue(waitForFile { $0.contains("1. Call Anna\n2. Plain paragraph here") }, "they count: \(file)")
        shot("kinds-numbered")
        pick("Code block", shot: "kinds-sheet-numbered")
        XCTAssertTrue(waitForFile { $0.contains("```\nCall Anna\nPlain paragraph here\n```") }, "one code block: \(file)")
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.exists, "the code is one selected block")
        shot("kinds-code")
        turn.tap()
        p(1)
        shot("kinds-sheet-code")
        XCTAssertFalse(app.buttons["Quote"].firstMatch.isEnabled, "code opens back only as text")
        app.buttons["Text"].firstMatch.tap()
        XCTAssertTrue(waitForFile { $0.contains("\nCall Anna\nPlain paragraph here") && !$0.contains("```") }, "Text opens it back: \(file)")
    }

    /// Turn into: Page on several blocks makes one page, named after the
    /// heading among them, and Text on that page leaves no trace of it.
    func testSeveralBlocksBecomeOnePageAndTextAgain() {
        try? "# Blocks\n\n- First idea\n- Second idea\n\n## Trip plan\n\nRome first\n\nAfter the page\n"
            .write(toFile: (env["KORE_VAULT"] ?? "") + "/Blocks.md", atomically: true, encoding: .utf8)
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        open("Blocks.md")
        swipe(row: 2, left: true)
        let turn = app.buttons["Turn into"].firstMatch
        XCTAssertTrue(turn.waitForExistence(timeout: 4), "the action bar is there")
        for words in ["Trip plan", "Rome first"] {
            let mark = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'block-mark' AND label CONTAINS %@", words)).firstMatch
            XCTAssertTrue(mark.waitForExistence(timeout: 4), words)
            pt(200, mark.frame.midY).tap()
            p(0.6)
        }
        XCTAssertTrue(app.buttons["Done, 3 blocks selected"].firstMatch.exists, "three blocks")
        shot("page-many-selected")
        turn.tap()
        let page = app.buttons["Page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 4))
        p(0.8)
        shot("page-many-sheet")
        XCTAssertTrue(page.isEnabled, "several blocks can be a page")
        page.tap()
        XCTAssertTrue(waitForFile { $0.range(of: #"- First idea\n- Trip plan \^page-\w{6}\n  - Second idea\n\n  Rome first\n\nAfter the page"#, options: .regularExpression) != nil }, "one page: \(file)")
        p(1)
        shot("page-many-made")
        swipe(row: 2, left: true)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "a swipe takes the page")
        turn.tap()
        p(1)
        app.buttons["Text"].firstMatch.tap()
        XCTAssertTrue(waitForFile { $0.contains("Trip plan\n") && !$0.contains("^page-") && $0.contains("\n- Second idea\n\nRome first\n") }, "words again, no mark: \(file)")
        p(0.8)
        // The page gave way to the title and the two blocks it held.
        app.buttons["Done, 3 blocks selected"].firstMatch.tap()
        p(1)
        shot("page-many-text-again")
    }

    /// A tap on a selected block deselects it; a second swipe does too.
    func testTapAndSwipeDeselect() {
        swipe(row: 2, left: true)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "the swipe selected the block")
        pt(200, row(5)).tap()
        p(0.6)
        XCTAssertTrue(app.buttons["Done, 2 blocks selected"].exists, "a tap on another block adds it")
        pt(200, row(2)).tap()
        p(0.6)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].exists, "a tap on a selected block deselects it")
        swipe(row: 5, left: true)
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "a swipe on the last selected block deselects it")
    }

    /// Craft's quick select: a finger slides along the rings and takes every
    /// block it passes, whether it moves at once or rests first; the page's
    /// top doesn't pull down to search, and a drag beside the rings scrolls.
    func testSlidingAlongTheRingsSelects() {
        let ring = app.frame.width - 24
        func slide(from: Int, to: Int, resting: Double = 0.02) {
            pt(ring, row(from)).press(forDuration: resting, thenDragTo: pt(ring, row(to)), withVelocity: .slow, thenHoldForDuration: 0.1)
            p(0.8)
        }
        let before = file
        swipe(row: 1, left: true)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "the swipe selected the block")
        slide(from: 1, to: 4)
        shot("ring-slide-down")
        XCTAssertTrue(app.buttons["Done, 3 blocks selected"].exists, "down from the selected block: every one passed, a child with its block")
        slide(from: 5, to: 4)
        XCTAssertTrue(app.buttons["Done, 4 blocks selected"].exists, "up from one that was not")
        slide(from: 4, to: 5)
        shot("ring-slide-unselects")
        XCTAssertTrue(app.buttons["Done, 2 blocks selected"].exists, "over selected ones it unselects")
        slide(from: 2, to: 5, resting: 0.8)
        XCTAssertTrue(app.buttons["Turn into"].firstMatch.exists, "a finger that rests first slides too")
        XCTAssertTrue(app.buttons["Done, 4 blocks selected"].exists, "and selects")
        pt(200, row(5)).press(forDuration: 0.02, thenDragTo: pt(200, row(2)), withVelocity: .slow, thenHoldForDuration: 0.1)
        p(0.8)
        XCTAssertTrue(app.buttons["Done, 4 blocks selected"].exists, "beside the rings a drag selects nothing")
        XCTAssertEqual(file, before, "nothing moved")
    }

    /// A tap off the blocks clears the whole selection.
    func testTapOutsideClears() {
        swipe(row: 1, left: true)
        swipe(row: 4, left: true)
        XCTAssertTrue(app.buttons["Done, 2 blocks selected"].firstMatch.waitForExistence(timeout: 4), "two swipes selected two blocks")
        shot("v32-block-select-two")
        pt(200, 640).tap()
        p(0.6)
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "a tap below the text clears the selection")
        swipe(row: 2, left: true)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "the swipe selected the block")
        pt(6, row(2)).tap()
        p(0.6)
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "a tap in the margin beside a block clears the selection")
    }

    /// Taps the row on screen whose label starts with `title`: the other
    /// tabs' rows stay in the tree.
    private func tapRow(_ title: String) {
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 4), "the \(title) row")
        guard let row = rows.allElementsBoundByIndex.first(where: \.isHittable) else { return XCTFail("no \(title) row on screen") }
        row.tap()
        p(1.2)
    }

    /// The note left with blocks selected: the list has its tab bar, and the
    /// note opens again with nothing selected and no Done.
    func testLeavingTheNoteEndsTheSelection() {
        let done = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Done, ")).firstMatch
        swipe(row: 1, left: true)
        swipe(row: 4, left: true)
        XCTAssertTrue(app.buttons["Done, 2 blocks selected"].firstMatch.waitForExistence(timeout: 4), "two swipes selected two blocks")
        app.buttons["back-history"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "the tab bar is back on the list")
        p(0.8)
        shot("block-select-left-list")
        tapRow("All notes")
        tapRow("Blocks")
        XCTAssertTrue(app.buttons["back-history"].firstMatch.waitForExistence(timeout: 4), "the note opened from the list")
        XCTAssertTrue(done.waitForNonExistence(timeout: 3), "the note opens again with no Done")
        XCTAssertTrue(app.buttons["Note actions"].firstMatch.exists, "its own actions are in the bar")
        shot("block-select-left-again")

        // Another note takes its place, as from a link or a widget.
        swipe(row: 2, left: true)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "a new selection starts from one")
        try? "# Other\n\nWords\n".write(toFile: (env["KORE_VAULT"] ?? "") + "/Other.md", atomically: true, encoding: .utf8)
        followLink(to: "Other.md")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'Words'")).firstMatch.waitForExistence(timeout: 4), "the other note opened")
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "the other note has the tab bar")
        XCTAssertTrue(done.waitForNonExistence(timeout: 3), "and no Done")
    }

    func testQuickActionAndDelete() {
        swipe(row: 4, left: false)
        XCTAssertTrue(waitForFile { $0.contains("- [x] Call Anna") }, "swiping a task right completes it: \(file)")
        shot("v20-blocks-completed")
        swipe(row: 1, left: true)
        let delete = app.buttons["block-delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 4), "Delete sits on the bar, apart from the other verbs")
        delete.tap()
        XCTAssertTrue(waitForFile { !$0.contains("First idea") }, "Delete removed the block: \(file)")
        p(0.6)
        shot("v20-blocks-deleted")
    }

    /// The bar's order matches the Mac's block menu; More holds the rest.
    private func more() {
        let button = app.buttons["block-more"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 4), "the bar ends with More")
        button.tap()
        p(1.2)
    }

    func testBarOrderAndMoreSheet() {
        swipe(row: 2, left: true)
        XCTAssertTrue(app.buttons["block-more"].firstMatch.waitForExistence(timeout: 4), "the swipe selected the block")
        let order = ["Turn into", "Move", "Date", "Ask AI"].map { app.buttons[$0].firstMatch.frame.midX }
        XCTAssertEqual(order, order.sorted(), "Turn into, Move, Date, Ask AI, left to right: \(order)")
        let moreX = app.buttons["block-more"].firstMatch.frame.midX, deleteX = app.buttons["block-delete"].firstMatch.frame.midX
        XCTAssertLessThan(order.last ?? 0, moreX, "More comes after the verbs")
        XCTAssertLessThan(moreX, deleteX, "Delete comes last, on its own")
        more()
        shot("v40-blocks-more")
        for name in ["Move up", "Move down", "Outdent", "Indent", "Duplicate", "Copy", "Zoom", "Copy link"] {
            XCTAssertTrue(app.buttons[name].firstMatch.exists, "More offers \(name)")
        }
        // Move down carries the child along and keeps the sheet open.
        app.buttons["Move down"].firstMatch.tap()
        XCTAssertTrue(waitForFile { $0.contains("- [ ] Call Anna\n- Second idea\n  - child of second\n") }, "Move down moved the block with its child: \(file)")
        app.buttons["Duplicate"].firstMatch.tap()
        XCTAssertTrue(waitForFile { $0.components(separatedBy: "  - child of second").count == 3 }, "Duplicate copied the block with its child: \(file)")
    }

    func testCopyLinkGivesTheBlockAnId() {
        swipe(row: 1, left: true)
        more()
        app.buttons["Copy link"].firstMatch.tap()
        XCTAssertTrue(waitForFile { $0.range(of: #"- First idea \^[a-z0-9]{6}\n"#, options: .regularExpression) != nil }, "Copy link gave the block an id: \(file)")
        p(0.8)
        // The id is hidden off the caret line: the row reads as before.
        shot("v40-blocks-linked")
    }

    /// A table is one block: a swipe on any row selects all of it, and Delete takes it whole.
    func testTableIsOneBlock() {
        try? "# Table\n\n| Name | Role |\n| --- | --- |\n| Anna | Design |\n| Luca | Build |\n\nAfter the table\n"
            .write(toFile: (env["KORE_VAULT"] ?? "") + "/Table.md", atomically: true, encoding: .utf8)
        open("Table.md")
        swipe(row: 1, left: true)
        XCTAssertTrue(app.buttons["Done, 1 block selected"].firstMatch.waitForExistence(timeout: 4), "the swipe selected the table as one block")
        shot("v40-blocks-table")
        app.buttons["block-delete"].firstMatch.tap()
        let table = { (try? String(contentsOfFile: (self.env["KORE_VAULT"] ?? "") + "/Table.md", encoding: .utf8)) ?? "" }
        for _ in 0..<20 where table().contains("Anna") { p(0.3) }
        XCTAssertFalse(table().contains("|"), "Delete took the whole table: \(table())")
        XCTAssertTrue(table().contains("After the table"), "the paragraph after it stays: \(table())")
    }

    /// A table wider than the page wraps its words inside their columns, and
    /// a tap on a cell writes in that cell.
    func testAWideTableWrapsAndATapWritesInItsCell() {
        let path = (env["KORE_VAULT"] ?? "") + "/Wide table.md"
        let need = "a warm window and water twice a week, more when the leaves turn pale"
        try? "# Plants\n\n| Plant | What it needs |\n| --- | --- |\n| basil | \(need) |\n| lemon | the south wall, a deep pot and \(need) |\n| fern | shade |\n\nAfter the table\n"
            .write(toFile: path, atomically: true, encoding: .utf8)
        open("Wide table.md")
        shot("v48-table-wide")
        pt(260, 265).tap()
        p(0.8)
        app.typeText("zq")
        shot("v48-table-wide-editing")
        let row = { ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").components(separatedBy: "\n").first { $0.hasPrefix("| basil") } ?? "" }
        for _ in 0..<20 where !row().contains("zq") { p(0.3) }
        let cells = row().components(separatedBy: "|")
        XCTAssertTrue(cells.count == 4 && cells[2].contains("zq"), "the words went into the cell under the finger: \(row())")
        XCTAssertFalse(cells.count == 4 && cells[2].hasSuffix("zq "), "not at the row's end: \(row())")
    }

    /// A table with more columns than the page follows the finger sideways, the
    /// note's page stays, and a tap then writes in the column under it.
    func testATableWiderThanThePageScrolls() {
        let path = (env["KORE_VAULT"] ?? "") + "/Harvest table.md"
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let rows = (1...12).map { bed in "| bed \(bed) | " + months.indices.map { "\(112 + 97 * bed + 13 * $0).50" }.joined(separator: " | ") + " |" }
        let note = "# Harvest table\n\n| Bed | \(months.joined(separator: " | ")) |\n|---|\(String(repeating: "---:|", count: 12))\n\(rows.joined(separator: "\n"))\n\nUnder the table\n"
        try? note.write(toFile: path, atomically: true, encoding: .utf8)
        open("Harvest table.md")
        shot("v48-table-scroll-start")
        // From left to right first: a table at its start does not let the page go back.
        pt(120, 400).press(forDuration: 0.05, thenDragTo: pt(320, 400))
        p(0.8)
        shot("v48-table-scroll-stays")
        for _ in 0..<4 { pt(330, 400).press(forDuration: 0.05, thenDragTo: pt(60, 400), withVelocity: .fast, thenHoldForDuration: 0) }
        shot("v48-table-scroll-moved")
        p(2)
        shot("v48-table-scroll-end")
        pt(330, 400).tap()
        p(0.8)
        app.typeText("zq")
        shot("v48-table-scroll-editing")
        let row = { ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").components(separatedBy: "\n").first { $0.contains("zq") } ?? "" }
        for _ in 0..<20 where row().isEmpty { p(0.3) }
        let column = row().components(separatedBy: "|").firstIndex { $0.contains("zq") } ?? 0
        XCTAssertGreaterThan(column, 9, "the words went into the column under the finger: \(row())")
    }

    /// The tables an agent writes in other ways than ours show as tables.
    func testEveryShapeOfTableIsOne() {
        let note = "# Table shapes\n\nBed | Plant | Water\n--- | --- | ---\n1 | [[Table|The mint]] | daily\n2 | Sage | weekly\n\nWhat they cost:\n\n| Plant | Seen | Cost |\n|:---|:---:|---:|\n| Mint | yes | 4.50 |\n| Sage | no | 12.00 |\n\nWhat goes where:\n\n| Bed | Plants | Why |\n|---|---|---:|\n| 1 | mint<br>sage<br>thyme | they like the same water |\n| 2 | roses | the wall keeps the wind away from them all winter, and the morning sun reaches them first |\n\nUnder the tables.\n"
        let path = (env["KORE_VAULT"] ?? "") + "/Table shapes.md"
        try? note.write(toFile: path, atomically: true, encoding: .utf8)
        open("Table shapes.md")
        shot("v48-table-shapes")
        XCTAssertEqual(try? String(contentsOfFile: path, encoding: .utf8), note, "opening it writes nothing")
    }

    /// A bullet folds its children away (Mario 2026-12-20, Tauri's
    /// collapsed item): the file says so with `+ `, as Tauri and the Mac
    /// write it, and the fold is still there when the note opens again.
    func testBulletFoldsIntoTheFileAndStaysFolded() {
        // The chevron after "Second idea" (as v41-blocks-folded shows it, at
        // 17 pt text): a tap folds it.
        let chevron = pt(CGFloat(Double(env["KORE_FOLD_X"] ?? "") ?? 155), row(2))
        chevron.tap()
        XCTAssertTrue(waitForFile { $0.contains("+ Second idea\n  - child of second\n") }, "the fold is the `+ ` marker: \(file)")
        p(0.8)
        shot("v41-blocks-folded")
        // Its child gone, the to-do moved up into row 3: a swipe there ticks it.
        swipe(row: 3, left: false)
        XCTAssertTrue(waitForFile { $0.contains("- [x] Call Anna") }, "the child folded away and Call Anna moved up: \(file)")
        app.terminate()
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
        open("Blocks.md")
        swipe(row: 3, left: false)
        XCTAssertTrue(waitForFile { $0.contains("- [ ] Call Anna") }, "still folded after a relaunch: row 3 is Call Anna: \(file)")
        // Its chevron again opens it: the marker goes back to `- `.
        chevron.tap()
        XCTAssertTrue(waitForFile { $0.contains("- Second idea\n  - child of second\n") }, "opened, the bullet is `- ` again: \(file)")
    }

    /// Zoom from the block bar shows the path; a swipe back steps out one
    /// level at a time (the blocks grill, 2026-12-19).
    func testZoomFromMoreAndSwipeBackOneLevel() {
        try? "# Zoom\n\n- Outer\n  - Middle\n    - Inner leaf\n- Other\n"
            .write(toFile: (env["KORE_VAULT"] ?? "") + "/Zoom.md", atomically: true, encoding: .utf8)
        open("Zoom.md")
        swipe(row: 3, left: true)
        // Zoom lives in More since Delete took its own place on the bar (Mario 2026-12-21).
        more()
        let zoom = app.buttons["block-zoom"].firstMatch
        XCTAssertTrue(zoom.waitForExistence(timeout: 4), "More offers Zoom")
        zoom.tap()
        p(1.2)
        shot("v41-zoom-inner")
        XCTAssertTrue(app.buttons["Back to Middle"].firstMatch.waitForExistence(timeout: 3), "the path shows the item above")
        XCTAssertTrue(app.buttons["Back to Outer"].firstMatch.exists, "and the one above it")
        func swipeBack() {
            pt(60, 560).press(forDuration: 0.02, thenDragTo: pt(300, 560), withVelocity: .fast, thenHoldForDuration: 0)
            p(1.0)
        }
        swipeBack()
        XCTAssertTrue(app.buttons["Back to Outer"].firstMatch.waitForExistence(timeout: 3), "one swipe: zoomed on Middle, Outer above it")
        XCTAssertFalse(app.buttons["Back to Middle"].firstMatch.exists, "Middle is now the zoom, not a crumb")
        swipeBack()
        XCTAssertFalse(app.buttons["Back to Outer"].firstMatch.exists, "two swipes: zoomed on Outer")
        XCTAssertTrue(app.buttons["Back to Zoom"].firstMatch.exists, "the note is the only crumb left")
        swipeBack()
        XCTAssertTrue(app.buttons["Back to Zoom"].firstMatch.waitForNonExistence(timeout: 3), "three swipes: the whole note")
        shot("v41-zoom-out")
    }
}
