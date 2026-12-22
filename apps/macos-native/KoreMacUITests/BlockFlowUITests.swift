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
}
