import XCTest

/// Tauri #967 on the iPhone: every control takes a tap at least 44pt each
/// way, whatever it draws. Measures the daily header, the Tasks view chips,
/// the chat composer and the sync pill (shown through the harness's
/// `-KoreDemoSyncStatus`).
///
///     KORE_VAULT=<vault> KORE_SCHEME=light xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/TouchTargetTests
final class TouchTargetTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = true
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "NO",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light", "-KoreDemoSyncStatus", "error"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func button(_ label: String, prefix: Bool = false) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: prefix ? "label BEGINSWITH %@" : "label == %@", label)).firstMatch
    }

    private func assertTarget(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 4), "\(name) is on screen", file: file, line: line)
        guard element.exists else { return }
        let frame = element.frame
        XCTAssertGreaterThanOrEqual(frame.width, 44, "\(name) is \(frame.width)pt wide", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.height, 44, "\(name) is \(frame.height)pt tall", file: file, line: line)
    }

    func testDailyHeaderAndSyncPill() {
        assertTarget(button("Settings"), "Settings")
        assertTarget(button("Pick a day", prefix: true), "the month title")
        assertTarget(button("Open week", prefix: true), "the week pill")
        // The pill draws a 34pt glass circle (its accessibility element); its
        // button takes 44pt, so a tap 4pt outside the circle still opens sync.
        let pill = app.buttons["sync-status-pill"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 4), "the sync pill is on screen")
        let edge = pill.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -4, dy: 0))
        edge.tap()
        XCTAssertTrue(app.descendants(matching: .any)["sync-headline"].firstMatch.waitForExistence(timeout: 4), "a tap beside the pill's circle opens sync")
        app.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 1)
        // Away from today the Today pill appears beside the week.
        app.swipeRight()
        Thread.sleep(forTimeInterval: 1)
        if button("Today").exists { assertTarget(button("Today"), "Today") }
    }

    func testTaskViewChips() {
        app.buttons["Tasks"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        for title in ["Inbox", "Today", "Upcoming", "Projects", "All"] {
            assertTarget(button("\(title), ", prefix: true), "the \(title) chip")
        }
    }

    func testChatComposer() {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Chat", "Ask Kore")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
        for label in ["Add", "Dictate", "Send"] {
            assertTarget(button(label), "the \(label) button")
        }
        assertTarget(button("Model:", prefix: true), "the model picker")
    }
}
