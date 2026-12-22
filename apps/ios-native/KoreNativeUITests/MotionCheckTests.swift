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

    /// WIP, to be reverted: the calm press as the control makes it, six
    /// launches, with everything the app did in the seconds around it.
    func testWhatRedrawsAroundACalmPress() {
        continueAfterFailure = true
        for launch in 1...6 {
            let always = launch % 2 == 1 ? "YES" : "NO"
            let app = MotionCheck.launch(extra: ["-KorePopAlways", always])
            let daily = app.buttons["Daily"].firstMatch
            for press in 1...3 {
                let start = DispatchTime.now().uptimeNanoseconds
                daily.tap()
                Thread.sleep(forTimeInterval: 1.2)
                let logs = MotionLog.read(MotionCheck.path, since: start)
                let seen = MotionLog.verdict(logs)
                print("[motion] launch \(launch), pop always \(always), press \(press): longest \(Int(seen.longest)) ms at \(Int(seen.longestAt)), began \(logs.first?.began ?? 0)")
                if press == 1, launch < 3 {
                    for turn in logs.flatMap(\.stretches) where turn.wall > 30 { for line in turn.ran { print("[motion]     \(line)") } }
                }
            }
            Thread.sleep(forTimeInterval: 3)
            let text = (try? String(contentsOfFile: MotionCheck.path + ".changes", encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n") where line.contains("[mark]") || line.contains("changed") {
                print("[motion]   \(launch) \(line.prefix(200))")
            }
            app.terminate()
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
