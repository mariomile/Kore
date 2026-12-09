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
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: .now)!.formatted(.iso8601.year().month().day())
        XCTAssertTrue(waitForFile { $0.contains("- [ ] Second idea [[\(tomorrow)]]") }, "Date added the day: \(file)")
        shot("v20-blocks-dated")
        app.buttons["Done, 1 block selected"].firstMatch.tap()
        p(0.8)
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 3), "Done brings the tab bar back")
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

    func testQuickActionAndDelete() {
        swipe(row: 4, left: false)
        XCTAssertTrue(waitForFile { $0.contains("- [x] Call Anna") }, "swiping a task right completes it: \(file)")
        shot("v20-blocks-completed")
        swipe(row: 1, left: true)
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(waitForFile { !$0.contains("First idea") }, "Delete removed the block: \(file)")
        p(0.6)
        shot("v20-blocks-deleted")
    }
}
