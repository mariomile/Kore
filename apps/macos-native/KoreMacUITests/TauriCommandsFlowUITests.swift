import XCTest

/// The commands and settings Tauri had and the Mac took over last
/// (scripts/tauri-retirement), on the real app: panes by ⌥⌘ and an arrow,
/// the audio memo, Summarize note with AI, Toggle theme, Show logs, saved
/// searches, and the Flat look. CI seeds the "… flow" notes
/// (macos-native-proto.yml).
final class TauriCommandsFlowUITests: KoreFlowTestCase {
    private func search(_ app: XCUIApplication) -> XCUIElement {
        menu(app, "Quick Open…")
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Quick Open shows")
        field.click()
        return field
    }

    private func words(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", words, words)).firstMatch
    }

    private func editor(_ app: XCUIApplication, holding words: String) -> XCUIElement {
        app.textViews.matching(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
    }

    private func tabLabel(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(identifier: "tab.item").firstMatch.label
    }

    // MARK: Panes

    /// ⌥⌘← and ⌥⌘→ move between the panes of a split, and what is typed
    /// next goes where the focus went.
    func testArrowsMoveBetweenPanesAndTypingFollows() {
        let app = launch(["-kore.mac.sidebarTabs", "NO"])
        quickOpen(app, "Pane flow left")
        XCTAssertTrue(editor(app, holding: "Left body.").waitForExistence(timeout: 15), "the left note opens")
        menu(app, "Split Right")
        quickOpen(app, "Pane flow right")
        XCTAssertTrue(editor(app, holding: "Right body.").waitForExistence(timeout: 15), "the right note opens beside it")

        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        sleep(1)
        app.typeText("alphakeys ")
        XCTAssertTrue(editor(app, holding: "alphakeys").waitForExistence(timeout: 10), "typing goes on after the move")
        XCTAssertTrue((editor(app, holding: "alphakeys").value as? String ?? "").contains("Left body."), "in the left pane")
        shot(app, "panes-left")

        app.typeKey(.rightArrow, modifierFlags: [.command, .option])
        sleep(1)
        app.typeText("betakeys ")
        XCTAssertTrue(editor(app, holding: "betakeys").waitForExistence(timeout: 10), "typing follows the focus back")
        XCTAssertTrue((editor(app, holding: "betakeys").value as? String ?? "").contains("Right body."), "in the right pane")

        menu(app, "Focus Pane on the Left")
        sleep(1)
        app.typeText("gammakeys ")
        XCTAssertTrue(editor(app, holding: "gammakeys").waitForExistence(timeout: 10), "the menu moves it too")
        XCTAssertTrue((editor(app, holding: "gammakeys").value as? String ?? "").contains("Left body."), "to the left pane")
    }

    /// Text typed before a note's `# ` makes that line plain text, and the
    /// file's name shows as the title above it: the text moves down for it.
    func testTheTextMakesRoomForTheTitleThatComesBack() throws {
        let app = launch(["-kore.mac.theme", "light"])
        quickOpen(app, "Heading flow")
        let text = editor(app, holding: "Heading body.")
        XCTAssertTrue(text.waitForExistence(timeout: 15), "the note opens")
        text.click()
        app.typeKey(.upArrow, modifierFlags: [.command])
        app.typeText("titlekeys ")
        let title = text.descendants(matching: .staticText).matching(NSPredicate(format: "value == 'Heading flow' OR label == 'Heading flow'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the file's name is the title now")
        sleep(1)
        shot(app, "title-over-text")
        // Only the title's own ink: the strip just above it is the bare page.
        let window = app.windows.firstMatch, frame = title.frame
        print("[e2e] title \(frame) in \(window.frame)")
        let image = try XCTUnwrap(window.screenshot().image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let scale = CGFloat(image.width) / window.frame.width
        let strip = CGRect(x: (frame.minX - window.frame.minX) * scale, y: (frame.minY - 12 - window.frame.minY) * scale, width: 100 * scale, height: 10 * scale)
        XCTAssertGreaterThan(try brightness(try XCTUnwrap(image.cropping(to: strip))), 0.99, "no line of text runs into the title")
    }

    /// The same keys go on stepping the day where no pane lies that way.
    func testArrowsStepTheDayWhereThereIsNoPane() {
        let app = launch(["-kore.mac.sidebarTabs", "NO"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "today shows")
        menu(app, "Split Right")
        sleep(1)
        XCTAssertEqual(tabLabel(app), "Daily notes · New pane")
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        sleep(1)
        XCTAssertEqual(tabLabel(app), "Daily notes · New pane", "the first press only moves to the daily")
        app.typeKey(.leftArrow, modifierFlags: [.command, .option])
        sleep(1)
        print("[e2e] tab after a day back in a split: \(tabLabel(app))")
        XCTAssertFalse(tabLabel(app).hasPrefix("Daily notes"), "the second goes to the day before")
        XCTAssertTrue(tabLabel(app).hasSuffix("New pane"), "the other pane stays")
    }

    // MARK: Commands

    func testTheAudioMemoStartsAndStopsFromTheMenuAndThePalette() {
        let app = launch(["-KoreDemoMic", "YES"])
        menu(app, "Record Audio Memo")
        let stop = app.buttons["Stop and save"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the recording panel opens")
        shot(app, "memo-recording")
        menu(app, "Stop and Save Audio Memo")
        XCTAssertTrue(stop.waitForNonExistence(timeout: 10), "the same command stops it")
        quickOpen(app, ">Record audio memo")
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "the palette starts one too")
        menu(app, "Stop and Save Audio Memo")
    }

    func testSummarizeDraftsTheAskAndLeavesAPrivateNoteAlone() {
        let app = launch()
        quickOpen(app, "Private summary flow")
        XCTAssertTrue(editor(app, holding: "Kept here.").waitForExistence(timeout: 15), "the private note opens")
        quickOpen(app, ">Summarize note")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'This note is private' OR label BEGINSWITH 'This note is private'"))
            .firstMatch.waitForExistence(timeout: 5)
            || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'This note is private'")).firstMatch.exists,
                      "a private note says why nothing happens")
        XCTAssertFalse(element(app, "chat.composer").exists, "and no chat opens")

        quickOpen(app, "Pane flow right")
        XCTAssertTrue(editor(app, holding: "Right body.").waitForExistence(timeout: 15), "the note opens")
        quickOpen(app, ">Summarize note")
        let composer = element(app, "chat.composer")
        XCTAssertTrue(composer.waitForExistence(timeout: 15), "the chat opens")
        sleep(1)
        shot(app, "summarize-draft")
        XCTAssertEqual(composer.value as? String, "Summarize [[Pane flow right]]", "the ask waits in the composer")
    }

    /// On the continuous daily page the day being written is the one named.
    func testSummarizeNamesTheDayTheCaretIsInOnTheContinuousPage() throws {
        let app = launch(["-kore.mac.dailyLayout", "stream"])
        let first = app.textViews.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), "the days show")
        sleep(2)
        let days = app.textViews.allElementsBoundByIndex.filter { $0.isHittable }
        try XCTSkipIf(days.count < 2, "only one day fits this window")
        days[1].click()
        app.typeText("streamkeys ")
        sleep(1)
        quickOpen(app, ">Summarize note")
        let composer = element(app, "chat.composer")
        XCTAssertTrue(composer.waitForExistence(timeout: 15), "the chat opens")
        sleep(1)
        let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let ask = composer.value as? String ?? ""
        print("[e2e] stream ask: \(ask)")
        XCTAssertTrue(ask.hasPrefix("Summarize [["), "the ask names a day")
        XCTAssertFalse(ask.contains(today), "the one written in, not today")
    }

    func testToggleThemeSwitchesLightAndDark() throws {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        let before = try brightness(app)
        let close = app.windows.firstMatch.buttons[XCUIIdentifierCloseWindow].firstMatch
        let lights = close.frame
        menu(app, "Toggle Theme")
        sleep(2)
        let after = try brightness(app)
        shot(app, "theme-toggled")
        XCTAssertEqual(close.frame.midY, lights.midY, accuracy: 1, "the window's buttons stay on the bar's line")
        quickOpen(app, ">Toggle theme")
        sleep(2)
        let back = try brightness(app)
        print("[e2e] brightness \(before) → \(after) → \(back)")
        XCTAssertGreaterThan(abs(before - after), 0.4, "light and dark swap")
        XCTAssertLessThan(abs(before - back), 0.1, "and swap back from the palette")
    }

    func testShowLogsOpensTheFolderWithTodaysFile() throws {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Show Logs")
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        XCTAssertTrue(finder.wait(for: .runningForeground, timeout: 15), "Finder comes forward")
        // The person's home, not the test runner's own container.
        let home = String(cString: try XCTUnwrap(getpwuid(getuid())).pointee.pw_dir)
        let folder = URL(fileURLWithPath: home).appendingPathComponent("Library/Logs/app.kore.native.mac")
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let text = try String(contentsOf: folder.appendingPathComponent("kore.\(day).log"), encoding: .utf8)
        XCTAssertTrue(text.contains("[kore-mac] start "), "today's file holds this launch")
        app.activate()
    }

    /// TEMPORARY: what a palette row and a sidebar row hear under the pointer.
    func testPointerProbe() throws {
        let app = launch()
        for name in ["Archive", "People"] {
            let row = app.buttons[name].firstMatch
            print("[e2e] probe \(name) \(row.exists)")
            if row.exists { rest(on: row); sleep(1); shot(app, "probe-sidebar-\(name)") }
        }
        _ = search(app)
        sleep(1)
        for name in ["Project Atlas", "Recipes"] {
            let row = words(app, name)
            print("[e2e] probe \(name) \(row.exists)")
            if row.exists { rest(on: row); sleep(1); shot(app, "probe-palette-\(name)") }
        }
        let folder = URL(fileURLWithPath: String(cString: try XCTUnwrap(getpwuid(getuid())).pointee.pw_dir)).appendingPathComponent("Library/Logs/app.kore.native.mac")
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let text = try String(contentsOf: folder.appendingPathComponent("kore.\(day).log"), encoding: .utf8)
        for line in text.split(separator: "\n").filter({ $0.contains("pointer") }).suffix(160) { print("[e2e] \(line)") }
    }

    func testASearchIsSavedRecalledAndRemoved() {
        let app = launch()
        var field = search(app)
        field.typeText("is:daily")
        let save = words(app, "Save search “is:daily”")
        // Under the notes it finds, which come a moment later and push it down.
        sleep(2)
        // XCUITest calls a row hittable also where the panel's foot cuts it off.
        let list = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
        let foot = words(app, "Navigate").frame.minY
        for _ in 0..<20 where !(save.exists && save.frame.maxY < foot) { list.scroll(byDeltaX: 0, deltaY: -200); usleep(200_000) }
        XCTAssertTrue(save.waitForExistence(timeout: 10), "a filtered search offers to be saved")
        sleep(1)
        print("[e2e] save row \(save.frame) in \(app.windows.firstMatch.frame)")
        save.click()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5), "saved once, it is not offered again")
        XCTAssertEqual(field.value as? String, "is:daily", "the search stays open on it")
        app.typeKey(.escape, modifierFlags: [])

