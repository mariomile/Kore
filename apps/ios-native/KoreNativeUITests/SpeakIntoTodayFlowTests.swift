import XCTest

/// Holding + and speaking writes in today's note, from whatever tab is open.
/// The words are the launch's own: a simulator hears nothing.
final class SpeakIntoTodayFlowTests: KoreFlowTestCase {
    private let words = "Call the plumber about the kitchen tap and book the dentist for Thursday morning"
    private var note: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return "daily/\(format.string(from: .now)).md"
    }

    private var plus: XCUIElement { app.buttons["New"].firstMatch }

    func testWordsSaidOnAnotherTabGoAtTheEndOfTodayAndComeBackOut() throws {
        let written = "Morning walk.\n"
        try write(written, to: note)
        launch(["-KoreDictationScript", words], theme: scheme)
        app.buttons["Tasks"].firstMatch.tap()
        plus.press(forDuration: 4)
        XCTAssertTrue(app.staticTexts["Added to today"].waitForExistence(timeout: 6), "it says where they went")
        shot("spoken")
        XCTAssertTrue(app.buttons["Daily"].firstMatch.isSelected, "today's note is on screen")
        wait("the note has a paragraph more") { self.read(self.note) == written + "\n" + self.words + "\n" }
        XCTAssertFalse(app.textFields["capture-field"].exists || app.textViews["capture-field"].exists, "a hold is not a tap")

        app.buttons["Undo"].firstMatch.tap()
        wait("the note is as it was") { self.read(self.note) == written }
    }

    func testATapStillOpensNewAndAnEmptyDayTakesTheWords() throws {
        launch(["-KoreDictationScript", words], theme: scheme)
        plus.tap()
        let field = app.descendants(matching: .any)["capture-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "a tap opens New")
        app.swipeDown(velocity: .fast)
        if field.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertNil(read(note), "nothing is written yet")

        plus.press(forDuration: 1.2)
        wait("what was said until the finger left is today's note") { self.read(self.note)?.hasPrefix("Call the") == true }
    }
}
