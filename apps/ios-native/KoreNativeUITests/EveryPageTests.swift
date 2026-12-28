import XCTest

/// Every tab and every Settings page: no control past the screen's side, no
/// two in one place, no short words cut, and what Apple's own audit finds:
/// text it can't show whole, controls too small for a finger or with no name.
///
///     KORE_VAULT=<vault> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/EveryPageTests
final class EveryPageTests: XCTestCase {
    private let app = XCUIApplication()
    private static let settings = ["Sync", "AI in Kore", "Connect Agents", "Connected apps", "Appearance", "Writing", "About Kore"]

    /// Faults there were when this flow was written, waiting for their fix.
    private static let known: Set<String> = []

    @MainActor override func setUp() {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        app.launchArguments = ["-KoreVaultPath", env["KORE_VAULT"] ?? "/nonexistent", "-list.openOnFolders", "YES",
                               "-appearance.theme", env["KORE_SCHEME"] ?? "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Daily"].firstMatch.waitForExistence(timeout: 20), "the app opens")
    }

    @MainActor func testEveryTab() throws {
        for tab in ["Daily", "Notes", "Tasks", "Chat"] {
            app.buttons[tab].firstMatch.tap()
            try look(tab)
        }
    }

    @MainActor func testEverySettingsPage() throws {
        let width = app.frame.width
        let gear = app.buttons.matching(identifier: "Settings").allElementsBoundByIndex.first { $0.frame.minX >= 0 && $0.frame.minX < width }
        try XCTUnwrap(gear, "Daily has Settings").tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "Settings opens")
        try look("Settings")
        for page in Self.settings {
            let row = app.buttons[page].firstMatch.exists ? app.buttons[page].firstMatch : app.staticTexts[page].firstMatch
            for _ in 0..<5 where !row.isHittable { app.swipeUp() }
            row.tap()
            try look("Settings, \(page)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            Thread.sleep(forTimeInterval: 0.7)
        }
    }

    @MainActor private func look(_ page: String) throws {
        Thread.sleep(forTimeInterval: 1.5)
        expectWholeLayout(of: app, page: page, known: Self.known)
        var faults: [String] = []
        try app.performAccessibilityAudit(for: [.textClipped, .hitRegion, .sufficientElementDescription]) { issue in
            faults.append("\(page) | \(issue.compactDescription) | \(Self.name(issue.element))")
            return true
        }
        // Said here, not by the audit: its own message doesn't tell which control.
        for fault in Set(faults).sorted() where !Self.known.contains(fault) { XCTFail(fault) }
    }

    /// What a person calls it, or its kind and place when it has no name.
    @MainActor private static func name(_ element: XCUIElement?) -> String {
        guard let element else { return "no element" }
        let words = element.label.isEmpty ? element.identifier : element.label
        guard words.isEmpty else { return words.replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression) }
        return "nameless, kind \(element.elementType.rawValue) at \(element.frame.integral)"
    }
}
