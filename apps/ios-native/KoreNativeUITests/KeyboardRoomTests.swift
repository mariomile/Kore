import UIKit
import XCTest

/// [DEBUG-kb1] Which ways of losing the keyboard leave its room behind.
final class KeyboardRoomTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: URL!
    private var log: URL!
    private var tag = ""
    private var resign: String?

    private func p(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func start(_ name: String, fix: Bool) throws {
        continueAfterFailure = true
        tag = (env["KORE_KBTAG"] ?? "") + name + (fix ? "-fix" : "-now")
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
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-KBLog", log.path, "-KBFix", fix ? "YES" : "NO"] + (resign.map { ["-KBResign", $0] } ?? [])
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

    private func each(_ name: String, resign: String? = nil, _ steps: () throws -> Void) throws {
        self.resign = resign
        for fix in [false, true] {
            try start(name, fix: fix)
            type()
            look("typing")
            try steps()
            dump()
        }
    }

    private func away() {
        XCUIDevice.shared.press(.home); p(2)
        app.activate(); p(3); look("back")
    }

    func testResignInactive() throws { try each("r-inactive", resign: "inactive") { away() } }
    func testResignBackground() throws { try each("r-background", resign: "background") { away() } }
    func testResignAsleep() throws { try each("r-asleep", resign: "asleep") { away() } }
    func testResignForeground() throws { try each("r-foreground", resign: "foreground") { away() } }

    func testLock() throws {
        let lock = NSSelectorFromString("pressLockButton")
        guard XCUIDevice.shared.responds(to: lock) else { print("[DEBUG-kb1] no lock button"); return }
        try each("lock") {
            XCUIDevice.shared.perform(lock); p(2)
            XCUIDevice.shared.perform(lock); p(1); look("lockscreen")
            app.activate(); p(3); look("back")
        }
    }

    func testDrag() throws { try each("drag") { dragDown(); p(1.5); look("down") } }

    private func hide() {
        app.typeText("]] ")
        p(0.5)
        let button = app.buttons["Hide keyboard"].firstMatch
        if button.waitForExistence(timeout: 2) { button.tap() } else { print("[DEBUG-kb1] \(tag) no hide button"); dragDown() }
        p(1.5)
    }

    func testButton() throws { try each("button") { hide(); look("down") } }

    /// The + sheet closes with its own keyboard up.
    func testCapture() throws {
        try each("capture") {
            hide()
            for (turn, send) in [true, false].enumerated() {
                app.buttons["New"].firstMatch.tap()
                XCTAssertTrue(app.descendants(matching: .any)["capture-field"].firstMatch.waitForExistence(timeout: 5)); p(1)
                app.typeText("Call Ada")
                if send { app.buttons["capture-send"].firstMatch.tap() } else {
                    let top = app.descendants(matching: .any)["capture-field"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -20))
                    top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 500)))
                }
                p(2); look("closed\(turn)")
            }
        }
    }

    /// Search closes with its own keyboard up.
    func testSearch() throws {
        try each("search") {
            hide()
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8)))
            p(1.5)
            print("[DEBUG-kb1] \(tag) search open=\(app.buttons["Cancel"].exists) keys=\(app.keyboards.firstMatch.exists)")
            if app.buttons["Cancel"].exists { app.buttons["Cancel"].firstMatch.tap() }
            p(2); look("closed")
        }
    }

    /// The header's own buttons, tapped with the note's keyboard up.
    func testSettings() throws {
        try each("settings") {
            app.buttons["Settings"].firstMatch.tap(); p(2); look("open")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
            p(2); look("back")
        }
    }

    func testMonth() throws {
        try each("month") {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pick a day'")).firstMatch.tap(); p(2); look("open")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap(); p(2); look("closed")
        }
    }

    func testSwipe() throws {
        try each("swipe") {
            app.swipeLeft(velocity: .fast); p(2); look("away")
            app.swipeRight(velocity: .fast); p(2); look("back")
        }
    }
}
