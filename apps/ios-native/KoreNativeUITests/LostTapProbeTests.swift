import XCTest

/// Temporary: how often a tap right after a change of tab is lost, and where it went.
final class LostTapProbeTests: KoreFlowTestCase {
    func testLostTaps() throws {
        for index in 0..<4 { try write("# Note \(index)\n\nWords.\n", to: "Trips/n\(index).md") }
        continueAfterFailure = true
        for round in 0..<50 {
            let still = round % 2 == 1
            let file = NSTemporaryDirectory() + "touch-\(round).txt"
            try? FileManager.default.removeItem(atPath: file)
            launch(["-KoreTouchProbe", file, "-KoreTouchProbeStill", still ? "YES" : "NO"], theme: scheme)
            app.buttons["Notes"].firstMatch.tap()
            let new = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 364, dy: 88))
            new.tap()
            let opened = app.keyboards.firstMatch.waitForExistence(timeout: 6)
            var line = String(format: "PROBE %02d still \(still) opened \(opened)", round)
            let home = app.buttons["Search notes"].firstMatch.isHittable
            line += " home \(home)"
            if !opened || round < 4 {
                let seen = (try? String(contentsOfFile: file, encoding: .utf8)) ?? "no file"
                line += " | " + seen.replacingOccurrences(of: "\n", with: " | ")
            }
            XCTFail(line)
            app.terminate()
        }
    }
}
