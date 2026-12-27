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
        // Clear of the top bar, which hides what scrolls under it.
        for _ in 0..<6 where !(page.isHittable && page.frame.minY > 130) { app.swipeDown(velocity: .slow) }
        // The first web page waits for WebKit to start.
        sleep(8)
        shot("file-cards-web")
        // Its header, #26443c (ci/card_files.py).
        XCTAssertGreaterThan(page.screenshot().share(of: (0x26, 0x44, 0x3C)), 0.05, "the web page is drawn on its card")
        let report = card("Harbor report")
        // Clear of the tab bar too: a card half under it can already be pressed.
        let bar = app.buttons["Daily"].firstMatch.frame.minY
        for _ in 0..<6 where !(report.isHittable && report.frame.maxY < bar) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(report.isHittable && report.frame.maxY < bar, "the PDF has its card")
        // The block of colour on its first page.
        let harbor = (red: 33, green: 107, blue: 158)
        XCTAssertGreaterThan(report.screenshot().share(of: harbor, within: 20), 0.03, "the first page is drawn on its card")
        report.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Send a copy…"].firstMatch.waitForExistence(timeout: 4), "a long press offers Send a copy")
        shot("file-card-menu")
        app.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(report.waitForNonExistence(timeout: 8) || !report.isHittable, "Open leaves the cards")
        sleep(1)
        shot("file-card-open")
        XCTAssertGreaterThan(app.screenshot().share(of: harbor, within: 20), 0.02, "Open shows the PDF")
    }
}
