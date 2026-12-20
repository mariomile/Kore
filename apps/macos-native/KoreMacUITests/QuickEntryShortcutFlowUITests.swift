import XCTest

/// Settings > Writing > Quick Entry shortcut (Tauri's QuickEntryShortcutField):
/// a click arms the recorder, a chord with Command, Control or Option takes
/// its place, a bare key is refused and Esc leaves the chord as it was.
final class QuickEntryShortcutFlowUITests: KoreFlowTestCase {
    /// Waits until the field's value (what it shows) holds `text`.
    private func shows(_ field: XCUIElement, _ text: String, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if (field.value as? String)?.contains(text) == true { return true }
            usleep(250_000)
        } while Date() < deadline
        print("[e2e] shortcut field \(field.frame) value \(String(describing: field.value)) hittable \(field.isHittable)")
        return false
    }

    func testTheQuickEntryShortcutRecordsANewChord() {
        let app = launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "the app is ready")
        menu(app, "Settings…")
        let writing = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Writing' OR value == 'Writing'")).firstMatch
        XCTAssertTrue(writing.waitForExistence(timeout: 10), "Settings opens")
        writing.click()

        let field = element(app, "settings.quickEntryShortcut")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Writing offers the Quick Entry shortcut")
        // The row sits at the end of Editor: scroll the settings page, over a row that is in view.
        let window = app.windows.containing(.any, identifier: "settings.quickEntryShortcut").firstMatch
        let page = window.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.6))
        for _ in 0..<12 where !field.isHittable { page.scroll(byDeltaX: 0, deltaY: -200) }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let recording = shows(field, "Press shortcut")
        shot(app, "quick-entry-recording")
        XCTAssertTrue(recording, "a click arms the recorder")

        app.typeKey("k", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Use a letter, number, arrow, or punctuation key with Command, Ctrl, or Alt."].waitForExistence(timeout: 5),
                      "a key without Command, Control or Option is refused")
        app.typeKey("k", modifierFlags: [.control, .option])
        XCTAssertTrue(shows(field, "⌃⌥K"), "the chord takes its place")
        shot(app, "quick-entry-recorded")

        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(shows(field, "Press shortcut"))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(shows(field, "⌃⌥K"), "Esc keeps the chord")
    }
}
