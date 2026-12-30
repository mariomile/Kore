import XCTest

/// Temporary: how often a tap right after a change of tab is lost, and where it went.
final class LostTapProbeTests: KoreFlowTestCase {
    func testLostTaps() throws {
        for index in 0..<4 { try write("# Note \(index)\n\nWords.\n", to: "Trips/n\(index).md") }
        continueAfterFailure = true
        for round in 0..<68 {
            let still = false, cure = round % 2 + 1
            let file = NSTemporaryDirectory() + "touch-\(round).txt"
            try? FileManager.default.removeItem(atPath: file)
            launch(["-KoreTouchProbe", file, "-KoreTouchProbeStill", still ? "YES" : "NO", "-KoreTouchProbeCure", "\(cure)"], theme: scheme)
            app.buttons["Notes"].firstMatch.tap()
            app.buttons["New note"].firstMatch.tap()
            let opened = app.keyboards.firstMatch.waitForExistence(timeout: 6)
            var line = String(format: "PROBE %02d cure \(cure) opened \(opened)", round)
            let home = app.buttons["Search notes"].firstMatch.isHittable
            line += " home \(home)"
            if !opened || round < 2 {
                let seen = (try? String(contentsOfFile: file, encoding: .utf8)) ?? "no file"
                line += " | " + seen.replacingOccurrences(of: "\n", with: " | ")
            }
            XCTFail(line)
            app.terminate()
        }
    }

    func sweepEveryDelay() throws {
        for index in 0..<4 { try write("# Note \(index)\n\nWords.\n", to: "Trips/n\(index).md") }
        continueAfterFailure = true
        let file = NSTemporaryDirectory() + "sweep.txt"
        try? FileManager.default.removeItem(atPath: file)
        launch(["-KoreTouchProbe", file, "-KoreTouchProbeSweep", "YES"], theme: scheme)
        let seen = { (try? String(contentsOfFile: file, encoding: .utf8)) ?? "" }
        let end = Date.now.addingTimeInterval(700)
        while !seen().contains("sweep over"), Date.now < end { Thread.sleep(forTimeInterval: 5) }
        let lines = seen().split(separator: "\n").filter { $0.contains("sweep") }
        for part in stride(from: 0, to: lines.count, by: 19) {
            XCTFail("PROBE sweep \(part) | " + lines[part..<min(part + 19, lines.count)].joined(separator: " | "))
        }
    }
}
