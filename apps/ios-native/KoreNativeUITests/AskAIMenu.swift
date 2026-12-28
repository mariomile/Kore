import XCTest

extension XCUIApplication {
    /// The selection menu's Ask AI, on a word of `Knowledge/Writing well.md`
    /// (ci/make-vault.py), which is open or opening.
    func askAIInMenu(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let note = textViews.matching(NSPredicate(format: "value CONTAINS 'Short sentences.'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 25), "the note is open", file: file, line: line)
        Thread.sleep(forTimeInterval: 1.5)
        // "sentences", on the first line under the title. A tap for the
        // caret, then a double tap, as a person picks a word.
        let word = coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 97, dy: 197))
        word.tap()
        XCTAssertTrue(keyboards.firstMatch.waitForExistence(timeout: 10), "the tap puts the caret in the text", file: file, line: line)
        Thread.sleep(forTimeInterval: 1.2)
        word.doubleTap()
        let ask = menuItems["Ask AI"].firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 25), "Ask AI is in the selection menu", file: file, line: line)
        return ask
    }
}
