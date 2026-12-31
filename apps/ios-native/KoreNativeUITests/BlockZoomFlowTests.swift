import XCTest

/// Zoom in on today's note, as long as a real one: every way in opens the
/// block, its words are on the page that opens, and the swipe back returns to
/// the same place on the same day. A tap on a bullet did nothing, and a hold on
/// a block longer than the screen brought no menu.
final class BlockZoomFlowTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    /// Where the dots of a bullet and of one nested in it are drawn, text at
    /// size 17: right under the first letter of what holds them.
    private let dots: [CGFloat] = [21.5, 47.5]
    /// Under the day's title: a letter of "Saturday" passes for a dot.
    private let textTop: CGFloat = 240

    /// Sixty topics with what is under them.
    private static let day = (1...60).map { n in
        """
        - Topic \(n) of the weekly review, long enough to wrap onto a second line of the page
          - Detail \(n), what was agreed and who does it
            - Leaf \(n)
          - [ ] Task \(n)

        """
    }.joined()

    private var today: String {
        let day = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now)
        return "\(vault)/daily/\(day).md"
    }
    /// Today's note as the other flows left it, nil when there was none.
    private var kept: String?

    override func setUp() {
        continueAfterFailure = false
        kept = try? String(contentsOfFile: today, encoding: .utf8)
    }

    /// The vault is every flow's: today goes back to what it was, the app
    /// closed first so that it saves nothing over it.
    override func tearDownWithError() throws {
        app.terminate()
        if let kept {
            try kept.write(toFile: today, atomically: true, encoding: .utf8)
        } else {
            try FileManager.default.removeItem(atPath: today)
        }
    }

    // MARK: The ways in

    func testATapOnABulletOpensItAndASwipeReturns() throws {
        try launch(Self.day)
        scrollDown()
        for (depth, dot) in dots.enumerated() {
            let before = page("tap-\(depth)-before")
            let y = try XCTUnwrap(before.dot(x: dot, from: 260, to: 560), "a bullet at depth \(depth) is on screen")
            pt(dot, y).tap()
            p(1)
            try expectZoomed("tap-\(depth)", crumb: depth == 0 ? nil : "Back to Topic", tapped: y)
            try swipeOut("tap-\(depth)", depth: depth, backTo: y)
        }
    }

    func testATapOnABulletOpensItWhileWriting() throws {
        try launch(Self.day)
        scrollDown()
        pt(220, 300).tap()
        p(1.5)
        let y = try XCTUnwrap(page("writing-before").dot(x: dots[1], from: 180, to: 420), "a nested bullet above the keyboard")
        pt(dots[1], y).tap()
        p(1.2)
        try expectZoomed("writing", crumb: "Back to Topic", tapped: y)
        try swipeOut("writing", depth: 1, backTo: y)
    }

    func testAHoldOnABlockLongerThanTheScreenOffersZoom() throws {
        try launch("- One long point\n" + (1...60).map { "  - Line \($0) under it\n" }.joined() + "- Another point\n")
        let y = try XCTUnwrap(page("hold-before").dot(x: dots[0], from: textTop, to: 600), "the long point's bullet")
        pt(120, y).press(forDuration: 1)
        let zoom = app.buttons["block-menu-Zoom"].firstMatch
        XCTAssertTrue(zoom.waitForExistence(timeout: 3), "a hold on a block that runs below the screen brings its menu")
        p(0.5)
        _ = page("hold-menu")
        zoom.tap()
        p(1.2)
        XCTAssertTrue(crumb.waitForExistence(timeout: 3), "Zoom opens it")
        XCTAssertNotNil(page("hold").dot(x: dots[1], from: textTop, to: 400), "with its lines")
    }

    func testMoreUnderASelectedBlockOffersZoom() throws {
        try launch(Self.day)
        scrollDown()
        pt(220, 300).tap()
        p(1.5)
        let y = try XCTUnwrap(page("more-before").dot(x: dots[1], from: 180, to: 420), "a nested bullet above the keyboard")
        pt(300, y).press(forDuration: 0.02, thenDragTo: pt(150, y), withVelocity: .slow, thenHoldForDuration: 0.1)
        let more = app.buttons["block-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 4), "the swipe selects the block")
        more.tap()
        let zoom = app.buttons["block-zoom"].firstMatch
        XCTAssertTrue(zoom.waitForExistence(timeout: 4), "More offers Zoom")
        p(0.6)
        zoom.tap()
        p(1.2)
        try expectZoomed("more", crumb: "Back to Topic")
    }

    /// Throwaway: does a swipe that starts by the caret move it instead of selecting the block?
    func testProbeSwipeByTheCaret() throws {
        for (n, start) in [300, 370, 300, 370, 330, 230].enumerated() {
            try launch(Self.day)
            scrollDown()
            pt(220, 300).tap()
            p(1.5)
            let y = try XCTUnwrap(page("probe\(n)-writing").dot(x: dots[1], from: 215, to: 420), "a nested bullet")
            // The end of the block above, one line over the swipe.
            pt(330, y - 34).tap()
            p(1)
            _ = page("probe\(n)-\(start)-before")
            pt(CGFloat(start), y).press(forDuration: 0.02, thenDragTo: pt(CGFloat(start) - 150, y), withVelocity: .slow, thenHoldForDuration: 0.1)
            let selected = app.buttons["block-more"].firstMatch.waitForExistence(timeout: 4)
            _ = page("probe\(n)-\(start)-after")
            print("PROBE swipe from \(start) at y \(y): selected \(selected)")
            app.terminate()
        }
        try launch(Self.day)
        scrollDown()
        pt(220, 300).tap()
        p(1.5)
        let y = try XCTUnwrap(page("probe-gap").dot(x: dots[1], from: 215, to: 420), "a nested bullet")
        for down in [4, 8, 10, 12, 14, 16, 18] {
            pt(220, y - 34 + CGFloat(down)).tap()
            p(1)
            _ = page("probe-gap-\(down)")
        }
        XCTFail("PROBE done")
    }

    func testAFoldedBulletOpensWithItsLines() throws {
        try launch("+ A folded point\n  - The line under it\n- Later point\n")
        let before = page("folded-before")
        let y = try XCTUnwrap(before.dot(x: dots[0], from: textTop, to: 600), "the folded point's dot")
        XCTAssertNil(before.dot(x: dots[1], from: y, to: y + 80), "its line is folded away")
        pt(dots[0], y).tap()
        p(1)
        XCTAssertTrue(crumb.waitForExistence(timeout: 3), "a tap on its dot opens it")
        XCTAssertNotNil(page("folded").dot(x: dots[1], from: textTop, to: 400), "its page shows the line under it")
    }

    // MARK: Steps

    private var crumb: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to '")).firstMatch
    }

    /// The crumb is up, the block's words are under it, the rest of the day is
    /// away and so is the keyboard.
    private func expectZoomed(_ name: String, crumb label: String?, tapped y: CGFloat? = nil) throws {
        let opened = crumb.waitForExistence(timeout: 3)
        // Taken first: what a tap that opened nothing did instead.
        let shot = page(name)
        XCTAssertTrue(opened, "\(name): the path shows, the block is its own page\(y.map { ", tapped at y \($0)" } ?? "")")
        if let label {
            let above = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
            XCTAssertTrue(above.exists, "\(name): the topic is on the path")
        }
        XCTAssertNotNil(shot.ink(x: 42...200, from: crumb.frame.maxY + 4, to: 420), "\(name): its words show, not a blank page")
        XCTAssertNil(shot.dot(x: dots[0], from: 480, to: 640), "\(name): the other topics are away")
        XCTAssertFalse(app.keyboards.firstMatch.exists && app.keyboards.firstMatch.frame.minY < app.frame.maxY, "\(name): the keyboard is down")
    }

    /// A swipe for each level, and the bullet tapped is at `y` again.
    private func swipeOut(_ name: String, depth: Int, backTo y: CGFloat) throws {
        for _ in 0...depth { swipeBack() }
        XCTAssertTrue(crumb.waitForNonExistence(timeout: 3), "\(name): back on the whole note")
        let back = try XCTUnwrap(page("\(name)-after").dot(x: dots[depth], from: y - 12, to: y + 12), "\(name): the same place on the same day")
        XCTAssertEqual(back, y, accuracy: 3, name)
    }

    private func launch(_ text: String) throws {
        try text.write(toFile: today, atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15))
        p(2)
    }

    /// Well down the day, with no fling.
    private func scrollDown() {
        for _ in 0..<4 {
            pt(340, 640).press(forDuration: 0.05, thenDragTo: pt(340, 180), withVelocity: .default, thenHoldForDuration: 0.2)
        }
        p(1)
    }

    private func swipeBack() {
        pt(60, 600).press(forDuration: 0.02, thenDragTo: pt(320, 600), withVelocity: .fast, thenHoldForDuration: 0)
        p(1)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func page(_ name: String) -> ScreenInk {
        let shot = XCUIScreen.main.screenshot()
        if let dir = env["KORE_SHOTS"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/block-zoom-\(name)-\(scheme).png"))
        }
        return ScreenInk(shot.image)
    }
}

