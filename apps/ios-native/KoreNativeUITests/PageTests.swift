import XCTest

/// Screenshots of the note page and the tab bar for a review pass
/// (bench/screenshots/v19-*). Each test opens a screen on a synthetic vault
/// and writes `$KORE_SHOTS/<tag>-<light|dark>.png`; set the simulator's
/// appearance before the run.
///
///     KORE_VAULT=<synthetic vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/PageTests
///
/// The vault needs `Projects/Atlas Launch Plan.md` (properties, outline,
/// table, picture, tasks with metadata) and `Knowledge/Reading list.md`
/// (long enough to scroll), as bench/make-page-vault.py writes them.
final class PageTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func drag(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, velocity: XCUIGestureVelocity = .default, hold: Double = 0.3) {
        pt(x1, y1).press(forDuration: 0.05, thenDragTo: pt(x2, y2), withVelocity: velocity, thenHoldForDuration: hold)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    /// Opens a note through the app's link, answering the system's "Open in" prompt.
    private func open(_ path: String) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        app.open(URL(string: "korenative://open?path=\(encoded)")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(1.8)
    }

    private var tabBarShown: Bool {
        let daily = app.buttons["Daily"].firstMatch
        return daily.exists && daily.isHittable
    }

    func testNotePage() {
        open("Projects/Atlas Launch Plan.md")
        shot("v19-note-top")
        // Outline and backlinks sit at the top of the ••• menu.
        app.buttons["Note actions"].firstMatch.tap()
        p(0.8)
        app.buttons["Outline"].firstMatch.tap()
        p(1.2)
        shot("v19-outline")
        // Jump to the tasks from the outline: their metadata reads as chips.
        let tasks = app.buttons.matching(NSPredicate(format: "label == 'Tasks'")).firstMatch
        if tasks.exists { tasks.tap(); p(1.4); shot("v19-outline-jump") } else { pt(201, 120).tap(); p(0.6) }
        for _ in 0..<2 { drag(200, 640, 200, 260, velocity: .fast); p(0.6) }
        shot("v19-note-middle")
        for _ in 0..<6 { drag(200, 700, 200, 150, velocity: .fast); p(0.5) }
        p(1)
        shot("v19-note-end")
        app.buttons["Note actions"].firstMatch.tap()
        p(0.8)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Linked from'")).firstMatch.tap()
        p(1.2)
        shot("v19-backlinks-sheet")
    }

    func testTabBarHides() {
        open("Knowledge/Reading list.md")
        XCTAssertTrue(tabBarShown, "the bar starts in place")
        drag(200, 650, 200, 300, hold: 0.4)
        p(0.6)
        shot("v19-tabbar-hidden")
        XCTAssertFalse(tabBarShown, "scrolling down slides the bar away")
        drag(200, 300, 200, 520, hold: 0.4)
        p(0.6)
        shot("v19-tabbar-back")
        XCTAssertTrue(tabBarShown, "scrolling up brings it back")
        for _ in 0..<12 { drag(200, 720, 200, 120, velocity: .fast, hold: 0.05) }
        p(1.5)
        shot("v19-tabbar-end")
        XCTAssertTrue(tabBarShown, "at the end the bar is back")
    }

    func testListsAndDaily() {
        shot("v19-daily")
        drag(200, 650, 200, 300, hold: 0.4)
        p(0.6)
        shot("v19-daily-scrolled")
        app.buttons["Notes"].firstMatch.tap()
        p(0.8)
        let all = app.buttons["All notes"].firstMatch
        if all.waitForExistence(timeout: 3) { all.tap() } else { app.staticTexts["All notes"].firstMatch.tap() }
        p(1.2)
        shot("v19-notes")
        drag(200, 650, 200, 350, hold: 0.4)
        p(0.6)
        shot("v19-notes-scrolled")
        // Long press a note: its preview reads chips too.
        drag(200, 350, 200, 650, hold: 0.4)
        p(0.8)
        let plan = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Atlas Launch Plan'")).firstMatch
        if plan.exists {
            plan.press(forDuration: 1.0)
            p(1.4)
            shot("v19-note-preview")
        }
    }

    func testXPostCard() {
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: .now)!
        let day = yesterday.formatted(.iso8601.year().month().day())
        open("daily/\(day).md")
        for _ in 0..<2 { drag(200, 700, 200, 250, velocity: .fast); p(0.5) }
        p(1.5)
        shot("v19-x-post")
    }

    /// Return at the end of a long bullet: the new bullet shows above the
    /// keyboard, caret on it, never hidden under the page.
    func testReturnOnBullet() {
        let today = "daily/\(Date.now.localDay).md"
        open(today)
        // The end of today's last bullet: scroll to the end, then tap past
        // the end of its last line.
        for _ in 0..<4 { drag(200, 700, 200, 200, velocity: .fast); p(0.4) }
        p(1.2)
        shot("v19-bullet-end")
        // The empty page under the last line puts the caret at the very end.
        pt(300, 680).tap()
        p(1.2)
        // The file ends with a newline: step back onto the bullet's end.
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        p(0.6)
        shot("v19-bullet-before")
        app.typeText("\n")
        p(0.8)
        app.typeText("Next idea")
        p(1.5)
        shot("v19-bullet-return")
        let file = (env["KORE_VAULT"] ?? "/nonexistent") + "/" + today
        let last = (try? String(contentsOfFile: file, encoding: .utf8))?.split(separator: "\n").suffix(2).map(String.init) ?? []
        XCTAssertTrue(last.first?.hasSuffix("to launch the platform from zero") ?? false, "the bullet above is whole: \(last)")
        XCTAssertEqual(last.last, "- Next idea", "Return starts a new bullet")
        let caret = app.descendants(matching: .any)["editor-caret"].firstMatch
        XCTAssertTrue(caret.exists, "the caret shows")
        XCTAssertLessThan(caret.frame.maxY, app.keyboards.firstMatch.frame.minY, "above the keyboard")
    }
}
