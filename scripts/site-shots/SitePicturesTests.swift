import XCTest

/// The website's iPhone pictures that take a tap: the note cards, a type's
/// table and board, the chat, and the pull that opens search for its clip.
/// iphone.sh copies this file into KoreNativeUITests; the demo engine answers.
final class SitePicturesTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(_ more: [String]) {
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-appearance.theme", env["KORE_SCHEME"] ?? "light",
                               "-editor.spellCheck", "<false/>"] + more
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 25)
        Thread.sleep(forTimeInterval: 2)
    }

    private func shot(_ name: String) throws {
        let file = "\(env["KORE_SHOTS"] ?? "/tmp")/iphone-\(name)-\(env["KORE_SCHEME"] ?? "light").png"
        try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: file))
    }

    func testCards() throws {
        launch(["-kore.allNotes.layout", "grid", "-KoreStartURL", "korenative://all"])
        // The row on the Notes page, not the tab at the bottom.
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
        row.tap()
        Thread.sleep(forTimeInterval: 3)
        try shot("cards")
    }

    func testTypeViews() throws {
        launch(["-KoreStartURL", "korenative://all"])
        let row = app.buttons.matching(NSPredicate(format: "label == 'Project' OR label BEGINSWITH 'Project, ' OR label BEGINSWITH 'Type Project'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
        row.tap()
        let views = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'View: '")).firstMatch
        XCTAssertTrue(views.waitForExistence(timeout: 8), app.debugDescription)
        // The type remembers its last view: the board, after the light pass.
        for (view, name) in [("All projects", "table"), ("By status", "board")] {
            if views.label != "View: \(view)" {
                views.tap()
                let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", view)).firstMatch
                XCTAssertTrue(choice.waitForExistence(timeout: 5), app.debugDescription)
                choice.tap()
            }
            Thread.sleep(forTimeInterval: 3)
            XCTAssertEqual(views.label, "View: \(view)")
            try shot(name)
        }
    }

    /// Recorded by iphone.sh: a slow pull on a note, then a few words.
    func testPullToSearch() {
        launch(["-KoreStartURL", "korenative://open?path=Knowledge/Offline%20first.md"])
        Thread.sleep(forTimeInterval: 1.5)
        let top = app.coordinate(withNormalizedOffset: .zero)
        top.withOffset(CGVector(dx: 210, dy: 360)).press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 210, dy: 560)),
                                                          withVelocity: 180, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 1)
        for letter in "ridge" { app.typeText(String(letter)); Thread.sleep(forTimeInterval: 0.08) }
        Thread.sleep(forTimeInterval: 2)
    }

    func testChat() throws {
        launch(["-KoreDemoChat", "YES", "-chat.name", "Sam", "-KoreStartURL", "korenative://chat"])
        let send = app.buttons["Send"].firstMatch
        if !app.keyboards.firstMatch.waitForExistence(timeout: 4) {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 759)).tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 4)
        }
        app.typeText("What should I do today?")
        send.tap()
        Thread.sleep(forTimeInterval: 10)
        if app.keyboards.firstMatch.exists { app.swipeDown(); Thread.sleep(forTimeInterval: 1.5) }
        try shot("chat")
    }
}
