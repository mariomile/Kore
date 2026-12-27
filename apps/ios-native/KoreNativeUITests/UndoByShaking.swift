import XCTest

extension XCUIApplication {
    /// Undo by shaking. After a pick by finger, a key XCTest presses can get
    /// lost before it reaches the app; on a phone nobody presses one there.
    func undoByShaking(file: StaticString = #filePath, line: UInt = #line) {
        let words = textViews.firstMatch.value as? String
        shake(file: file, line: line)
        // The first Undo on a new phone: iOS shows its own three-finger tap,
        // over the page, and may not have undone anything.
        let taught = buttons["OK"].firstMatch
        guard taught.waitForExistence(timeout: 2) else { return }
        taught.tap()
        Thread.sleep(forTimeInterval: 1)
        if textViews.firstMatch.value as? String == words { shake(file: file, line: line) }
    }

    private func shake(file: StaticString, line: UInt) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.apple.UIKit.SimulatorShake" as CFString), nil, nil, true)
        let undo = alerts.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "a shake offers Undo", file: file, line: line)
        undo.tap()
        Thread.sleep(forTimeInterval: 0.5)
    }
}
