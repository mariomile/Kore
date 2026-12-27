import XCTest

/// A probe, not to be merged: which way an Escape pressed by XCTest goes, with
/// words selected and with the slash menu open. Prints what the app heard.
final class EscapeProbeTests: XCTestCase {
    func testEscape() {
        let app = XCUIApplication()
        let vault = ProcessInfo.processInfo.environment["KORE_VAULT"] ?? "/nonexistent"
        let log = vault + "/escape-probe.log"
        try? "# Parity\n\n".write(toFile: vault + "/Escape probe.md", atomically: true, encoding: .utf8)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.defaultBullet", "NO",
                               "-KoreScrollProbe", "YES", "-KoreScrollProbeFile", log]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        sleep(2)
        app.open(URL(string: "korenative://open?path=Escape%20probe.md")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        sleep(2)
        let editor = app.textViews.firstMatch
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        sleep(1)
        func heard(_ step: String) {
            sleep(2)
            let lines = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").components(separatedBy: "\n").filter { $0.contains("scroll_key") }
            print("ESCAPE \(step) lines=\(lines.count) text=\((editor.value as? String ?? "").debugDescription)")
            lines.suffix(12).forEach { print("ESCAPE    \($0)") }
        }
        app.typeText("some words")
        app.typeKey(.leftArrow, modifierFlags: [.shift, .option])
        heard("selected")
        app.typeKey(.escape, modifierFlags: [])
        heard("esc on a selection")
        app.typeText(" /todo")
        heard("menu open=\(app.descendants(matching: .any)["slash.todo"].firstMatch.exists)")
        app.typeKey(.escape, modifierFlags: [])
        heard("esc on the menu")
        print("ESCAPE menu open after=\(app.descendants(matching: .any)["slash.todo"].firstMatch.exists)")
        app.typeKey("]", modifierFlags: .command)
        heard("cmd-] on the menu")
    }
}
