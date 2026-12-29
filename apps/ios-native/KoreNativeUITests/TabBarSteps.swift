import XCTest

/// The steps many flows take through the bar and the Notes home.
extension XCUIApplication {
    /// The button named `label`, whatever it counts after it ("Projects, 3 notes").
    func named(_ label: String) -> XCUIElement {
        buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", label, "\(label), ")).firstMatch
    }

    /// Where the page starts to fade under the tab bar.
    var barFadeTop: CGFloat { buttons["Chat"].firstMatch.frame.minY - 40 }

    /// Settings, from its button on the Notes home.
    func openSettings(file: StaticString = #filePath, line: UInt = #line) {
        let settings = buttons["Settings"].firstMatch
        if !settings.exists || !settings.isHittable { buttons["Notes"].firstMatch.tap() }
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "Settings is on the Notes home", file: file, line: line)
        settings.tap()
        XCTAssertTrue(navigationBars["Settings"].waitForExistence(timeout: 15), "Settings opens", file: file, line: line)
    }

    /// Quick capture as the widget and a link open it, which starts on Task;
    /// `chip` is where the line goes instead.
    func openCapture(_ chip: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        open(URL(string: "korenative://capture")!)
        XCTAssertTrue(descendants(matching: .any)["capture-field"].firstMatch.waitForExistence(timeout: 15), "the capture field", file: file, line: line)
        if let chip { buttons["capture-\(chip)"].firstMatch.tap() }
    }
}
