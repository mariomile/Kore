import XCTest

/// The second design-system pass: Settings subpages, Memory, Versions, the type
/// and canvas pages and the chat drawer, as
/// `$KORE_SHOTS/<KORE_TAG>-<screen>-<light|dark>.png`. A screen it cannot reach
/// is skipped, never shot. Synthetic vault only (ci/make-vault.py).
final class DesignShots2Tests: XCTestCase {
    let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(vault: String) {
        app.launchArguments = ["-KoreVaultPath", vault, "-KoreDemoChat", "YES", "-KoreDemoVersions", "-chat.name", "Mario",
                               "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        p(2)
    }

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ screen: String) {
        p(1)
        let dir = env["KORE_SHOTS"] ?? NSTemporaryDirectory()
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["KORE_TAG"] ?? "shot")-\(screen)-\(env["KORE_SCHEME"] ?? "light").png"))
    }

    /// Taps the first element with this label or identifier, scrolling up to find it.
    @discardableResult
    private func tap(_ label: String) -> Bool {
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR identifier == %@", label, label)).firstMatch
        var tries = 0
        while !(item.exists && item.isHittable) && tries < 5 { app.swipeUp(); tries += 1 }
        guard item.waitForExistence(timeout: 3), item.isHittable else { return false }
        item.tap()
        p(1)
        return true
    }

    private func back() {
        let custom = app.buttons["Back"].firstMatch
        if custom.exists && custom.isHittable { custom.tap() } else if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
        p(0.8)
    }

    private func close() {
        let x = app.buttons["Close"].firstMatch
        if x.exists && x.isHittable { x.tap() } else { app.swipeDown(velocity: .fast) }
        p(0.8)
    }

    private func openSettings() {
        app.buttons["Daily"].firstMatch.tap()
        p(1)
        let width = app.windows.firstMatch.frame.width
        app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.exists && $0.frame.minX >= 0 && $0.frame.minX < width }?.tap()
        p(1.5)
    }

    func testSettingsPages() {
        launch(vault: env["KORE_VAULT"] ?? "/nonexistent")
        openSettings()
        for (label, name) in [("vault-card", "settings-vault"), ("AI in Kore", "settings-ai"), ("Connected apps", "settings-connected"),
                              ("Writing", "settings-writing"), ("About Kore", "settings-about")] {
            if tap(label) { shot(name); back() }
            app.swipeDown(); app.swipeDown()
        }
        if tap("Connect Agents") {
            shot("settings-agents")
            if tap("Memory") { shot("memory"); back() }
            back()
        }
    }

    func testPagesAndDrawer() {
        launch(vault: env["KORE_VAULT"] ?? "/nonexistent")
        app.buttons["Notes"].firstMatch.tap()
        p(1)
        if tap("Canvases") { shot("canvases"); back() }
        if tap("Recently deleted") { shot("recently-deleted"); back() }
        if tap("All notes") {
            if tap("Types") {
                shot("types-list")
                if tap("Person") || tap("person") {
                    shot("type-page")
                    if tap("View options") || tap("Type settings") || tap("Settings") { shot("type-views-sheet"); close() }
                }
            }
        }
        app.open(URL(string: "korenative://open?path=Projects/Project%20Atlas.md")!)
        p(2)
        if tap("Note actions"), tap("Version history") { shot("versions"); close() }
        app.buttons["Chat"].firstMatch.tap()
        p(1)
        if tap("Chats") { shot("chat-drawer") }
    }
}
