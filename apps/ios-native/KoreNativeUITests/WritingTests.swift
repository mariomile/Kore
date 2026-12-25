import XCTest

/// Settings, Writing, on an empty note: "Start with a bullet" and "Bullet after
/// a heading" write what they promise, and a note left as it was stays empty.
///
///     TEST_RUNNER_KORE_VAULT=<synthetic vault> TEST_RUNNER_KORE_SHOTS=<dir> xcodebuild test \
///       -only-testing:KoreNativeUITests/WritingTests …
final class WritingTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var note: String { (env["KORE_VAULT"] ?? "/nonexistent") + "/Blank.md" }
    private var saved: String? { try? String(contentsOfFile: note, encoding: .utf8) }

    override func setUp() {
        continueAfterFailure = false
        put("", at: note)
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17",
                               "-editor.defaultBullet", "YES", "-editor.bulletAfterHeading", "YES", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10))
        p(1.2)
        app.open(URL(string: "korenative://open?path=Blank.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(1.8)
        // The first line, under the note's name. A point, not a text view: the
        // Daily pages behind the note keep their editors in the tree.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 240)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the tap brings the keyboard")
        p(0.8)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func type(_ text: String) {
        app.typeText(text)
        p(0.5)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/writing-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    /// The file once it has saved, 0.8 s after the last key.
    private func expect(_ wanted: String, _ message: String) {
        var text: String { (saved ?? "no file").trimmingCharacters(in: .newlines) }
        for _ in 0..<20 where text != wanted { p(0.25) }
        XCTAssertEqual(text, wanted, message)
    }

    func testStartWithBullet() {
        type("Idea")
        expect("- Idea", "an empty note starts with a bullet")
        shot("bullet")
    }

    func testBulletAfterHeading() {
        // Out of the first bullet, onto a plain line.
        type(XCUIKeyboardKey.delete.rawValue)
        type("# Plan")
        type("\n")
        type("first")
        expect("# Plan\n- first", "Return after a heading starts a bullet")
        shot("heading")
    }

    func testUntouchedStaysEmpty() {
        type("ab")
        type(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue)
        app.descendants(matching: .any).matching(identifier: "back-history").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Back leaves the note")
        p(1.5)
        XCTAssertEqual(saved, "", "the bullet the app put there is not saved")
    }
}
