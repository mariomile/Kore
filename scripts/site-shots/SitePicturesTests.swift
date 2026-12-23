import XCTest

/// The website's iPhone pictures that take a tap: the note cards and the chat.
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
