import XCTest

/// Kore #872 on the iPhone, on an Obsidian vault from
/// `bench/make-naming-vault.py` (screenshots v25-naming-*): notes are named
/// by their file, the page draws that name above a first heading that says
/// something else, and lists show the folder beside notes sharing a name.
///
///     TEST_RUNNER_KORE_VAULT=<vault> TEST_RUNNER_KORE_SHOTS=<dir> TEST_RUNNER_KORE_SCHEME=light \
///       xcodebuild test -only-testing:KoreNativeUITests/NamingTests …
final class NamingTests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25))
        Thread.sleep(forTimeInterval: 1)
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 0.6)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v25-naming-\(tag)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    private func label(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func openAll() {
        app.buttons["Notes"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.8)
        let all = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        Thread.sleep(forTimeInterval: 1)
    }

    func test1_ListNamesByFileWithFolderHints() {
        openAll()
        XCTAssertTrue(label("CV Atlas").waitForExistence(timeout: 5), "named by its file, not # Ada Lovelace")
        XCTAssertTrue(label("CV Garden").exists)
        XCTAssertTrue(label("Books to read").exists, "frontmatter title: still names")
        shot("all-notes")
        XCTAssertTrue(label("in Acme").exists && label("in Globex").exists, "the folder beside each Meetings")
        XCTAssertFalse(label("in CVs").exists, "no hint on names of their own")
    }

    func test2_SearchShowsFolderHints() {
        openAll()
        let field = app.textFields["Search anything…"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Meetings")
        XCTAssertTrue(label("in Acme").waitForExistence(timeout: 5))
        XCTAssertTrue(label("in Globex").exists)
        shot("search")
    }

    func test3_InlineTitleAboveADifferentHeading() {
        app.open(URL(string: "korenative://open?path=CVs/CV%20Atlas.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let title = app.staticTexts["note-inline-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the name above # Ada Lovelace")
        XCTAssertEqual(title.label, "CV Atlas")
        shot("inline-title")
        // A heading that already says the name draws no second title.
        app.open(URL(string: "korenative://open?path=Garden%20plan.md")!)
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(app.staticTexts["note-inline-title"].exists)
    }

    func test4_InlineTitleForANoteWithNoTitleLine() {
        app.open(URL(string: "korenative://open?path=Calls/Weekly%20sync.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let title = app.staticTexts["note-inline-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the file name as the title of a note with no # line")
        XCTAssertEqual(title.label, "Weekly sync")
        shot("no-title")
    }
}
