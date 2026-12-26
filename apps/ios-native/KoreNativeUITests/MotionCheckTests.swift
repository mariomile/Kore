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

    /// The other half: with no stall, the check sees none. Half the stall is
    /// the line, not a frame: this also runs in Debug, where the touch alone
    /// can take over 8.3 ms. AnimationTests holds motions to a frame.
    func testNoStallIsSeenWhereThereIsNone() {
        let app = MotionCheck.launch()
        // The tab already open: the press alone, no page to build.
        let daily = app.buttons["Daily"].firstMatch
        assertSmooth("Press on the open tab", limit: 30, back: { daily.tap() }) { daily.tap() }
    }
}
