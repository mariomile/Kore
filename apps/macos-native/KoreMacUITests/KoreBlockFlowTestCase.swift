import XCTest

/// What the flows on blocks share: the notes on disk, read fresh, and the
/// handle of a line.
class KoreBlockFlowTestCase: KoreFlowTestCase {
    /// The vault's Markdown file holding `marker`, read fresh.
    func file(holding marker: String) -> String? { note(holding: marker)?.text }

    /// The same with its path in the vault.
    func note(holding marker: String) -> (path: String, text: String)? {
        let vault = ProcessInfo.processInfo.environment["KORE_UITEST_VAULT"] ?? ""
        let files = FileManager.default.enumerator(atPath: vault)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") } ?? []
        for path in files {
            if let text = try? String(contentsOfFile: vault + "/" + path, encoding: .utf8), text.contains(marker) { return (path, text) }
        }
        return nil
    }

    func waitForFile(_ marker: String, _ check: (String) -> Bool) -> String {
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
    func grip(_ app: XCUIApplication, on words: String, in editor: XCUIElement) -> XCUIElement {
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

    /// The note's editor, once it holds `words`.
    func editor(_ app: XCUIApplication, holding words: String) -> XCUIElement {
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS %@", words)).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 20), "the note with \(words) opens")
        return editor
    }

    /// Inside the first word of the line holding `words`: just right of its handle.
    func start(of words: String, _ app: XCUIApplication, in editor: XCUIElement) -> XCUICoordinate {
        grip(app, on: words, in: editor).coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 24, dy: 0))
    }

    /// The block's menu, Turn into, `kind`. Where macOS 27 keeps the open
    /// menu out of the app's elements it is typed through, as in `pick`.
    func turn(_ app: XCUIApplication, _ words: String, in editor: XCUIElement, into kind: String, shot name: String) {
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
}