        field = search(app)
        XCTAssertTrue(words(app, "Saved searches").waitForExistence(timeout: 10), "the empty palette lists it")
        shot(app, "saved-searches")
        words(app, "is:daily").click()
        XCTAssertEqual(field.value as? String, "is:daily", "picking it types it")
        app.typeKey(.escape, modifierFlags: [])

        field = search(app)
        rest(on: words(app, "is:daily"))
        app.buttons["Remove saved search “is:daily”"].firstMatch.click()
        XCTAssertTrue(words(app, "Saved searches").waitForNonExistence(timeout: 5), "its × removes it")
        app.typeKey(.escape, modifierFlags: [])
        rest(on: words(app, "Archive"))
        shot(app, "sidebar-row-hover")
    }

    // MARK: Flat

    /// Flat: the page runs to the window's edge; Default keeps its gutter.
    func testFlatRunsThePageToTheWindowsEdge() {
        for look in ["default", "flat"] {
            for theme in ["light", "dark"] {
                let app = launch(["-kore.mac.look", look, "-kore.mac.theme", theme, "-kore.mac.sidebarTabs", "NO"])
                let page = app.scrollViews["page.scroll"].firstMatch
                XCTAssertTrue(page.waitForExistence(timeout: 30), "the day's page shows")
                sleep(1)
                let gap = app.windows.firstMatch.frame.maxX - page.frame.maxX
                print("[e2e] \(look) \(theme) gap \(gap)")
                if look == "flat" { XCTAssertLessThan(gap, 2) } else { XCTAssertGreaterThan(gap, 6) }
                menu(app, "New Tab")
                quickOpen(app, "Pane flow left")
                sleep(1)
                shot(app, "look-\(look)-\(theme)")
                app.terminate()
            }
        }
    }

    func testFlatIsPickedInAppearance() {
        let app = launch(["-kore.mac.sidebarTabs", "NO"])
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Settings…")
        let pane = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Appearance' OR value == 'Appearance'")).firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 10), "Settings lists Appearance")
        pane.click()
        let flat = app.buttons["Flat"].firstMatch
        XCTAssertTrue(flat.waitForExistence(timeout: 10), "Theme offers Flat")
        flat.click()
        XCTAssertTrue(flat.isSelected, "Flat is the one chosen")
        sleep(1)
        shot(app, "settings-flat")
        app.buttons["Liquid Glass"].firstMatch.click()
        XCTAssertTrue(words(app, "Glass intensity").waitForExistence(timeout: 5), "glass has its intensity")
        app.buttons["Strong"].firstMatch.click()
        XCTAssertTrue(app.buttons["Strong"].firstMatch.isSelected, "Strong is the one chosen")
        sleep(1)
        shot(app, "settings-glass")
        app.buttons["Regular"].firstMatch.click()
        app.buttons["Default"].firstMatch.click()
        XCTAssertFalse(flat.isSelected)
    }

    /// The window's mean brightness, 0 black to 1 white.
    private func brightness(_ app: XCUIApplication) throws -> Double {
        try brightness(try XCTUnwrap(app.windows.firstMatch.screenshot().image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
    }

    private func brightness(_ image: CGImage) throws -> Double {
        let side = 32
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let pixels = UnsafeRawBufferPointer(start: try XCTUnwrap(context.data), count: side * side)
        return pixels.reduce(0) { $0 + Double($1) } / Double(side * side * 255)
    }
}
