import XCTest

/// The cards of a folder that holds one of every kind of file (ci/card_files.py,
/// "Card flow"): each shows what is in it, and opens.
final class FileCardTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-kore.allNotes.layout", "grid",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light", "-list.openOnFolders", "NO"]
        app.launch()
    }

    override func tearDown() {
        if (testRun?.failureCount ?? 0) > 0 { shot("file-cards-failed") }
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    private func card(_ title: String) -> XCUIElement {
        app.buttons.matching(identifier: "file.card").matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    func testAFoldersFilesShowTheirContentAndOpen() {
        let notes = app.buttons["Notes"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 15))
        notes.tap()
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5), "the Notes home has All notes")
        all.tap()
        let folders = app.buttons["Folders"].firstMatch
        XCTAssertTrue(folders.waitForExistence(timeout: 5), "All notes opens")
        folders.tap()
        let folder = app.staticTexts["Card flow"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5), "the seeded folder is listed")
        folder.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "file.card").firstMatch.waitForExistence(timeout: 10), "files show as cards")
        // Quick Look draws the video a little later.
        sleep(4)
        shot("file-cards")
        for part in 2...4 {
            app.swipeUp(velocity: .slow)
            sleep(2)
            shot("file-cards-\(part)")
        }
        let page = card("Landing page")
        for _ in 0..<6 where !page.isHittable { app.swipeDown(velocity: .slow) }
        // The first web page waits for WebKit to start.
        sleep(8)
        shot("file-cards-web")
        let report = card("Harbor report")
        for _ in 0..<6 where !report.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(report.isHittable, "the PDF has its card")
        report.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Send a copy…"].firstMatch.waitForExistence(timeout: 4), "a long press offers Send a copy")
        shot("file-card-menu")
        app.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(report.waitForNonExistence(timeout: 8) || !report.isHittable, "Open shows the PDF")
        sleep(1)
        shot("file-card-open")
    }
}
