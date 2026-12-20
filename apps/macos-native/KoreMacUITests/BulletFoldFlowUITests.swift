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
        let folded = { (t: String) in t.range(of: #"\+ (- )*Foldflow parent\n\t- Foldflow child"#, options: .regularExpression) != nil }
        var text = wait("Foldflow child", folded)
        print("[e2e] bullet fold: " + text.replacingOccurrences(of: "\n", with: "⏎").suffix(200))
        XCTAssertTrue(folded(text), "⌥⌘[ folded the bullet, its child kept in the file")
        let value = editor.value as? String ?? ""
        XCTAssertTrue(value.contains("Foldflow child"), "the child is hidden, not deleted")
        shot(app, "bullet-folded")
        app.typeKey("]", modifierFlags: [.command, .option])
        let opened = { (t: String) in t.range(of: #"- (- )*Foldflow parent\n\t- Foldflow child"#, options: .regularExpression) != nil && !folded(t) }
        text = wait("Foldflow child", opened)
        XCTAssertTrue(opened(text), "⌥⌘] opened it: " + text.replacingOccurrences(of: "\n", with: "⏎").suffix(200))
        shot(app, "bullet-opened")
    }
}
