import XCTest

/// Blocks on the real app (Mario 2026-12-19: Mac and iPhone handle blocks
/// the same way): keys move and duplicate a block with what is nested
/// under it, and the note on disk shows it.
final class BlockFlowUITests: KoreFlowTestCase {
    /// The vault's Markdown file holding `marker`, read fresh.
    private func file(holding marker: String) -> String? {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let files = FileManager.default.enumerator(atPath: vault)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") } ?? []
        for path in files {
            if let text = try? String(contentsOfFile: vault + "/" + path, encoding: .utf8), text.contains(marker) { return text }
        }
        return nil
    }

    private func waitForFile(_ marker: String, _ check: (String) -> Bool) -> String {
        var text = ""
        for _ in 0..<30 {
            text = file(holding: marker) ?? ""
            if check(text) { return text }
            sleep(1)
        }
        return text
    }

    /// The block handle on the line holding `words`: the pointer goes down
    /// `editor`'s lines until it shows there.
    private func grip(_ app: XCUIApplication, on words: String, in editor: XCUIElement) -> XCUIElement {
        let grip = element(app, "block.grip")
        var onBlock = false
        for step in 0..<40 where !onBlock {
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0)).withOffset(CGVector(dx: 0, dy: CGFloat(step) * 10)).hover()
            usleep(250_000)
            guard grip.exists else { continue }
            let value = String(describing: grip.value ?? "")
            print("[e2e] grip at \(step): \(value) \(grip.frame)")
            onBlock = value.contains(words)
        }
        if !grip.exists { print("[e2e] grip tree: " + app.windows.firstMatch.debugDescription.split(separator: "\n").filter { $0.contains("grip") || $0.contains("Block") }.prefix(20).joined(separator: " | ")) }
        XCTAssertTrue(onBlock, "the block handle shows on \(words)")
        return grip
    }

    /// ⌥⇧↑ carries a block with its child above its sibling; ⌘⇧D duplicates it.
    func testKeysMoveAndDuplicateABlockWithItsChildren() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Blockflow alpha\rBlockflow beta\r\tBlockflow child")
        _ = waitForFile("Blockflow child") { $0.contains("Blockflow child") }
        // The caret on beta's line, then the block (beta and its child) goes up.
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [.option, .shift])
        var text = waitForFile("Blockflow child") { $0.contains("- Blockflow beta\n\t- Blockflow child\n- Blockflow alpha") }
        XCTAssertTrue(text.contains("- Blockflow beta\n\t- Blockflow child\n- Blockflow alpha"), "⌥⇧↑ moved beta with its child above alpha: \(text)")
        shot(app, "blocks-moved")
        app.typeKey("d", modifierFlags: [.command, .shift])
        text = waitForFile("Blockflow child") { $0.components(separatedBy: "Blockflow child").count == 3 }
        XCTAssertEqual(text.components(separatedBy: "- Blockflow beta\n\t- Blockflow child\n").count, 3, "⌘⇧D duplicated beta with its child: \(text)")
        shot(app, "blocks-duplicated")
    }

    /// Esc selects the caret's block, ⇧↓ into the next one takes it whole
    /// (Notion), ⌥⇧↓ moves both past the third.
    func testSelectedBlocksMoveTogether() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Groupflow one\rGroupflow two\rGroupflow three")
        _ = waitForFile("Groupflow three") { $0.contains("Groupflow three") }
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: .shift)
        shot(app, "blocks-group-selected")
        app.typeKey(.downArrow, modifierFlags: [.option, .shift])
        // The list typed after the other flow's list may start `- - `: the order is what counts.
        let moved = { (text: String) in text.range(of: #"- Groupflow three\n(- )+Groupflow one\n- Groupflow two"#, options: .regularExpression) != nil }
        let text = waitForFile("Groupflow three", moved)
        print("[e2e] group move: " + text.replacingOccurrences(of: "\n", with: "⏎").suffix(300))
        XCTAssertTrue(moved(text), "the two selected blocks moved together below three")
        shot(app, "blocks-group-moved")
    }

    /// Blocks with an empty line between them are selected together, each in
    /// its own card (the shot), and Delete takes them all. ⇧↑ takes the block
    /// above whole, past the empty line, and ⇧↓ gives the last one back.
    func testASelectionPassesAnEmptyLine() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        // Two Returns end any list the flows before left at the note's end.
        app.typeText("\r\r\rGapselect keep\r\rGapselect one\r\rGapselect two")
        _ = waitForFile("Gapselect two") { $0.contains("Gapselect two") }
        app.typeKey(.escape, modifierFlags: [])
        for _ in 0..<2 { app.typeKey(.upArrow, modifierFlags: .shift) }
        app.typeKey(.downArrow, modifierFlags: .shift)
        shot(app, "blocks-across-empty-line")
        app.typeKey(.delete, modifierFlags: [])
        let text = waitForFile("Gapselect keep") { !$0.contains("Gapselect one") && !$0.contains("Gapselect two") }
        XCTAssertFalse(text.contains("Gapselect one") || text.contains("Gapselect two"), "Delete took both blocks: \(text.suffix(200))")
        XCTAssertTrue(text.contains("Gapselect keep"), "the block above stays")
    }

    /// Turn into: Callout, from the block's menu, takes the item and its
    /// child into one callout; Text opens it back (Mario 2026-12-22).
    func testTurnIntoCalloutAndBack() {
        let app = launch()
        quickOpen(app, "Callout flow")
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Calloutflow plan'")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
        turn(app, "Calloutflow plan", in: editor, into: "Callout", shot: "callout-menu")
        var text = waitForFile("Calloutflow plan") { $0.contains("[!NOTE]") }
        XCTAssertTrue(text.contains("Before it.\n\n> [!NOTE]\n> Calloutflow plan\n> - Calloutflow child\n\nAfter it."), "the item and its child went in: \(text)")
        shot(app, "callout-made")
        // A callout has one handle, on its first line and beside its card,
        // in the column of the text around it: never over the kind's icon.
        let column = grip(app, on: "Before it.", in: editor).frame.minX
        XCTAssertEqual(grip(app, on: "[!NOTE]", in: editor).frame.minX, column, accuracy: 1, "the handle stands beside the card")
        turn(app, "[!NOTE]", in: editor, into: "Text", shot: "callout-menu-back")
        text = waitForFile("Calloutflow plan") { !$0.contains("[!NOTE]") }
        XCTAssertTrue(text.contains("Before it.\n\nCalloutflow plan\n- Calloutflow child\n\nAfter it."), "Text opened it back: \(text)")
    }

    /// `> [!note]-` starts shut and `> [!tip]+` open: the arrow after a title
    /// opens and closes it, the note remembers it, the file never changes
    /// (parity with the iPhone and Tauri).
    func testACalloutWithAFoldSignOpensAndCloses() {
        for (look, extra) in [("light", []), ("dark", ["-kore.mac.theme", "midnight"])] {
            let app = launch(extra)
            quickOpen(app, "Callout fold flow")
            let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Foldflow packing'")).firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
            let before = file(holding: "Foldflow packing")
            XCTAssertNotNil(before, "the note is on disk")
            let expand = app.buttons.matching(NSPredicate(format: "label == 'Expand callout'"))
            let collapse = app.buttons.matching(NSPredicate(format: "label == 'Collapse callout'"))
            func wait(shut: Int, open: Int, _ why: String) {
                let end = Date().addingTimeInterval(8)
                while expand.count != shut || collapse.count != open, Date() < end { usleep(200_000) }
                XCTAssertEqual([expand.count, collapse.count], [shut, open], why)
            }
            wait(shut: 1, open: 1, "the note shut, the tip open")
            shot(app, "callout-fold-start-\(look)")
            let tip = collapse.firstMatch.frame.minY
            expand.firstMatch.click()
            wait(shut: 0, open: 2, "a click opens the note")
            XCTAssertGreaterThan(collapse.element(boundBy: 1).frame.minY, tip + 20, "its lines take their room again")
            shot(app, "callout-fold-open-\(look)")
            quickOpen(app, "Callout flow")
            XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value CONTAINS 'After it.'")).firstMatch.waitForExistence(timeout: 15), "another note opens")
            quickOpen(app, "Callout fold flow")
            wait(shut: 0, open: 2, "the note remembers it")
            // From the foot up, so neither click moves the other's arrow; left as it was found.
            collapse.element(boundBy: 1).click()
            wait(shut: 1, open: 1, "a click shuts the tip")
            collapse.firstMatch.click()
            wait(shut: 2, open: 0, "and the note")
            shot(app, "callout-fold-shut-\(look)")
            expand.element(boundBy: 1).click()
            wait(shut: 1, open: 1, "the tip opens again")
            XCTAssertEqual(file(holding: "Foldflow packing"), before, "folding never writes the file")
            app.terminate()
        }
    }

    /// The block's menu, Turn into, `kind`. Where macOS 27 keeps the open
    /// menu out of the app's elements it is typed through, as in `pick`.
    private func turn(_ app: XCUIApplication, _ words: String, in editor: XCUIElement, into kind: String, shot name: String) {
        grip(app, on: words, in: editor).click()
        let turn = app.menuItems["Turn into"].firstMatch
        let item = turn.menuItems[kind].firstMatch
        let listed = turn.waitForExistence(timeout: 4)
        if listed {
            turn.hover()
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Turn into offers \(kind)")
        } else {
            app.typeText("turn")
            app.typeKey(.rightArrow, modifierFlags: [])
            app.typeText(kind.lowercased())
        }
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = name
        screen.lifetime = .keepAlways
        add(screen)
        if listed { item.click() } else { app.typeKey(.return, modifierFlags: []) }
    }

    /// A block dragged by its handle into a note in a split moves there, and
    /// the source's `[[#^id]]` to it follows it; a link to a line that stayed
    /// stays same-note (Tauri's move-branch.ts).
    func testDraggingABlockToAnotherNoteTakesItsLinks() {
        let app = launch()
        quickOpen(app, "Dragflow Source")
        let source = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Dragflow block'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 30), "the source note opens")
        menu(app, "Split Right")
        // The new pane's launcher opens what is picked in that pane.
        let launcher = app.textFields.matching(NSPredicate(format: "label == 'Open in this pane' OR placeholderValue BEGINSWITH 'Open a note'")).firstMatch
        XCTAssertTrue(launcher.waitForExistence(timeout: 10), "the split shows its launcher")
        launcher.click()
        launcher.typeText("Dragflow Target")
        sleep(1)
        launcher.typeText("\r")
        let target = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Landing spot'")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 20), "the target note opens in the split")
        let editors = app.textViews.allElementsBoundByIndex.map { String(describing: $0.value ?? "").prefix(40) }
        print("[e2e] drag editors: \(editors)")
        XCTAssertTrue(source.exists, "the source note still shows beside it")
        let grip = grip(app, on: "Dragflow block", in: source)
        shot(app, "blocks-drag-start")
        drag(from: grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), to: target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        let landed = waitForFile("Landing spot") { $0.contains("Dragflow block ^dragf1") }
        XCTAssertTrue(landed.contains("Dragflow block ^dragf1"), "the block landed in the target: \(landed)")
        let left = waitForFile("Stays here") { $0.contains("[[Dragflow Target#^dragf1]]") }
        print("[e2e] drag source: " + left.replacingOccurrences(of: "\n", with: "⏎"))
        XCTAssertFalse(left.contains("Dragflow block"), "the block left the source")
        XCTAssertTrue(left.contains("See [[Dragflow Target#^dragf1]] and [[#^stays1]]."), "the source's link follows the block, the other stays: \(left)")
        shot(app, "blocks-drag-moved")
    }
}
