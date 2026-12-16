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

    private func write(_ text: String) {
        let day = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now)
        try? text.write(toFile: "\(vault)/daily/\(day).md", atomically: true, encoding: .utf8)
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
        // The pager keeps the days beside today laid out: the caret on screen.
        let carets = app.otherElements.matching(identifier: "editor-caret").allElementsBoundByIndex
        let screen = app.frame
        let caret = carets.first { $0.frame.minX >= 0 && $0.frame.maxX <= screen.maxX }
        XCTAssertNotNil(caret, "the caret shows on today's page: \(carets.map(\.frame))")
        if let dir = env["KORE_SHOTS"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/caret-\(line)-\(scheme).png"))
        }
        return caret?.frame ?? .zero
    }

    /// The note ends right after the list: the caret sits on the empty
    /// last line TextKit adds after the final newline.
    func testCaretOnTheEmptyLastLineUnderAList() {
        write("## Meetings\n- 10:00 Analisi POC Operator\n- ggghh\n")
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
        write("## Meetings\n- 10:00 Analisi POC Operator\n- ggghh\n\n")
        let rect = caretAfterTapping(below: "trailing", y: 345)
        XCTAssertGreaterThanOrEqual(rect.height, 17, "a full body-height caret, not a dot: \(rect)")
        XCTAssertEqual(rect.minX, 16, accuracy: 3, "at the paragraph keyline: \(rect)")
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

    /// A tap shows the caret once, where it stays. It drew first where the
    /// note was last left, then jumped under the finger.
    func testATapPlacesTheCaretOnce() throws {
        for tail in ["", "\n\n"] {
            for (x, y) in [(200.0, 620.0), (60.0, 145.0), (330.0, 145.0), (120.0, 388.0), (300.0, 410.0)] {
                try openEpisode(ending: tail)
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
                let caret = app.descendants(matching: .any)["editor-caret"].firstMatch
                XCTAssertTrue(caret.waitForExistence(timeout: 3), "no caret after a tap at \(x), \(y), ending \(tail.debugDescription)")
                p(1.2)
                let place = caret.frame
                let title = y == 145
                XCTAssertEqual(title, place.midY < 170, "the caret is on the line tapped, at \(x), \(y): \(place)")
                XCTAssertFalse((caret.value as? String ?? ">").contains(">"), "places \(caret.value ?? "") the caret stood after a tap at \(x), \(y), ending \(tail.debugDescription): now \(caret.frame)")
                // Again in the same spot, now that it is being edited: it stays.
                p(0.6)
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
                p(1)
                if !title, y < 600 || tail.isEmpty { XCTAssertEqual(caret.frame.minY, place.minY, accuracy: 1, "a second tap at \(x), \(y)") }
                if title { XCTAssertLessThan(caret.frame.midY, 170, "a second tap on the title, at \(x): \(caret.frame)") }
                app.terminate()
            }
        }
    }

    func testTraceLongDay() throws {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(2)
        func save(_ n: String) { if let dir = env["KORE_SHOTS"] { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/long-\(n).png")) } }
        save("top")
        for _ in 0..<14 { app.swipeUp(velocity: .fast) }
        p(1.5)
        save("end")
        app.swipeDown(); p(0.5); app.swipeUp(); p(1); save("end2")
        app.terminate()
    }

    func testTracePostDay() throws {
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-appearance.theme", scheme]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        p(2)
        func save(_ n: String) { if let dir = env["KORE_SHOTS"] { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/post-\(n).png")) } }
        save("top")
        for _ in 0..<3 { app.swipeUp(velocity: .fast) }
        p(1); save("end")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 90, dy: 148)).tap(); p(1.5); save("long-top")
        for _ in 0..<60 { app.swipeUp(velocity: .fast) }
        p(1); save("long-end")
        app.terminate()
    }
}
