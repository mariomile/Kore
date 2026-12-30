import XCTest

/// Temporary: how often a page asked right after a change of tab does not open.
final class LostTapProbeTests: KoreFlowTestCase {
    func testLostTaps() throws {
        for index in 0..<4 { try write("# Note \(index)\n\nWords.\n", to: "Trips/n\(index).md") }
        continueAfterFailure = true
        for round in 0..<60 {
            launch(theme: scheme)
            app.buttons["Notes"].firstMatch.tap()
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All notes'")).firstMatch
            row.tap()
            let opened = app.buttons["back-history"].firstMatch.waitForExistence(timeout: 6)
            XCTFail(String(format: "PROBE %02d before the bar, opened \(opened) home \(row.isHittable)", round))
            app.terminate()
        }
    }
}
