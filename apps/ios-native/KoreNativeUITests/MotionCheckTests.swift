import XCTest

/// The animation check on the real app: it reads a real motion, and it goes
/// red when a frame is lost.
final class MotionCheckTests: XCTestCase {
    func testALostFrameFailsWithTheAnimationsName() {
        let app = MotionCheck.launch(extra: ["-KoreMotionProbeStall", "60"])
        let options = XCTExpectedFailure.Options()
        options.isStrict = true
        // The stall itself, 60 ms or more, and not any slow frame.
        options.issueMatcher = {
            $0.compactDescription.range(of: #"Tab press: .* longest ([6-9]\d|\d{3,})\."#, options: .regularExpression) != nil
        }
        let daily = app.buttons["Daily"].firstMatch
        XCTExpectFailure("60 ms of work on the main thread while the tab settles", options: options) {
            assertSmooth("Tab press") { daily.tap() }
        }
    }

    func testPressingTheOpenTabLosesNothing() {
        let app = MotionCheck.launch()
        // The tab already open: the press alone, no page to build.
        let daily = app.buttons["Daily"].firstMatch
        for round in 1...3 { assertSmooth("Press on the open tab, round \(round)") { daily.tap() } }
    }
}
