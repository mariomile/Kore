import UIKit
import XCTest

/// Embedded content on the note page (bench/screenshots/v21-embeds-*): embedded
/// notes, sub-page blocks and zoom, mermaid, HTML and iframe cards, YouTube and
/// the Embed slash items. Each test writes its own notes into the synthetic
/// vault, opens one and writes `$KORE_SHOTS/v21-embeds-<tag>-<light|dark>.png`.
final class EmbedTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "" }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
    }

    private func write(_ name: String, _ text: String) {
        try? text.write(toFile: vault + "/" + name, atomically: true, encoding: .utf8)
    }

    private func start(with name: String, _ text: String) {
        write("Embed Target.md", "---\ntags: [demo]\n---\n# Embed Target\n\nThe intro of the target note, a few words to quote.\n\n## Decisions\n\nWe ship on Friday and keep the scope small. ^ship\n\n- First decision\n- Second decision\n\n## Open questions\n\nWho owns the rollout?\n")
        write(name, text)
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(1.2)
        open(name)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/v21-embeds-\(tag)-\(scheme).png"))
    }

    private func open(_ path: String) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        app.open(URL(string: "korenative://open?path=\(encoded)")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(2.0)
    }

    func testEmbeddedNotes() {
        start(with: "Embeds.md", "# Embeds\n\nWhole note:\n\n![[Embed Target]]\n\nOne heading:\n\n![[Embed Target#Decisions]]\n\nOne block:\n\n![[Embed Target#^ship]]\n\nMissing:\n\n![[Nowhere]]\n")
        shot("notes")
        // A heading or a block it can't find would say so instead.
        let cards = app.buttons.matching(identifier: "embed-card").matching(NSPredicate(format: "label == 'Embed Target' AND value == 'Embedded note'"))
        let card = cards.firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the embedded note is a card")
        XCTAssertEqual(cards.count, 3, "the note, its heading and its block")
        app.swipeUp()
        let missing = app.buttons.matching(identifier: "embed-card").matching(NSPredicate(format: "label == 'Nowhere' AND value CONTAINS 'match a note'")).firstMatch
        XCTAssertTrue(missing.waitForExistence(timeout: 5), "a missing note says so")
        app.swipeDown()
        p(1.0)
        // The finger lands on the page under the button, which takes no touches.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        let opened = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Who owns the rollout?'")).firstMatch
        XCTAssertTrue(opened.waitForExistence(timeout: 5), "a tap opens the note the card shows")
        shot("notes-opened")
    }

    /// Taps a card drawn in the text, where VoiceOver finds it, until it is gone.
    private func press(_ label: String) {
        let card = app.buttons[label].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "\(label) is a button")
        // The finger lands on the page under the button, which takes no touches.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "\(label) did it")
    }

    /// How many sampled pixels of `area` of the screen stand out from its left edge.
    private func inks(in area: CGRect) -> Int {
        guard let screen = app.screenshot().image.cgImage else { return 0 }
        let scale = CGFloat(screen.width) / app.frame.width
        guard let image = screen.cropping(to: area.applying(CGAffineTransform(scaleX: scale, y: scale))) else { return 0 }
        let width = image.width / 2, height = image.height / 2
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let ground = Int(pixels[height / 2 * width + 4])
        return pixels.count { abs(Int($0) - ground) > 60 }
    }

    /// Waits for `area` to show ink. A test does not always find the words of
    /// a web card, drawn or not: what is painted counts.
    private func isPainted(_ area: @autoclosure @escaping () -> CGRect) -> Bool {
        let painted = expectation(for: NSPredicate { _, _ in self.inks(in: area()) > 50 }, evaluatedWith: nil)
        return XCTWaiter().wait(for: [painted], timeout: 40) == .completed
    }

    func testDiagramsAndFrames() {
        start(with: "Diagrams.md", "# Diagrams\n\n```mermaid\ngraph TD\n  A[Idea] --> B{Worth it?}\n  B -->|yes| C[Build]\n  B -->|no| D[Drop]\n```\n\nAfter the diagram.\n\n```embed\n<div style=\"padding:16px;font-family:-apple-system\"><h3>Hello widget</h3><p>Raw HTML in a card.</p></div>\n```\n\n<iframe src=\"https://example.com\" title=\"Example\" height=\"240\"></iframe>\n\nThe end.\n")
        // Its last box, Drop, far down the page: a card with an error or nothing in it is a line high.
        let drawn = isPainted(CGRect(x: 145, y: 465, width: 90, height: 50))
        p(1.0)
        shot("diagrams")
        XCTAssertTrue(drawn, "the diagram is drawn")
        // The framed page's first: the HTML card grows when shown.
        press("Show Example")
        app.swipeUp()
        // The card under the HTML embed's row.
        let row = app.buttons["Show HTML embed"].firstMatch
        var card: CGRect { CGRect(x: row.frame.minX, y: row.frame.maxY + 24, width: row.frame.width, height: 200) }
        let loaded = isPainted(card)
        shot("frame-shown")
        XCTAssertTrue(loaded, "Show loads the page in its frame")
        XCTAssertLessThan(card.maxY, app.frame.maxY - 100, "and none of it is under the bar")
        press("Show HTML embed")
        XCTAssertTrue(app.staticTexts["Hello widget"].waitForExistence(timeout: 20), "Show draws the markup")
        p(1.0)
        shot("diagrams-shown")
    }

    /// Tauri's embedded-media.tsx: a private note's fences are lock rows, and
    /// a link whose page never answers is a compact row, never code.
    func testPrivateAndPendingEmbeds() {
        write("Pending link.md", "# Pending link\n\n```embed\nhttps://nowhere.invalid/some/page\n```\n\nThe end.\n")
        start(with: "Private embeds.md", "---\nprivate: true\n---\n# Private embeds\n\n```embed\n<div>secret widget</div>\n```\n\n```embed\nhttps://example.com/secret\n```\n\nThe end.\n")
        p(1.5)
        shot("private")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'secret widget'")).firstMatch.exists, "the private note is open")
        XCTAssertFalse(app.buttons.matching(identifier: "embed-card").firstMatch.exists, "a lock row has nothing to show")
        XCTAssertFalse(app.webViews.firstMatch.exists, "nothing of a private note is loaded")
        open("Pending link.md")
        p(2.0)
        shot("pending-link")
        let row = app.buttons.matching(identifier: "embed-card").matching(NSPredicate(format: "label CONTAINS 'nowhere.invalid' AND value == 'Link'")).firstMatch
        XCTAssertTrue(row.exists, "the dead link is a row that opens it")
    }

    func testVideoAndLinks() {
        start(with: "Videos.md", "# Videos\n\n![](https://www.youtube.com/watch?v=aircAruvnKk)<!-- {\"snapshot\":{\"kind\":\"youtube-video\",\"data\":{\"title\":\"A tour of the engine\",\"author_name\":\"Ada\"}}} -->\n\n```embed\nhttps://example.com\nlayout: compact\n```\n\n```math\n\\int_0^1 x^2 dx = \\frac{1}{3}\n```\n\nText below.\n")
        // Drawn, the formula is a short sign in the middle of its card. Its
        // source, which stands there when it cannot be read, starts further left.
        let drawn = isPainted(CGRect(x: 150, y: 575, width: 115, height: 55))
        shot("video")
        XCTAssertTrue(drawn, "the formula is drawn")
        XCTAssertLessThan(inks(in: CGRect(x: 40, y: 575, width: 100, height: 55)), 10, "as a formula, not as its source")
        // The video's card is the first thing under the title.
        pt(200, 260).tap()
        let player = app.descendants(matching: .any).matching(identifier: "inline-player").firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 5), "a tap plays the video in the note")
        shot("video-playing")
    }

    func testPagesZoomAndActions() {
        start(with: "Pages.md", "# Pages\n\n- Plain idea\n- Launch plan ^page-abc123\n  - Write the copy\n  - Ship it\n- Another idea\n  - child of another\n")
        shot("pages")
        pt(300, 285).press(forDuration: 0.02, thenDragTo: pt(150, 285), withVelocity: .slow, thenHoldForDuration: 0.1)
        p(1.0)
        shot("pages-selected")
        let more = app.buttons["block-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 4), "the bar ends with More")
        XCTAssertTrue(app.buttons["Ask AI"].firstMatch.exists, "Ask AI is in the bar")
        more.tap()
        let open = app.buttons["block-zoom"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 4), "More offers Open")
        XCTAssertEqual(open.label, "Open", "a page opens, a block zooms")
        open.tap()
        p(1.5)
        shot("pages-zoomed")
        let back = app.buttons["Back to Pages"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 3), "zooming shows the Back pill")
        back.tap()
        p(1.0)
        shot("pages-back")
    }

    /// The arrow after a page's title opens the page where it is, and the
    /// rest of its row full size; the note's file stays as it was, and the
    /// page is still open when the app comes back.
    func testAPageOpensWhereItIs() {
        let note = "# Pages\n\n- Plain idea\n- Launch plan ^page-abc123\n  - Write the copy\n  - Ship it\n    - On a Friday\n- Another idea\n\nAfter the list.\n"
        start(with: "Pages.md", note)
        let page = app.buttons.matching(identifier: "embed-card").matching(NSPredicate(format: "label == 'Launch plan'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the page is a card")
        XCTAssertTrue((page.value as? String ?? "").contains("Write the copy"), "it says what is in it")
        let closed = page.frame
        shot("page-shut")
        /// Just after the title's last word.
        func arrow() -> XCUICoordinate {
            let title = ("Launch plan" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 16, weight: .semibold)]).width
            return pt(page.frame.minX + 8 + 26 + title + 20, page.frame.minY + 22)
        }
        arrow().tap()
        p(1)
        shot("page-in-place")
        XCTAssertEqual(page.value as? String ?? "", "", "open, its lines say it")
        XCTAssertEqual(page.frame.minY, closed.minY, accuracy: 1, "its title stays where it was")
        XCTAssertFalse(app.buttons["Back to Pages"].firstMatch.exists, "the note is still all there")

        app.terminate()
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        open("Pages.md")
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertEqual(page.value as? String ?? "", "", "still open")

        pt(page.frame.maxX - 30, page.frame.minY + 22).tap()
        let back = app.buttons["Back to Pages"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 4), "the rest of the row opens it full size")
        p(1)
        shot("page-full")
        back.tap()
        p(1)
        arrow().tap()
        p(1)
        XCTAssertTrue((page.value as? String ?? "").contains("Write the copy"), "the arrow closes it")
        XCTAssertEqual(try? String(contentsOfFile: vault + "/Pages.md", encoding: .utf8), note, "never an edit")
    }

    func testSlashEmbeds() {
        start(with: "Slash.md", "# Slash\n\n")
        app.textViews.firstMatch.tapMiddle()
        p(0.8)
        app.typeText("/embed")
        p(1.2)
        shot("slash")
        XCTAssertTrue(app.buttons["Embed a link"].firstMatch.exists || app.staticTexts["Embed a link"].firstMatch.exists, "slash lists Embed a link")
    }
}
