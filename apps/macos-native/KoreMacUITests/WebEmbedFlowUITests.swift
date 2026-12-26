import XCTest

/// ` ```embed ` fences on the real app (Tauri's embedded-media.tsx): a link
/// is the page's card, raw HTML a row that loads nothing until Show, and in
/// a private note both are a lock row. A pasted iframe is a row with Show too.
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

    /// An iframe pasted in a note (Tauri's iframe-card-plugin.ts).
    func testAPastedIframeLoadsOnlyAfterShow() {
        // CI seeds "Iframe flow": one https iframe with a title, one that is not https.
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "Iframe flow")

        let show = app.buttons["Show"].firstMatch, page = framedText(app)
        XCTAssertTrue(show.waitForExistence(timeout: 20), "the iframe is a row with Show")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Show'")).count, 1, "one that is not https stays text")
        XCTAssertTrue(app.staticTexts["Harbour map"].exists, "under the name the frame gives itself")
        XCTAssertTrue(app.staticTexts["Embedded page. Nothing loads until you open it."].exists, "it says nothing has loaded")
        sleep(2)
        XCTAssertFalse(page.exists, "and nothing has")
        shot(app, "iframe-row")

        let rowTop = show.frame.midY - 26 // the row is 52 high, Show centred in it
        show.click()
        XCTAssertTrue(page.waitForExistence(timeout: 30), "Show loads the page")
        let frame = app.webViews.firstMatch
        let tall = expectation(for: NSPredicate { _, _ in abs(frame.frame.height - 320) < 2 }, evaluatedWith: frame)
        wait(for: [tall], timeout: 10)
        XCTAssertEqual(frame.frame.minY, rowTop, accuracy: 4, "where its row was, never over the lines above")
        sleep(1)
        shot(app, "iframe-shown")
        XCTAssertGreaterThan(inks(in: frame), 50, "the page is painted, not only read out")
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("<iframe src=\"https://example.com/\" title=\"Harbour map\""), "the tag is the note's own text")
    }

    // TEMPORARY: what keeps the framed page from painting.
    func testZDiagnoseA() { variants(0...2) }
    func testZDiagnoseB() { variants(3...5) }
    func testZDiagnoseC() { variants(6...8) }
    private func variants(_ range: ClosedRange<Int>) {
        for variant in range {
            let app = launch(["-kore.diag.frame", "\(variant)"])
            _ = app.textViews.firstMatch.waitForExistence(timeout: 30)
            quickOpen(app, "Iframe flow")
            let show = app.buttons["Show"].firstMatch
            guard show.waitForExistence(timeout: 20) else { continue }
            show.click()
            sleep(10)
            screenShot("diag-variant-\(variant)")
        }
    }
    func testZDiagnoseFences() {
        let app = launch()
        _ = app.textViews.firstMatch.waitForExistence(timeout: 30)
        for name in ["Diag tag kore", "Diag fence example", "Diag fence sandbox kore"] {
            quickOpen(app, name)
            let show = app.buttons["Show"].firstMatch
            guard show.waitForExistence(timeout: 20) else { continue }
            show.click()
            sleep(10)
            screenShot(name.lowercased().replacingOccurrences(of: " ", with: "-"))
        }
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
        quickOpen(app, "Iframe flow")
        XCTAssertTrue(app.staticTexts["Harbour map"].waitForExistence(timeout: 20), "the iframe's row is drawn")
        sleep(1)
        shot(app, "iframe-row-dark")
        show.click()
        XCTAssertTrue(framedText(app).waitForExistence(timeout: 30), "the page is drawn")
        sleep(1)
        shot(app, "iframe-shown-dark")
    }

    /// The words example.com opens with.
    private func framedText(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'This domain is for'")).firstMatch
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
