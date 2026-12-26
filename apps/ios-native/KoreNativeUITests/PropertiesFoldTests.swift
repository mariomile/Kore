import XCTest

/// Tauri's phone folds a typed note's properties (note-field-summary.tsx,
/// pair 03-note-typed): one line of pills and a chevron that opens the
/// full panel. Run on bench/make-types-vault.py's vault (Atlas is a project).
///
///     KORE_VAULT=<vault> KORE_SHOTS=<dir> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/PropertiesFoldTests
final class PropertiesFoldTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ tag: String) {
        guard let dir = env["KORE_SHOTS"] else { return }
        let scheme = env["KORE_SCHEME"] ?? "light"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(scheme).png"))
    }

    func testPropertiesStartFoldedAndOpen() {
        app.open(URL(string: "korenative://open?path=Active/Projects/Atlas/Atlas.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }

        let summary = app.buttons["properties-summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 6), "a typed note opens with its properties folded")
        XCTAssertTrue((summary.value as? String ?? "").contains("Project"), "the folded line names the type")
        XCTAssertFalse(app.buttons["add-property"].exists, "the panel stays closed")
        p(0.6)
        shot("v313-properties-folded")

        summary.tap()
        XCTAssertTrue(app.buttons["add-property"].firstMatch.waitForExistence(timeout: 3), "the chevron opens the panel")
        XCTAssertFalse(app.buttons["properties-summary"].exists)
        p(0.6)
        shot("v313-properties-open")

        // The title's own chevron, just after its last word (Mario, 15 Dec):
        // it folds the properties and leaves the note's text where it is.
        // Drawn in the text, so it is tapped where it draws: the title is the
        // line above the type pills.
        let page = app.textViews.firstMatch.frame
        let words = ("Atlas" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 28, weight: .semibold)]).width
        let pills = app.buttons["Add a type or a tag"].firstMatch.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: page.minX + 16 + words + 20, dy: pills.minY - 22)).tap()
        XCTAssertTrue(app.buttons["properties-summary"].firstMatch.waitForExistence(timeout: 3), "the panel folds back")
        XCTAssertFalse(app.buttons["add-property"].exists)
        XCTAssertTrue((app.textViews.firstMatch.value as? String ?? "").contains("A new onboarding"), "the text stays")
        p(0.6)
        shot("v323-title-chevron-folded")
    }

    /// The properties open and close from the title's chevron, and the title,
    /// the file's own name, stays, under a cover and an icon too: screenshots
    /// all along the way.
    func testTheTitleStaysStillWhileThePropertiesFold() throws {
        let vault = (env["KORE_VAULT"] ?? "/nonexistent") + "-title"
        try? FileManager.default.removeItem(atPath: vault)
        try FileManager.default.createDirectory(atPath: vault, withIntermediateDirectories: true)
        let sea = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        try sea.pngData()?.write(to: URL(fileURLWithPath: vault + "/sea.png"))
        for (note, look) in [("Harbour plan", ""), ("Harbour card", "icon: 🌊\ncover: sea.png\n")] {
            try "---\n\(look)status: active\ndue: 2031-03-04\narea: Harbour\nowner: Lina\n---\nWords under the properties.\n"
                .write(toFile: vault + "/\(note).md", atomically: true, encoding: .utf8)
        }
        for note in ["Harbour plan", "Harbour card"] {
            let tag = "title-still-\(note.suffix(4))"
            app.terminate()
            app.launchArguments[1] = vault
            app.launch()
            _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
            app.open(URL(string: "korenative://open?path=\(note.replacingOccurrences(of: " ", with: "%20")).md")!)
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap() }

            let title = app.staticTexts["note-inline-title"].firstMatch, chevron = app.buttons["properties-title-fold"].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 6), "\(note): the title is the file's name")
            XCTAssertEqual(chevron.label, "Hide properties", "\(note): they start open")
            p(1)
            shot("\(tag)-open")
            // Then once more while writing, where the note is short enough to keep its title over the keyboard.
            for (step, turns) in note == "Harbour plan" ? [("reading", 6), ("writing", 2)] : [("reading", 6)] {
                if step == "writing" {
                    // The text's first line, just under the properties.
                    let foot = app.buttons["add-property"].firstMatch.frame.maxY
                    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 120, dy: foot + 16)).tap()
                    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard is up")
                    p(1)
                }
                let place = title.frame, rest = try pixels(in: place)
                XCTAssertGreaterThan(Set(rest).count, 8, "\(note): the title shows")
                for turn in 1...turns {
                    chevron.tap()
                    for frame in 1...4 {
                        let moved = zip(try pixels(in: place), rest).count { abs(Int($0) - Int($1)) > 40 }
                        XCTAssertLessThan(moved, rest.count / 200, "\(note), \(step), tap \(turn), frame \(frame): the title is as it was")
                        if frame == 1, turn <= 2 { shot("\(tag)-\(step)-moving-\(turn)") }
                    }
                    p(0.8)
                    if turn == 1 { shot("\(tag)-\(step)-closed") }
                }
                XCTAssertEqual(title.frame, place, "\(note), \(step)")
            }
        }
    }

    /// What the screen shows in `area`, as bytes.
    private func pixels(in area: CGRect) throws -> [UInt8] {
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage), scale = CGFloat(image.width) / app.frame.width
        let cut = try XCTUnwrap(image.cropping(to: area.applying(CGAffineTransform(scaleX: scale, y: scale)).integral))
        var bytes = [UInt8](repeating: 0, count: cut.width * cut.height)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        return bytes
    }

    /// A value wider than the screen is cut short in its row: the icons keep
    /// the title's edge and nothing runs off the right.
    func testWideValuesStayOnThePage() throws {
        let vault = (env["KORE_VAULT"] ?? "/nonexistent") + "-wide"
        try? FileManager.default.removeItem(atPath: vault)
        try FileManager.default.createDirectory(atPath: vault + "/tags", withIntermediateDirectories: true)
        let fields = """
        agent: grok-bot
        date: 2026-12-16
        started: 2026-12-16T08:32:41Z
        ended: 2026-12-16T08:33:02Z
        duration_min: 0
        by: user
        touched: "[[Home Plan]]"
        description: \(String(repeating: "A long account of what the agent did. ", count: 8))
        runs: ["2026-12-16T08:32:41Z grok-bot append_to_note Notes/Home/Home Plan.md with three new lines", short, second]
        """
        try "---\ntype: episode\n\(fields)\n---\n# Loose\n\nText.\n".write(toFile: vault + "/Loose.md", atomically: true, encoding: .utf8)
        try "---\ntags: [episode]\n\(fields)\n---\n# Typed\n\nText.\n".write(toFile: vault + "/Typed.md", atomically: true, encoding: .utf8)
        try "---\nkore: tag\nproperties:\n  - name: Runs\n    key: runs\n    type: multiselect\n---\n# Episode\n".write(toFile: vault + "/tags/episode.md", atomically: true, encoding: .utf8)

        continueAfterFailure = true
        for note in ["Loose", "Typed"] {
            app.terminate()
            app.launchArguments[1] = vault
            app.launch()
            _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
            app.open(URL(string: "korenative://open?path=\(note).md")!)
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
            if allow.waitForExistence(timeout: 2) { allow.tap() }
            let summary = app.buttons["properties-summary"].firstMatch
            if note == "Typed" {
                XCTAssertTrue(summary.waitForExistence(timeout: 6))
                shot("v325-properties-wide-folded")
                summary.tap()
            }
            let runs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'runs, '")).firstMatch
            XCTAssertTrue(runs.waitForExistence(timeout: 6), note)
            if note == "Typed" { app.buttons.matching(NSPredicate(format: "label ENDSWITH 'not in Episode'")).firstMatch.tap() }
            p(0.6)
            shot("v325-properties-wide-\(note.lowercased())")
            let screen = app.frame
            for row in app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'runs' OR label BEGINSWITH 'description' OR label BEGINSWITH 'agent'")).allElementsBoundByIndex {
                XCTAssertGreaterThanOrEqual(row.frame.minX, 16, "\(note): \(row.label.prefix(30))")
                XCTAssertLessThanOrEqual(row.frame.maxX, screen.maxX - 16, "\(note): \(row.label.prefix(30))")
            }
        }
    }
}
