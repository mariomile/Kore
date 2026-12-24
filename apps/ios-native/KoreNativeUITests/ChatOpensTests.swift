import XCTest

/// Chat opens on the first tap, whatever else the bar or the app is doing:
/// right after a launch, however long the finger stays (a busy phone turns a
/// tap into a longer press), and after another screen was asked for with it.
final class ChatOpensTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var chat: XCUIElement { app.buttons["Chat"].firstMatch }
    private var composer: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Ask your notes anything…'")).firstMatch
    }

    override func setUp() { continueAfterFailure = true }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-KoreDemoChat", "YES"] + extra
        app.launch()
        XCTAssertTrue(chat.waitForExistence(timeout: 20), "the bar")
    }

    /// Chat is open, or the failure says what a second tap does: it opens when
    /// the first was lost, and never when the app believes Chat is open.
    private func expectChat(_ what: String) {
        guard !composer.waitForExistence(timeout: 5) else { return }
        let menu = app.descendants(matching: .any)["tab-hold-menu"].firstMatch.exists
        let film = XCTAttachment(screenshot: app.screenshot())
        film.name = "no chat, \(what)"
        film.lifetime = .keepAlways
        add(film)
        chat.tap()
        let second = composer.waitForExistence(timeout: 5)
        XCTFail("\(what): Chat never opened. Held menu showing: \(menu). A second tap opens it: \(second)")
    }

    private func closeChat() {
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(composer.waitForNonExistence(timeout: 5), "Chat closes")
    }

    func testTheFirstTapOfALaunch() {
        for round in 1...10 {
            launch()
            chat.tap()
            expectChat("launch \(round)")
            app.terminate()
        }
    }

    /// 0.35 s is where the bar's hold takes a touch over from the tap.
    func testAPressOfAnyLength() {
        launch()
        for length in [0.05, 0.2, 0.3, 0.32, 0.34, 0.35, 0.36, 0.38, 0.4, 0.45, 0.6, 1.0] {
            for round in 1...3 {
                chat.press(forDuration: length)
                expectChat("a press of \(length) s, round \(round)")
                closeChat()
            }
        }
    }

    /// Seen once on a loaded machine: the finger came and went while the app
    /// was busy, the bar's glass swelled, and nothing opened.
    func testATapWhileTheAppIsBusy() throws {
        for round in 1...6 {
            let links = try launchWithLinks()
            // Found before the app gets busy: only the touch goes in after.
            let point = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: chat.frame.midX, dy: chat.frame.midY))
            try "korenative://bench?do=busy&ms=700&n=20\n".write(to: links, atomically: true, encoding: .utf8)
            Thread.sleep(forTimeInterval: 0.15 + Double(round) * 0.1)
            point.tap()
            Thread.sleep(forTimeInterval: 16)
            expectChat("a tap while busy, round \(round)")
            app.terminate()
        }
    }

    private func launchWithLinks() throws -> URL {
        let links = FileManager.default.temporaryDirectory.appendingPathComponent("chat-links-\(UUID().uuidString).txt")
        launch(["-KorePerfBench", "YES", "-KoreBenchLinks", links.path])
        return links
    }

    /// Asked for in the same moment as another screen, Chat may wait its turn
    /// or give way, but the bar's Chat still opens it afterwards.
    func testAfterItWasAskedForWithAnotherScreen() throws {
        let links = try launchWithLinks()
        try "korenative://capture\nkorenative://chat\n".write(to: links, atomically: true, encoding: .utf8)
        let capture = app.descendants(matching: .any)["capture-field"].firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 10) || composer.exists, "one of the two screens opens")
        // By the sheet itself: a swipe on the page may only put the keyboard away.
        for _ in 1...4 where !chat.isHittable {
            if composer.exists {
                closeChat()
            } else if capture.exists {
                let above = capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -12))
                above.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)), withVelocity: .fast, thenHoldForDuration: 0)
            }
            Thread.sleep(forTimeInterval: 1)
        }
        guard chat.isHittable else {
            XCTFail("the other screen never went away, so this says nothing about Chat. Capture: \(capture.exists), Chat: \(composer.exists)")
            return
        }
        chat.tap()
        expectChat("after a capture asked for with it")
    }
}
