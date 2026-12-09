import XCTest

/// Settings, Writing: Start with a bullet, Bullet after a heading and the
/// smooth caret on empty notes. The vault needs empty `Blank one.md`,
/// `Blank two.md` and `Blank three.md` at its root; the run checks the files
/// on disk afterwards (`- Idea`, `# Plan\n- first`, and the third still empty).
final class WritingTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-editor.smoothCaret", env["KORE_SMOOTH"] ?? "YES"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        Thread.sleep(forTimeInterval: 1.2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    /// The opened note's first line (the seeded bullet under the title): the
    /// Daily pages under the note keep their editors in the tree, so a tap on
    /// "a text view" can land on one that has no keyboard to give.
    private func pageEditor() -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 240))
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

    func testStartWithBullet() {
        open("Blank one.md")
        shot("v20-writing-seed")
        pageEditor().tap()
        p(1.0)
        app.typeText("Idea")
        p(1.2)
        shot("v20-writing-bullet")
    }

    func testBulletAfterHeading() {
        open("Blank two.md")
        pageEditor().tap()
        p(1.0)
        // Out of the seeded bullet first, onto a plain line.
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        p(0.4)
        app.typeText("# Plan")
        p(0.4)
        app.typeText("\n")
        p(0.6)
        app.typeText("first")
        p(1.2)
        shot("v20-writing-heading")
    }

    func testUntouchedStaysEmpty() {
        open("Blank three.md")
        pageEditor().tap()
        p(1.5)
        shot("v20-writing-caret")
        app.typeText("ab")
        for i in 0..<6 { p(0.2); shot("v20-writing-caret-burst\(i)") }
        app.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue)
        p(0.6)
        app.buttons["Back"].firstMatch.tap()
        p(1.0)
    }

    func testCaretOnPage() {
        open("Knowledge/Reading list.md")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 330)).tap()
        p(1.5)
        for i in 0..<6 { p(0.2); shot("v20-writing-pagecaret\(i)") }
        let today = Date.now.formatted(.iso8601.year().month().day())
        open("daily/\(today).md")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 400)).tap()
        p(1.5)
        for i in 0..<6 { p(0.2); shot("v20-writing-daycaret\(i)") }
    }
}
