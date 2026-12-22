import UIKit
import XCTest

/// [DEBUG-kb1] Which ways of losing the keyboard leave its room behind.
final class KeyboardRoomTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: URL!
    private var log: URL!
    private var tag = ""

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func start(_ name: String, fix: Bool) throws {
        continueAfterFailure = true
        tag = name + (fix ? "-fix" : "-now")
        let base = URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent").deletingLastPathComponent()
        vault = base.appendingPathComponent("keyboard-\(tag)")
        log = base.appendingPathComponent("kb-\(tag).log")
        try? FileManager.default.removeItem(at: vault)
        try? FileManager.default.removeItem(at: log)
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("daily"), withIntermediateDirectories: true)
        let day = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(.now)
        try "- A walk by the river\n- Dinner with Ada\n".write(to: vault.appendingPathComponent("daily/\(day).md"), atomically: true, encoding: .utf8)
        try "# Ada Lovelace\n".write(to: vault.appendingPathComponent("Ada Lovelace.md"), atomically: true, encoding: .utf8)
        app.terminate()
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-KBLog", log.path, "-KBFix", fix ? "YES" : "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15))
        p(2)
        let rest = app.buttons["Daily"].firstMatch.frame
        print("[DEBUG-kb1] \(tag) rest bar=\(rest) screen=\(app.frame)")
    }

    private func type(_ text: String = " [[ada") {
        app.textViews.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 180, dy: 95)).tap()
        p(1.5)
        if !app.keyboards.firstMatch.exists {
            app.textViews.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
            p(1.5)
        }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "\(tag): the keyboard is up")
        app.typeText(text)
        p(1)
    }

    private func look(_ step: String) {
        let bar = app.buttons["Daily"].firstMatch
        let shown = bar.exists && bar.isHittable
        let keys = app.keyboards.firstMatch.exists ? "\(app.keyboards.firstMatch.frame)" : "none"
        print("[DEBUG-kb1] \(tag) \(step) bar=\(shown ? "\(bar.frame)" : "hidden") keyboard=\(keys)")
        if let dir = env["KORE_SHOTS"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/kb-\(tag)-\(step).png"))
        }
        if shown { XCTAssertGreaterThan(bar.frame.maxY, app.frame.maxY - 60, "\(tag) \(step): the tab bar stands where the keyboard was") }
    }

    private func dragDown() {
        let top = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : 480
        let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: top - 140))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 480)), withVelocity: .default, thenHoldForDuration: 0)
    }

    private func dump() { print((try? String(contentsOf: log, encoding: .utf8)) ?? "no log"); app.terminate() }

    private func each(_ name: String, _ steps: () throws -> Void) throws {
        for fix in [false, true] {
            try start(name, fix: fix)
            type()
            look("typing")
            try steps()
            dump()
        }
    }

    func testDrag() throws {
        try each("drag") { dragDown(); p(1.5); look("down") }
    }

    func testHome() throws {
        try each("home") {
            XCUIDevice.shared.press(.home); p(2)
            app.activate(); p(0.4); look("back-early"); p(2.5); look("back")
            dragDown(); p(1.5); look("down")
        }
    }

    func testQuickHome() throws {
        try each("quick") {
            for turn in 0..<3 { XCUIDevice.shared.press(.home); p(0.3); app.activate(); p(1.5); look("back\(turn)") }
        }
    }

    /// Another app's keyboard, up meanwhile and when Kore comes back.
    func testOtherKeyboard() throws {
        try each("other") {
            let settings = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
            settings.launch(); p(3)
            let field = settings.textFields.firstMatch
            if field.waitForExistence(timeout: 5) { field.tap(); p(2) }
            print("[DEBUG-kb1] safari keyboard=\(settings.keyboards.firstMatch.exists)")
            app.activate(); p(0.4); look("back-early"); p(2.5); look("back")
            dragDown(); p(1.5); look("down")
        }
    }

    /// The keyboard leaves as the app does.
    func testLeavingAsItGoes() throws {
        try each("leaving") {
            dragDown(); XCUIDevice.shared.press(.home); p(2)
            app.activate(); p(3); look("back")
        }
    }

    /// Notification Center over the app: inactive, never in the background.
    func testInactive() throws {
        try each("inactive") {
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0))
            top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)))
            p(1.5)
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995))
            bottom.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
            p(2); app.activate(); p(2); look("back")
        }
    }

    /// The + sheet and the chat over a note being typed, with their own keyboards.
    func testLinkFromOutside() throws {
        try each("link") {
            XCUIDevice.shared.press(.home); p(1.5)
            app.open(URL(string: "korenative://record")!); p(3); look("record")
            if app.buttons["audio-memo-stop"].exists { app.buttons["audio-memo-stop"].tap(); p(3) }
            look("after")
        }
    }
}
