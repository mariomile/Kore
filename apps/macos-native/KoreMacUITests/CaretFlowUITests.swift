import XCTest

/// The caret on a line that is only a hidden mark, on the real app: a heading
/// and a quote with no words yet. CaretHeightTests measures it; here it is
/// seen, in the half second it stands solid after a key.
final class CaretFlowUITests: KoreFlowTestCase {
    func testTheCaretShowsOnAHeadingWithNoWords() {
        for theme in ["light", "dark"] {
            let app = launch(["-kore.mac.theme", theme])
            quickOpen(app, "Caret flow \(theme)")
            let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'High tide at nine'")).firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 30), "the note opens")
            sleep(1)
            editor.click()
            app.typeKey(.downArrow, modifierFlags: .command)
            for (name, mark) in [("heading", "## "), ("quote", "> ")] {
                app.typeKey(.return, modifierFlags: [])
                app.typeText(mark)
                XCTAssertTrue((editor.value as? String ?? "").hasSuffix("\n" + mark), "only the mark is there: \((editor.value as? String).debugDescription)")
                // A key that writes nothing, so the caret is solid in the picture.
                app.typeKey(.rightArrow, modifierFlags: [])
                shot(app, "caret-\(theme)-\(name)-empty")
                app.typeText("Moorings")
                shot(app, "caret-\(theme)-\(name)-words")
                app.typeKey(.return, modifierFlags: [])
                app.typeKey(.return, modifierFlags: [])
            }
            app.terminate()
        }
    }
}
