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
        XCTAssertTrue(app.staticTexts["Hello widget"].waitForExistence(timeout: 20), "the markup is drawn")
        sleep(1)
        let last = app.staticTexts["Raw HTML in a frame."].firstMatch.frame
        XCTAssertEqual(frames.firstMatch.frame.maxY - last.maxY, 32, accuracy: 10, "the card ends with its content: no empty room under it")
        shot(app, "web-embed-shown")
        XCTAssertEqual(frames.firstMatch.frame.minY, rowTop, accuracy: 4, "the frame opens where its row was, never over the lines above")
        screenShot("web-embed-shown-screen")
        XCTAssertGreaterThan(inks(in: app.staticTexts["Hello widget"].firstMatch), 50, "the markup is painted, not only read out")
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("```embed\nhttps://example.com"), "the fences are the note's own text")
    }

    /// The card follows its content, up to two thirds of the window, and a
    /// scroll the page has no use for moves the note.
    func testAnHTMLCardIsAsTallAsItsContent() {
        // CI seeds "HTML height flow": a widget whose part opens past the window, with lines under it.
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "HTML height flow")
        let show = app.buttons["Show"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 20), "the fence is a row with Show")
        show.click()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'HTML embed'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Show loads the frame")
        func becomes(_ what: String, _ done: @escaping () -> Bool) {
            wait(for: [expectation(for: NSPredicate { _, _ in done() }, evaluatedWith: nil)], timeout: 10)
            XCTAssertTrue(done(), "\(what), got \(card.frame)")
        }
        becomes("closed, 60 pt") { abs(card.frame.height - 60) < 2 }
        shot(app, "html-height-closed")

        // The pointer rests on a card with nothing to scroll: the note moves.
        let top = card.frame.minY
        for sign in [CGFloat(-1), 1] where abs(card.frame.minY - top) < 5 {
            card.scroll(byDeltaX: 0, deltaY: sign * 60)
            sleep(1)
        }
        XCTAssertGreaterThan(abs(card.frame.minY - top), 5, "the note scrolls under the pointer")

        card.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 40, dy: 20)).click()
        let most = app.windows.firstMatch.frame.height * 2 / 3
        becomes("open, two thirds of the window") { abs(card.frame.height - most) < 30 }
        shot(app, "html-height-open")
    }

    /// A card out of sight above gets shorter: what is being read stays.
    func testTheTextUnderAnHTMLCardStaysWhereItIsRead() {
        // CI seeds "HTML place flow": a widget 300 tall that is 100 tall 20 s later, lines, then another one.
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        quickOpen(app, "HTML place flow")
        let shows = app.buttons.matching(NSPredicate(format: "label == 'Show'"))
        XCTAssertTrue(shows.firstMatch.waitForExistence(timeout: 20), "the first widget's row")
        shows.firstMatch.click()
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'HTML embed'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Show loads the frame")
        wait(for: [expectation(for: NSPredicate { _, _ in abs(card.frame.height - 300) < 2 }, evaluatedWith: nil)], timeout: 10)

        // The second widget's row is what is read, the first one above the window.
        // Out of sight a card may leave the tree a test reads.
        let row = shows.firstMatch, page = app.textViews.firstMatch, window = app.windows.firstMatch.frame
        func isAbove() -> Bool { !card.exists || card.frame.maxY <= window.minY }
        var down = CGFloat(-1)
        let start = card.frame.minY
        page.scroll(byDeltaX: 0, deltaY: down * 60)
        sleep(1)
        if card.exists, card.frame.minY >= start { down = 1 }
        for _ in 0..<8 where !isAbove() { page.scroll(byDeltaX: 0, deltaY: down * 100); usleep(300_000) }
        sleep(1)
        XCTAssertTrue(isAbove(), "the card is out of sight")
        XCTAssertTrue(window.contains(row.frame), "the other row is in it")
        let read = row.frame.minY
        sleep(25)
        XCTAssertEqual(row.frame.minY, read, accuracy: 2, "the row didn't move")

        for _ in 0..<12 where isAbove() { page.scroll(byDeltaX: 0, deltaY: down * -60); usleep(300_000) }
        wait(for: [expectation(for: NSPredicate { _, _ in card.exists && abs(card.frame.height - 100) < 2 }, evaluatedWith: nil)], timeout: 10)
        shot(app, "html-place-back")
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
        // The words alone: a scroll bar is painted even when the page is not.
        XCTAssertGreaterThan(inks(in: page), 50, "the page is painted, not only read out")
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("<iframe src=\"https://example.com/\" title=\"Harbour map\""), "the tag is the note's own text")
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
        XCTAssertTrue(framedText(app).waitForExistence(timeout: 30), "the page is loaded")
        sleep(1)
        shot(app, "iframe-shown-dark")
        XCTAssertGreaterThan(inks(in: framedText(app)), 50, "and painted")
    }

    /// The first words of the page in a card, whatever its site says today.
    private func framedText(_ app: XCUIApplication) -> XCUIElement {
        app.webViews.staticTexts.firstMatch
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
