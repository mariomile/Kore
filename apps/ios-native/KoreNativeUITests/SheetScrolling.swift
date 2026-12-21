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

    /// Closes the open sheet with its round Close button.
    func closeSheet() {
        buttons.matching(identifier: "Close").allElementsBoundByIndex.last?.tap()
        Thread.sleep(forTimeInterval: 1)
    }
}
