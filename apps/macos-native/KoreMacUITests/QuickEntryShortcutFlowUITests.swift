import XCTest

/// Settings > Writing > Quick Entry shortcut (Tauri's QuickEntryShortcutField):
/// a click arms the recorder, a chord with Command, Control or Option takes
/// its place, a bare key is refused and Esc leaves the chord as it was.
final class QuickEntryShortcutFlowUITests: KoreFlowTestCase {
    /// Text the field shows, as its label, value or a text inside it.
    private func shows(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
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
        for _ in 0..<8 where !field.isHittable { app.windows.firstMatch.scroll(byDeltaX: 0, deltaY: -200) }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let armed = shows(app, "Press shortcut")
        let recording = armed.waitForExistence(timeout: 5)
        shot(app, "quick-entry-recording")
        if !recording { print("[e2e] shortcut field: " + field.debugDescription.split(separator: "\n").prefix(6).joined(separator: " | ")) }
        XCTAssertTrue(recording, "a click arms the recorder")

        app.typeKey("k", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Use a letter, number, arrow, or punctuation key with Command, Ctrl, or Alt."].waitForExistence(timeout: 5),
                      "a key without Command, Control or Option is refused")
        app.typeKey("k", modifierFlags: [.control, .option])
        let taken = shows(app, "⌃⌥K")
        XCTAssertTrue(taken.waitForExistence(timeout: 5), "the chord takes its place")
        shot(app, "quick-entry-recorded")

        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(armed.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(taken.waitForExistence(timeout: 5), "Esc keeps the chord")
    }
}
