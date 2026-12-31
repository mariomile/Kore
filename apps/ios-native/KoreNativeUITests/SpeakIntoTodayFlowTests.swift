import XCTest

/// Holding the microphone on Daily and speaking writes in today's note, from whatever day is open.
/// The words are the launch's own: a simulator hears nothing.
final class SpeakIntoTodayFlowTests: KoreFlowTestCase {
    private let words = "Call the plumber about the kitchen tap and book the dentist for Thursday morning"
    private var note: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return "daily/\(format.string(from: .now)).md"
    }

    private var microphone: XCUIElement { app.buttons["Record for today"].firstMatch }

    func testWordsSaidOnAnotherDayGoAtTheEndOfTodayAndComeBackOut() throws {
        let written = "Morning walk.\n"
        try write(written, to: note)
        launch(["-KoreDictationScript", words], theme: scheme)
        let today = app.buttons["Today"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: 8))
        app.swipeRight()
        XCTAssertTrue(today.waitForExistence(timeout: 5), "yesterday is open")
        microphone.press(forDuration: 4)
        XCTAssertTrue(app.staticTexts["Added to today"].waitForExistence(timeout: 6), "it says where they went")
        shot("spoken")
        XCTAssertFalse(today.exists, "today's note is on screen")
        wait("the note has a paragraph more") { self.read(self.note) == written + "\n" + self.words + "\n" }
        XCTAssertFalse(app.buttons["audio-memo-stop"].exists, "a hold is not a tap")

        app.buttons["Undo"].firstMatch.tap()
        wait("the note is as it was") { self.read(self.note) == written }
    }

    /// That a tap records is `TabBarFlowTests`'.
    func testAnEmptyDayTakesTheWordsSaidUntilTheFingerLeaves() throws {
        launch(["-KoreDictationScript", words], theme: scheme)
        XCTAssertTrue(microphone.waitForExistence(timeout: 8))
        XCTAssertNil(read(note), "nothing is written yet")
        microphone.press(forDuration: 1.2)
        wait("what was said until the finger left is today's note") { self.read(self.note)?.hasPrefix("Call the") == true }
    }
}
