import XCTest

extension XCUIApplication {
    /// Undo by shaking. After a pick by finger, a key XCTest presses can get
    /// lost before it reaches the app; on a phone nobody presses one there.
    func undoByShaking(file: StaticString = #filePath, line: UInt = #line) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName("com.apple.UIKit.SimulatorShake" as CFString), nil, nil, true)
        let undo = alerts.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "a shake offers Undo", file: file, line: line)
        undo.tap()
        Thread.sleep(forTimeInterval: 0.5)
    }
}
