import XCTest

/// A bullet folds on the real app as on Tauri (Mario 2026-12-20: bullets
/// must close on themselves): ⌥⌘[ on a bullet with lines under it writes
/// `+ ` in the file, ⌥⌘] opens it again.
final class BulletFoldFlowUITests: KoreFlowTestCase {
    private func file(holding marker: String) -> String {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let files = FileManager.default.enumerator(atPath: vault)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") } ?? []
        for path in files {
            if let text = try? String(contentsOfFile: vault + "/" + path, encoding: .utf8), text.contains(marker) { return text }
        }
        return ""
    }

    private func wait(_ marker: String, _ check: (String) -> Bool) -> String {
        var text = ""
        for _ in 0..<30 {
            text = file(holding: marker)
            if check(text) { return text }
            sleep(1)
        }
        return text
    }

    func testABulletFoldsAndOpens() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Foldflow parent\r\tFoldflow child")
        _ = wait("Foldflow child") { $0.contains("Foldflow child") }
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey("[", modifierFlags: [.command, .option])
        // The line typed after another flow's list may start `- - `: the first marker is the one that folds.
        let folded = { (t: String) in t.range(of: #"\+ (- )*Foldflow parent\n(\t|  )- Foldflow child"#, options: .regularExpression) != nil }
        var text = wait("Foldflow child", folded)
        print("[e2e] bullet fold: " + text.replacingOccurrences(of: "\n", with: "⏎").suffix(200))
        XCTAssertTrue(folded(text), "⌥⌘[ folded the bullet, its child kept in the file")
        let value = editor.value as? String ?? ""
        XCTAssertTrue(value.contains("Foldflow child"), "the child is hidden, not deleted")
        shot(app, "bullet-folded")
        app.typeKey("]", modifierFlags: [.command, .option])
        let opened = { (t: String) in t.range(of: #"- (- )*Foldflow parent\n(\t|  )- Foldflow child"#, options: .regularExpression) != nil && !folded(t) }
        text = wait("Foldflow child", opened)
        XCTAssertTrue(opened(text), "⌥⌘] opened it: " + text.replacingOccurrences(of: "\n", with: "⏎").suffix(200))
        shot(app, "bullet-opened")
    }

    /// Mario's video (2026-12-20): folded with the caret on the bullet's own
    /// line, the lines stayed drawn; opened, the On this day line under the
    /// day did not move down and the lines ran over it; zoomed into a folded
    /// bullet, the page was empty and the breadcrumb said "Note".
    /// Return at the end of a folded bullet: the new sibling comes after
    /// its hidden children, which stay under it (Tauri's doSplitList).
    func testReturnAfterAFoldedBulletKeepsItsChildren() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Splitflow parent\r\tSplitflow child")
        _ = wait("Splitflow child") { $0.contains("Splitflow child") }
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey("[", modifierFlags: [.command, .option])
        _ = wait("Splitflow child") { $0.contains("+ ") && $0.contains("Splitflow parent") }
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeText("\rSplitflow sibling")
        let ordered = { (t: String) in t.range(of: #"Splitflow parent\n((?:\t|  )*)(?:\t|  )- Splitflow child\n\1- Splitflow sibling"#, options: .regularExpression) != nil }
        let text = wait("Splitflow sibling", ordered)
        print("[e2e] split after fold: " + text.replacingOccurrences(of: "\n", with: "⏎").suffix(200))
        XCTAssertTrue(ordered(text), "the new bullet follows the folded children")
    }

    func testAFoldMovesTheFooterAndZoomShowsTheFoldedLines() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        let footer = element(app, "onThisDay.toggle")
        XCTAssertTrue(footer.waitForExistence(timeout: 30), "today's daily has On this day under it")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Zoomflow parent\r\tZoomflow child one\rZoomflow child two")
        _ = wait("Zoomflow child two") { $0.contains("Zoomflow child two") }
        // Up to the parent's line: the caret sits on the bullet that folds.
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(.rightArrow, modifierFlags: .command)
        func settle(_ check: (CGFloat) -> Bool) -> CGFloat {
            var y = footer.frame.minY
            for _ in 0..<20 where !check(y) { usleep(250_000); y = footer.frame.minY }
            return y
        }
        let open = settle { _ in false }
        app.typeKey("[", modifierFlags: [.command, .option])
        let shut = settle { $0 < open - 20 }
        print("[e2e] zoomflow footer open \(open) shut \(shut)")
        shot(app, "bullet-fold-footer-shut")
        XCTAssertLessThan(shut, open - 20, "the folded lines are gone and the footer came up under the bullet")

        // Zoomed into the folded bullet: its lines show, as zoomed into it open.
        app.typeKey(".", modifierFlags: [.command, .shift])
        let crumb = element(app, "zoom.crumb")
        XCTAssertTrue(crumb.waitForExistence(timeout: 10), "the zoom's breadcrumb shows")
        XCTAssertNotEqual(crumb.label, "Note", "a day's zoom starts its breadcrumb with the day")
        let zoomShut = settle { _ in false }
        shot(app, "bullet-fold-zoom-shut")
        // Out one level at a time (the bullet may sit under another flow's).
        for _ in 0..<4 where crumb.exists {
            app.typeKey(",", modifierFlags: [.command, .shift])
            _ = crumb.waitForNonExistence(timeout: 3)
        }
        XCTAssertFalse(crumb.exists, "zoomed out")

        app.typeKey("]", modifierFlags: [.command, .option])
        let back = settle { $0 > shut + 20 }
        print("[e2e] zoomflow footer back \(back)")
        shot(app, "bullet-fold-footer-open")
        XCTAssertGreaterThan(back, shut + 20, "opened, the footer moved down under the lines")
        app.typeKey(".", modifierFlags: [.command, .shift])
        XCTAssertTrue(crumb.waitForExistence(timeout: 10), "zoomed into the open bullet")
        let zoomOpen = settle { _ in false }
        print("[e2e] zoomflow zoom shut \(zoomShut) open \(zoomOpen)")
        XCTAssertEqual(zoomShut, zoomOpen, accuracy: 3, "zoomed into it folded, the same lines show as open")
        for _ in 0..<4 where crumb.exists {
            app.typeKey(",", modifierFlags: [.command, .shift])
            _ = crumb.waitForNonExistence(timeout: 3)
        }
    }

    /// Zoomed into a block that sits inside a folded bullet, its lines stay on
    /// the page. The caret in them kept the fold open: they went blank as soon
    /// as the keyboard left the note, here for the search.
    func testZoomIntoABlockInsideAFoldedBulletKeepsItsLines() {
        let app = launch()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "today's daily has its editor")
        let footer = element(app, "onThisDay.toggle")
        XCTAssertTrue(footer.waitForExistence(timeout: 30), "today's daily has On this day under it")
        editor.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeText("\r- Innerflow parent\r\tInnerflow block\r\tInnerflow line one\rInnerflow line two")
        _ = wait("Innerflow line two") { $0.contains("Innerflow line two") }
        for _ in 0..<3 { app.typeKey(.upArrow, modifierFlags: []) }
        app.typeKey(.rightArrow, modifierFlags: .command)
        app.typeKey("[", modifierFlags: [.command, .option])
        let folded = { (text: String) in text.range(of: #"\+ (- )*Innerflow parent"#, options: .regularExpression) != nil }
        XCTAssertTrue(folded(wait("Innerflow line two", folded)), "the parent is folded")

        // Into the folded bullet, then into the block inside it.
        app.typeKey(".", modifierFlags: [.command, .shift])
        let crumb = element(app, "zoom.crumb")
        XCTAssertTrue(crumb.waitForExistence(timeout: 10), "zoomed into the folded bullet")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(".", modifierFlags: [.command, .shift])
        sleep(2)
        let written = footer.frame.minY
        shot(app, "bullet-fold-zoom-inside")

        app.typeKey("k", modifierFlags: .command)
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search notes'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "the search has the keyboard")
        sleep(2)
        let left = footer.frame.minY
        print("[e2e] innerflow footer with the caret \(written) without \(left)")
        shot(app, "bullet-fold-zoom-inside-left")
        XCTAssertEqual(left, written, accuracy: 3, "the block's lines are still on the page")

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(search.waitForNonExistence(timeout: 5), "Esc closes the search")
        for _ in 0..<5 where crumb.exists {
            app.typeKey(",", modifierFlags: [.command, .shift])
            _ = crumb.waitForNonExistence(timeout: 3)
        }
    }
}
