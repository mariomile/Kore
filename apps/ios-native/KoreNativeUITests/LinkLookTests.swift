import XCTest

/// Links (bench/links-*.png): hold a link to change how it reads, and a
/// YouTube preview plays in the note and saves moments under itself. Writes
/// its own `Research/Voice AI market.md` and
/// `$KORE_SHOTS/links-<tag>-<light|dark>.png`.
final class LinkLookTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var note: String { (env["KORE_VAULT"] ?? "") + "/Research/Voice AI market.md" }

    override func setUp() {
        continueAfterFailure = false
        // Its own note: the flows' vault has none, and each test changes it.
        try? FileManager.default.createDirectory(atPath: (note as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? """
        # Voice AI market

        Pricing reference: [Stripe pricing](https://stripe.com/pricing) and the [speech page](https://en.wikipedia.org/wiki/Speech_synthesis) on usage billing.

        https://en.wikipedia.org/wiki/Speech_recognition

        ![](https://www.youtube.com/watch?v=aircAruvnKk)

        - [0:00](https://youtu.be/aircAruvnKk?t=0) Intro

        """.write(toFile: note, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.open(URL(string: "korenative://open?path=Research/Voice%20AI%20market.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(3)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/links-\(tag)-\(scheme).png"))
    }

    private var text: String { (try? String(contentsOfFile: note, encoding: .utf8)) ?? "" }

    /// Hold the Stripe mention, pick Plain link: the file holds `<url>`.
    func testHoldAMentionToChangeItsLook() {
        shot("note")
        pt(215, 198).press(forDuration: 0.8)
        let plain = app.buttons["link-look-plain"].firstMatch
        XCTAssertTrue(plain.waitForExistence(timeout: 3), "the Show link as menu opens on a held mention")
        shot("menu")
        plain.tap()
        p(1.5)
        XCTAssertTrue(text.contains("<https://stripe.com/pricing>"), text)
        XCTAssertFalse(text.contains("[Stripe pricing]("))
        shot("plain")
    }

    /// Hold the video, pick Card: the preview becomes a bare address.
    func testHoldAPreviewToShowItAsACard() {
        pt(200, 430).press(forDuration: 0.8)
        let card = app.buttons["link-look-card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.tap()
        p(1.5)
        XCTAssertTrue(text.contains("\nhttps://www.youtube.com/watch?v=aircAruvnKk\n"), text)
        shot("video-card")
    }

    /// Tap the video: it plays in the note. Save moment writes a line under
    /// it (only a playing video saves one: not playing, the chip starts it).
    func testVideoPlaysInTheNoteAndSavesAMoment() {
        pt(200, 430).tap()
        let player = app.descendants(matching: .any).matching(identifier: "inline-player").firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 5), "the video plays in the note")
        p(8)
        shot("playing")
        pt(182, 607).tap()
        p(1.5)
        // The note came with one moment. The time isn't checked: YouTube can
        // refuse to play on a test machine, and the video then stays at 0:00.
        let moments = text.components(separatedBy: "\n").filter { $0.range(of: #"^- \[\d+:\d\d\]\(https://youtu\.be/aircAruvnKk\?t=\d+\) "#, options: .regularExpression) != nil }
        XCTAssertEqual(moments.count, 2, text)
        shot("moment")
    }
}
