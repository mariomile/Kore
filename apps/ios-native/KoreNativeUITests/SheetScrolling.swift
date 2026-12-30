import XCTest

extension XCUIApplication {
    /// Scrolls a sheet's list until `element` sits clear of the bottom edge,
    /// where the home indicator takes taps, and waits for the scroll to
    /// settle: a row that is only just on screen reads as hittable but
    /// misses the tap.
    func reveal(_ element: XCUIElement, swipes: Int = 8) {
        for _ in 0..<swipes where !(element.exists && element.isHittable && element.frame.maxY < frame.height * 0.8) {
            let from = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            from.press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// Names the view that was just made and closes its sheet, which keeps
    /// the name. The bar's button is asked for by its place: the keyboard's
    /// return key is a "Done" too, and that one leaves the sheet open.
    func nameNewView(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(textFields["view-name"].firstMatch.waitForExistence(timeout: 4), "a new view asks for its name", file: file, line: line)
        typeText(name)
        navigationBars.buttons["Done"].firstMatch.tap()
    }

    /// Closes the open sheet with its round Close button.
    func closeSheet() {
        buttons.matching(identifier: "Close").allElementsBoundByIndex.last?.tap()
        Thread.sleep(forTimeInterval: 1)
    }
}

extension XCUIElement {
    /// Presses the middle, as a finger would. `tap()` presses a text view in
    /// the top corner of its text: a note got what was typed before its title.
    func tapMiddle() { coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }

    /// Presses the switch of a settings row, at the row's trailing end. The
    /// row is one element; the switch inside it has an empty frame on some
    /// simulators, where a tap on it fails as not hittable.
    func flipSwitch() { coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }

    /// Replaces a text field's text: the caret goes to the end (a tap puts
    /// it where it lands, and these fields are right aligned), the old text
    /// goes, the new one is typed.
    func replaceText(_ text: String) {
        coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        let old = (value as? String) ?? ""
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2) + text)
    }
}
