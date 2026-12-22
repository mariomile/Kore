import XCTest

/// Moving from the Kore app (Tauri): its settings.json comes over once, and
/// an automation that fires when a note of a type is created keeps its type
/// and its gate script in Settings > AI in Kore > Automations.
final class TauriImportFlowUITests: RetirementFlowTestCase {
    private let automation = "File new projects"

    func testKoreAppAutomationsComeOverWithTheirEventAndGateScript() {
        proves = ("settings-import", "imports Tauri settings.json and automations")
        for dark in [false, true] { check(dark: dark) }
    }

    private func check(dark: Bool) {
        let fixture = ProcessInfo.processInfo.environment["KORE_UITEST_TAURI_SETTINGS"] ?? ""
        XCTAssertFalse(fixture.isEmpty, "KORE_UITEST_TAURI_SETTINGS names the Kore app's settings")
        let suffix = dark ? "-dark" : "-light"
        let app = launch(["-KoreTauriSettings", fixture, "-kore.mac.theme", dark ? "dark" : "light"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Brought over from Kore' OR value BEGINSWITH 'Brought over from Kore'")).firstMatch.waitForExistence(timeout: 10),
                      "the window says what came over")
        shot(app, "tauri-import-notice" + suffix)

        menu(app, "Settings…")
        let page = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'AI in Kore' OR value == 'AI in Kore'")).firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10), "Settings opens")
        page.click()
        let edit = element(app, "automation.edit.\(automation)")
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "the Kore app's automation is listed")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'When a #project row is created' OR value CONTAINS 'When a #project row is created'")).firstMatch.exists,
                      "it keeps its type event")
        edit.click()
        XCTAssertTrue(app.staticTexts["When a note of a type changes"].waitForExistence(timeout: 5)
                      || app.popUpButtons["When a note of a type changes"].exists
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label == 'When a note of a type changes' OR value == 'When a note of a type changes' OR title == 'When a note of a type changes'")).firstMatch.exists,
                      "the editor shows the type event")
        XCTAssertTrue(app.textViews.matching(NSPredicate(format: "value == 'git log -1 --oneline'")).firstMatch.exists, "and its gate script")
        shot(app, "automation-editor-event" + suffix)
        // On a short screen Cancel is under the card's foot, where a click closes Settings.
        let cancel = app.buttons["Cancel"].firstMatch
        bringUp(app, cancel)
        cancel.click()
        // Leaves the runner's settings as they were for the other flows.
        let delete = element(app, "automation.delete.\(automation)")
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Cancel goes back to the list")
        bringUp(app, delete)
        delete.click()
        XCTAssertFalse(element(app, "automation.edit.\(automation)").waitForExistence(timeout: 2))
        app.terminate()
    }

    /// Scrolls the Settings page, beside its text fields, until `element` is
    /// above the card's foot.
    private func bringUp(_ app: XCUIApplication, _ element: XCUIElement) {
        let window = app.windows.firstMatch
        let margin = window.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.5))
        for _ in 0..<15 where element.frame.maxY > window.frame.maxY - 100 {
            margin.scroll(byDeltaX: 0, deltaY: -120)
            usleep(300_000)
        }
    }
}