/// What a screenshot has drawn over the page's own colour, in points.
private struct ScreenInk {
    private var pixels: [UInt8] = []
    private var width = 0, height = 0
    private var scale: CGFloat = 1

    init(_ image: UIImage) {
        guard let picture = image.cgImage else { return }
        (width, height, scale) = (picture.width, picture.height, image.scale)
        pixels = [UInt8](repeating: 0, count: width * height)
        CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
            .draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Whether the pixel differs from the page beside it, in the left margin,
    /// by more than a folded bullet's soft ring does.
    private func isInk(_ x: Int, _ row: Int) -> Bool {
        abs(Int(pixels[row * width + x]) - Int(pixels[row * width + Int(4 * scale)])) > 60
    }

    private func rows(_ from: CGFloat, _ to: CGFloat) -> Range<Int> {
        let first = min(max(0, Int(from * scale)), height)
        return first..<max(first, min(height, Int(to * scale)))
    }

    /// The middle of the first bullet's dot down the column at `x`: 3 to 8 pt
    /// of ink with clear page 4 to 8 pt to either side, all the way down. A
    /// stroke of a "w" has that beside its middle alone.
    func dot(x: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat? {
        let column = Int(x * scale), aside = Int(4 * scale)...Int(8 * scale)
        var run = 0
        for row in rows(from, to) {
            if isInk(column, row) { run += 1; continue }
            defer { run = 0 }
            guard (3...8).contains(CGFloat(run) / scale) else { continue }
            let isAlone = !(row - run..<row).contains { beside in aside.contains { isInk(column - $0, beside) || isInk(column + $0, beside) } }
            if isAlone { return CGFloat(row - run / 2) / scale }
        }
        return nil
    }

    /// The first row with ink between the two edges of `x`.
    func ink(x: ClosedRange<CGFloat>, from: CGFloat, to: CGFloat) -> CGFloat? {
        let columns = Int(x.lowerBound * scale)...Int(x.upperBound * scale)
        return rows(from, to).first { row in columns.contains { isInk($0, row) } }.map { CGFloat($0) / scale }
    }
}
