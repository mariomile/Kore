import XCTest

/// Device feedback 2026-12-10 (bench/feedback/2026-12-10/
/// native-034-caret-clipped-empty-line.png): tapping the empty line under
/// a list drew the caret as a clipped dot at the far left. The caret there
/// must be a full body-height bar at the paragraph keyline. Debug builds
/// expose the gliding caret as `editor-caret`.
///
///     KORE_VAULT=<vault> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/CaretTests
final class CaretTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var scheme: String { env["KORE_SCHEME"] ?? "light" }
    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private var today: String {
        "\(vault)/daily/\(Date.now.localDay).md"
    }
    private func write(_ text: String) { try? text.write(toFile: today, atomically: true, encoding: .utf8) }

    /// The pager keeps the days beside today laid out: the caret on screen.
    private func caretOnScreen() -> CGRect? {
        let carets = app.otherElements.matching(identifier: "editor-caret").allElementsBoundByIndex.map(\.frame)
        let caret = carets.first { $0.minX >= 0 && $0.maxX <= app.frame.maxX }
        XCTAssertNotNil(caret, "the caret shows on today's page: \(carets)")
        return caret
    }

    /// Shoots the screen while the caret is lit, which it is half of each
    /// second, and returns the shot: a caret nobody can see fails here.
    @discardableResult
    private func shoot(_ name: String, caret: CGRect) -> XCUIScreenshot {
        var shot = XCUIScreen.main.screenshot()
        for _ in 0..<12 where !barShows(at: caret, in: shot) {
            p(0.13)
            shot = XCUIScreen.main.screenshot()
        }
        XCTAssertTrue(barShows(at: caret, in: shot), "\(name): the caret is drawn at \(caret)")
        if let dir = env["KORE_SHOTS"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/caret-\(name)-\(scheme).png"))
        }
        return shot
    }

    /// Whether a bar fills `rect`: it stands out from the page's margin near its
    /// top, in its middle and near its foot, where no letter reaches all three.
    private func barShows(at rect: CGRect, in shot: XCUIScreenshot) -> Bool {
        guard let image = shot.image.cgImage else { return false }
        let scale = CGFloat(image.width) / app.frame.width
        func colour(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            var pixel = [UInt8](repeating: 0, count: 4)
            guard let cut = image.cropping(to: CGRect(x: (x * scale).rounded(.down), y: (y * scale).rounded(.down), width: 1, height: 1)) else { return [] }
            CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(cut, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return pixel.prefix(3).map(Int.init)
        }
        let page = colour(4, rect.midY)
        return [0.15, 0.5, 0.85].allSatisfy { part in
            zip(colour(rect.midX, rect.minY + rect.height * part), page).contains { abs($0 - $1) > 40 }
        }
    }

    private func caretAfterTapping(below line: String, y: Double = 380) -> CGRect {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme, "-editor.smoothCaret", "YES"]
        app.launch()
        let meetings = app.staticTexts["Meetings"].firstMatch
        _ = meetings.waitForExistence(timeout: 10)
        p(1.5)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        // The line under the list's last item.
        origin.withOffset(CGVector(dx: 120, dy: y)).tap()
        p(1)
        guard let caret = caretOnScreen() else { return .zero }
        shoot(line, caret: caret)
        return caret
    }

    /// The note ends right after the list: the caret sits on the empty
    /// last line TextKit adds after the final newline.
    func testCaretOnTheEmptyLastLineUnderAList() {
        write("## Meetings\n- 10:00 Atlas review meeting\n- ggghh\n")
        let rect = caretAfterTapping(below: "end")
        XCTAssertGreaterThanOrEqual(rect.height, 17, "a full body-height caret, not a dot: \(rect)")
        XCTAssertEqual(rect.minX, 16, accuracy: 3, "at the paragraph keyline: \(rect)")
    }

    /// The empty last line after a task, a heading and a quote: plain
    /// text goes there, so the caret stands at the keyline at full height.
    func testCaretOnTheEmptyLastLineAfterOtherBlocks() {
        for (name, text) in [("task", "## Meetings\n- [ ] Call Ada\n"), ("heading", "## Meetings\n"), ("quote", "## Meetings\n> A thought\n")] {
            write(text)
            let rect = caretAfterTapping(below: name)
            XCTAssertGreaterThanOrEqual(rect.height, 17, "\(name): a full body-height caret: \(rect)")
            XCTAssertEqual(rect.minX, 16, accuracy: 3, "\(name): at the paragraph keyline: \(rect)")
            app.terminate()
        }
    }

    /// The note ends with a blank line after the list (the device case):
    /// a tap just under the last item.
    func testCaretOnATrailingBlankLineUnderAList() {
        write("## Meetings\n- 10:00 Atlas review meeting\n- ggghh\n\n")
        let rect = caretAfterTapping(below: "trailing", y: 365)
        XCTAssertGreaterThanOrEqual(rect.height, 17, "a full body-height caret, not a dot: \(rect)")
        XCTAssertEqual(rect.minX, 16, accuracy: 3, "at the paragraph keyline: \(rect)")
    }

    /// Mario's daily, 2026-12-22: from the empty line under a list back to its
    /// empty bullet. What is typed goes there, and no caret stays below.
    func testTypingGoesToTheEmptyBulletTapped() throws {
        write("- Water the plants on the balcony\n- \n\n")
        let below = caretAfterTapping(below: "under-empty-bullet", y: 420)
        // The bullet is one row up: the blank line between them is only a gap.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 120, dy: below.midY - 30)).tap()
        p(1)
        let caret = try XCTUnwrap(caretOnScreen())
        XCTAssertLessThan(caret.midY, below.minY, "the caret went up to the bullet")
        XCTAssertGreaterThan(caret.minX, 30, "beside the bullet, not at the keyline")
        for _ in 0..<4 {
            XCTAssertFalse(barShows(at: below, in: shoot("empty-bullet", caret: caret)), "a second caret stayed on the line below")
            p(0.3)
        }
        app.typeText("Lemons")
        p(2)
        let saved = try String(contentsOfFile: today, encoding: .utf8)
        XCTAssertTrue(saved.hasPrefix("- Water the plants on the balcony\n- Lemons"), "typed beside the bullet: \(saved.debugDescription)")
    }

    /// Opens a note shaped like an agent's log (properties, a title, prose)
    /// ending in `tail`, and taps it.
    private func openEpisode(ending tail: String) throws {
        let text = """
        ---
        type: episode
        agent: grok-bot
        started: 2026-12-16T08:32:41Z
        ---
        # Evening check

        Lights off, windows closed, heating down to eighteen. The report went to the usual folder; nobody was told.\(tail)
        """
        try text.write(toFile: vault + "/Episode.md", atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", scheme, "-editor.smoothCaret", "YES"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        app.open(URL(string: "korenative://open?path=Episode.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        p(2)
    }

    private var episode: String { (try? String(contentsOfFile: vault + "/Episode.md", encoding: .utf8)) ?? "" }

    /// Types where the caret stands and returns the note's file, which says where that was.
    private func typeHere() -> String {
        app.typeText("zq")
        for _ in 0..<20 where !episode.contains("zq") { p(0.25) }
        return episode
    }

    /// Throwaway: does the page hold different content, or does the drag move it less?
    func testProbeDragOnALongNote() throws {
        func page(_ tag: String) {
            guard let dir = env["KORE_SHOTS"] else { return }
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/probe-\(tag)-\(scheme).png"))
        }
        for round in 10..<24 {
            try openEpisode(ending: (1...400).map { "\n\nParagraph \($0): lights off, windows closed, heating down to eighteen, and the report went to the usual folder." }.joined())
            page("\(round)-a-open")
            at(200, 700).press(forDuration: 0.05, thenDragTo: at(200, 150), withVelocity: .default, thenHoldForDuration: 0.5)
            page("\(round)-b-dragged")
            p(2)
            page("\(round)-c-rest")
            app.terminate()
        }
        XCTFail("PROBE done")
    }

    /// A tap low on a long note brings its line just above the keyboard. The
    /// page went to the end of the note and back, and left the line under the
    /// bar at the top.
    func testATapInALongNoteKeepsItsPlace() throws {
        try openEpisode(ending: (1...400).map { "\n\nParagraph \($0): lights off, windows closed, heating down to eighteen, and the report went to the usual folder." }.joined())
        // The finger rests before it lifts: a fling can reach the note's end,
        // where a tap lands past the last line and nothing is left to bring up.
        at(200, 700).press(forDuration: 0.05, thenDragTo: at(200, 150), withVelocity: .default, thenHoldForDuration: 0.5)
        p(2)
        at(200, 640).tap()
        let caret = app.descendants(matching: .any)["editor-caret"].firstMatch
        XCTAssertTrue(caret.waitForExistence(timeout: 3), "no caret after the tap")
        // The simulator can have a hardware keyboard connected, and then the
        // on-screen one never comes up: wait a little, then check either way.
        let height = app.windows.firstMatch.frame.height
        for _ in 0..<8 where app.keyboards.firstMatch.frame.minY >= height { p(0.25) }
        p(1.2)
        let place = caret.frame, keyboard = app.keyboards.firstMatch.frame.minY
        shoot("long-note", caret: place)
        XCTAssertEqual(place.midX, 200, accuracy: 60, "beside the word under the finger: \(place)")
        let typed = typeHere()
        let paragraph = typed.components(separatedBy: "\n").first { $0.contains("zq") } ?? ""
        let number = Int(paragraph.dropFirst("Paragraph ".count).prefix { $0.isNumber }) ?? 0
        // The drag brought the ninth paragraph under the finger, or the eleventh.
        XCTAssertTrue((9...11).contains(number), "the caret is in the paragraph tapped: \(paragraph)")
        guard keyboard < height else {
            // A hardware keyboard: only the editing bar comes up, the tapped
            // line is already in view, and nothing may move it.
            XCTAssertEqual(place.midY, 640, accuracy: 30, "the line stays under the finger: \(place)")
            return
        }
        XCTAssertLessThan(place.maxY, keyboard - 40, "the line is above the keyboard and its bar: \(place)")
        XCTAssertGreaterThan(place.minY, keyboard - 160, "and no further up than it needs: \(place)")
    }

    /// A tap shows the caret once, where it stays. It drew first where the
    /// note was last left, then jumped under the finger. A second tap in the
    /// same spot, now that the note is being edited, finds the same place.
    func testATapPlacesTheCaretOnce() throws {
        for tail in ["", "\n\n"] {
            // Under the words: the note's end. The keyboard then covers the spot.
            _ = try openAndTap(at(200, 620), ending: tail)
            XCTAssertTrue(typeHere().contains("nobody was told.\(tail)zq"), "typed at the note's end:\n\(episode)")
            app.terminate()

            for (x, typed) in [(60.0, ["# Eveningzq check\n", "# zqEvening check\n"]), (330.0, ["# Evening checkzq\n"])] {
                let caret = try openAndTap(at(x, 145), ending: tail)
                XCTAssertLessThan(caret.frame.midY, 170, "the caret is on the title, tapped at \(x)")
                at(x, 145).tap()
                p(1)
                XCTAssertLessThan(caret.frame.midY, 170, "and again, at \(x)")
                let text = typeHere()
                XCTAssertTrue(typed.contains { text.contains($0) }, "typed in the title at \(x):\n\(text)")
                app.terminate()
            }

            // On a word, and past the end of the last line, which stops at 143.
            for (x, y, beside) in [(120.0, 388.0, 60.0...180.0), (300.0, 410.0, 135.0...151.0)] {
                let caret = try openAndTap(at(x, y), ending: tail)
                for tap in ["first", "second"] {
                    if tap == "second" { at(x, y).tap(); p(1) }
                    // The caret stands on the foot of its 26 pt line.
                    let place = caret.frame
                    XCTAssertTrue((place.maxY - 29 ... place.maxY + 3).contains(y), "the caret is on the line of the \(tap) tap at \(x), \(y): \(place)")
                    XCTAssertTrue(beside.contains(place.midX), "beside the words of the \(tap) tap at \(x), \(y): \(place)")
                }
                app.terminate()
            }
        }
    }

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Opens the note, taps it there and returns the caret, which stood in one place only.
    private func openAndTap(_ finger: XCUICoordinate, ending tail: String) throws -> XCUIElement {
        try openEpisode(ending: tail)
        finger.tap()
        let caret = app.descendants(matching: .any)["editor-caret"].firstMatch
        XCTAssertTrue(caret.waitForExistence(timeout: 3), "no caret after a tap at \(finger.screenPoint), ending \(tail.debugDescription)")
        p(1.2)
        XCTAssertFalse((caret.value as? String ?? ">").contains(">"), "places \(caret.value ?? "") the caret stood after a tap at \(finger.screenPoint), ending \(tail.debugDescription): now \(caret.frame)")
        p(0.6)
        return caret
    }
}
