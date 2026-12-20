import XCTest

/// Settings > Writing > Quick Entry shortcut (Tauri's QuickEntryShortcutField):
/// a click arms the recorder, a chord with Command, Control or Option takes
/// its place, a bare key is refused and Esc leaves the chord as it was.
final class QuickEntryShortcutFlowUITests: KoreFlowTestCase {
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
        let armed = NSPredicate(format: "value == 'Press shortcut'")
        wait(for: [expectation(for: armed, evaluatedWith: field)], timeout: 5)
        shot(app, "quick-entry-recording")

        app.typeKey("k", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Use a letter, number, arrow, or punctuation key with Command, Ctrl, or Alt."].waitForExistence(timeout: 5),
                      "a key without Command, Control or Option is refused")
        app.typeKey("k", modifierFlags: [.control, .option])
        let taken = NSPredicate(format: "value == '⌃⌥K'")
        wait(for: [expectation(for: taken, evaluatedWith: field)], timeout: 5)
        shot(app, "quick-entry-recorded")

        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        wait(for: [expectation(for: armed, evaluatedWith: field)], timeout: 5)
        app.typeKey(.escape, modifierFlags: [])
        wait(for: [expectation(for: taken, evaluatedWith: field)], timeout: 5)
    }
}
