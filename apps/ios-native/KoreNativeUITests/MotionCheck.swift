import XCTest

/// Fails a flow test when an animation loses a frame. The Mac's flows compile
/// this file too.
///
///     app.launchArguments = [...] + MotionCheck.arguments
///     ...
///     assertSmooth("Section folds") { heading.tap() }
///
/// Put in the closure only the touches that start the motion: find elements
/// before it and check the result after it, because a query makes the app
/// work on its main thread. The app watches from the first touch to 0.7 s
/// after the last, and every turn of its main thread must fit one frame at
/// 120 Hz (8.3 ms). The simulator draws at 60 Hz, so this says the app leaves
/// room for 120, not that a screen showed it; and it cannot see what the
/// graphics chip pays for blur and shadow, nor a wait under 50 ms, which a busy
/// test machine makes too. The turn that answers a tap is reported and not
/// judged.
///
/// The first time a screen shows, Swift looks its types up for tens of ms,
/// far longer in the simulator than on a phone. Pass `back`, what undoes the
/// motion, and it runs once unmeasured before the one that counts.
enum MotionCheck {
    /// Beside the test vault, which the app and the test both reach.
    static let path: String = {
        let env = ProcessInfo.processInfo.environment
        guard let vault = env["KORE_VAULT"] ?? env["KORE_UITEST_VAULT"] else { return NSTemporaryDirectory() + "motion.jsonl" }
        return vault + ".motion.jsonl"
    }()

    static let arguments = ["-KoreMotionProbe", path]
}

extension XCTestCase {
    /// `limit`: the longest frame allowed, in ms, for an animation that is
    /// over one frame today. It only ever goes down.
    func assertSmooth(_ name: String, limit: Double = MotionLog.frame, back: (() -> Void)? = nil,
                      file: StaticString = #filePath, line: UInt = #line, _ touches: () -> Void) {
        if let back {
            _ = watched(touches)
            _ = watched(back)
        }
        let logs = watched(touches)
        guard !logs.isEmpty else {
            return XCTFail("\(name): the app wrote no log of it, \(MotionLog.read(MotionCheck.path, since: 0).count) of other motions. Launch it with MotionCheck.arguments.", file: file, line: line)
        }
        let seen = MotionLog.verdict(logs)
        let told = String(format: "%@: %d frames lost at 120 Hz, longest %.1f ms (limit %.1f) %.0f ms after the first touch, answer to the tap %.1f ms",
                          name, seen.lost, seen.longest, limit, seen.longestAt, seen.answer)
        print("[motion] \(told)")
        for log in logs { tellSlowTurns(log) }
        XCTAssertLessThanOrEqual(seen.longest, limit, told, file: file, line: line)
    }

    /// What the app did from the first of `touches` until it settled. It
    /// waits for the app to have written it: naming what ran in a slow turn
    /// can take the app seconds, which the next motion must not share.
    private func watched(_ touches: () -> Void) -> [MotionLog] {
        let start = DispatchTime.now().uptimeNanoseconds
        touches()
        Thread.sleep(forTimeInterval: MotionLog.settle + 0.3)
        for _ in 0..<120 {
            let logs = MotionLog.read(MotionCheck.path, since: start)
            if !logs.isEmpty { return logs }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return []
    }

    /// The six longest turns over a frame, and what ran in each.
    private func tellSlowTurns(_ log: MotionLog) {
        let slow = log.stretches.filter { $0.wall > MotionLog.frame }.sorted { $0.wall > $1.wall }.prefix(6)
        for turn in slow {
            let after = (Double(turn.at) - Double(log.began)) / 1_000_000
            let tap = log.taps.contains(where: turn.covers) ? ", the tap's own" : ""
            print(String(format: "[motion]   at %.0f ms: %.1f ms, %.1f of them working%@", after, turn.wall, turn.cpu, tap))
            for path in turn.ran { print("[motion]     \(path)") }
        }
    }
}

// MARK: Motions a press starts

extension XCTestCase {
    /// Where an element is, found before the motion: a query while it plays
    /// would make the app work. A point of the window, as the element may be
    /// another one once the motion ends.
    func spot(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) -> XCUICoordinate? {
        guard element.waitForExistence(timeout: 10) else {
            XCTFail("\(name): what starts it is not on screen", file: file, line: line)
            return nil
        }
        let window = XCUIApplication().windows.firstMatch, frame = element.frame, corner = window.frame.origin
        return window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX - corner.x, dy: frame.midY - corner.y))
    }

    /// A switch that stays in its place and goes back with the same press.
    /// `shows` is what it opens, so a press that did nothing cannot pass.
    func assertToggles(_ name: String, _ element: XCUIElement, shows: XCUIElement? = nil, startsOpen: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        guard let spot = spot(element, name, file: file, line: line) else { return }
        let verbs = startsOpen ? ["closes", "opens"] : ["opens", "closes"]
        assertSmooth("\(name) \(verbs[0])", back: spot.press, file: file, line: line, spot.press)
        if let shows { XCTAssertEqual(shows.exists, !startsOpen, "\(name) \(verbs[0])", file: file, line: line) }
        assertSmooth("\(name) \(verbs[1])", file: file, line: line, spot.press)
        if let shows { XCTAssertEqual(shows.exists, startsOpen, "\(name) \(verbs[1])", file: file, line: line) }
    }

    /// A choice of two, each on its own button. It ends on `from`.
    func assertSwitches(_ name: String, _ from: XCUIElement, _ to: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard let from = spot(from, name, file: file, line: line), let to = spot(to, name, file: file, line: line) else { return }
        from.press()
        Thread.sleep(forTimeInterval: 1)
        assertSmooth(name, back: from.press, file: file, line: line, to.press)
        from.press()
        Thread.sleep(forTimeInterval: 1)
    }
}

extension XCUICoordinate {
    /// A finger's tap, or the mouse's click.
    func press() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}
