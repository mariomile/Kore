import XCTest

/// ` ```embed ` fences on the real app (Tauri's embedded-media.tsx): a link
/// is the page's card, raw HTML a row that loads nothing until Show, and in
/// a private note both are a lock row.
final class WebEmbedFlowUITests: KoreFlowTestCase {
    func testAnHTMLEmbedLoadsOnlyAfterShow() {
        // CI seeds "Web embed flow": a link fence and an HTML fence (macos-native-proto.yml).
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Web embed flow")

        let frames = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'HTML embed'"))
        let show = app.buttons["Show"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 20), "the HTML fence is a row with Show")
        XCTAssertTrue(app.staticTexts["Runs in a sandboxed frame. Nothing loads until you show it."].exists, "it says nothing has loaded")
        XCTAssertEqual(frames.count, 0, "no frame before Show")
        sleep(1)
        shot(app, "web-embed-row")

        let rowTop = show.frame.midY - 26 // the row is 52 high, Show centred in it
        show.click()
        XCTAssertTrue(frames.firstMatch.waitForExistence(timeout: 20), "Show loads the frame")
        let tall = expectation(for: NSPredicate { _, _ in frames.firstMatch.frame.height > 300 }, evaluatedWith: frames.firstMatch)
        wait(for: [tall], timeout: 20)
        XCTAssertTrue(app.staticTexts["Hello widget"].waitForExistence(timeout: 20), "the markup is drawn")
        sleep(1)
        shot(app, "web-embed-shown")
        XCTAssertEqual(frames.firstMatch.frame.minY, rowTop, accuracy: 4, "the frame opens where its row was, never over the lines above")
        screenShot("web-embed-shown-screen")
        XCTAssertGreaterThan(inks(in: frames.firstMatch), 50, "the markup is painted, not only read out")
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("```embed\nhttps://example.com"), "the fences are the note's own text")
    }

    func testAPrivateNoteLocksItsEmbeds() {
        // CI seeds "Private embed flow": `private: true` with an HTML fence.
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Private embed flow")
        let lock = app.staticTexts["Remote embeds are disabled for private notes."]
        XCTAssertTrue(lock.waitForExistence(timeout: 20), "the fence is a lock row")
        XCTAssertFalse(app.buttons["Show"].exists, "with nothing to show")
        sleep(1)
        shot(app, "web-embed-private")
    }

    /// The dark theme: the rows and the card take the dark inks.
    func testWebEmbedsInTheDarkTheme() {
        let app = launch(["-kore.mac.theme", "dark"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Web embed flow")
        let show = app.buttons["Show"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 20), "the HTML row is drawn")
        sleep(1)
        shot(app, "web-embed-row-dark")
        show.click()
        XCTAssertTrue(app.staticTexts["Hello widget"].waitForExistence(timeout: 20), "the markup is drawn")
        sleep(1)
        shot(app, "web-embed-shown-dark")
    }

    /// The whole screen as the display shows it. Until 0.2.45 every web
    /// view was blank on macOS 27 (Mermaid's too), though its text was there
    /// to read: this one says if the page is really drawn.
    private func screenShot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
