import XCTest

/// Temporary: how often a new note asked from the bar's menu, or right after a change of tab, does not open.
final class LostTapProbeTests: KoreFlowTestCase {
    func testLostNotes() throws {
        for index in 0..<4 { try write("# Note \(index)\n\nWords.\n", to: "Trips/n\(index).md") }
        continueAfterFailure = true
        for round in 0..<70 {
            launch(theme: scheme)
            let held = round % 2 == 0
            let icon = app.buttons["Notes"].firstMatch
            if held {
                let start = icon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -74)), withVelocity: .slow, thenHoldForDuration: 0.5)
            } else {
                icon.tap()
                app.buttons["New note"].firstMatch.tap()
            }
            let opened = app.buttons["draft-folder"].firstMatch.waitForExistence(timeout: 15)
            let home = app.buttons["Search notes"].firstMatch.isHittable
            XCTFail(String(format: "PROBE %02d held \(held) opened \(opened) home \(home)", round))
            app.terminate()
        }
    }
}
