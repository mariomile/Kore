import XCTest

/// [DEBUG-2tap] A double tap on a word with the keyboard down, over and over:
/// how often another word is selected, and what moved the selection.
final class DoubleTapProbeTests: XCTestCase {
    func testDoubleTapOnAWord() throws {
        let env = ProcessInfo.processInfo.environment
        let vault = env["KORE_VAULT"] ?? "/nonexistent", trace = vault + "/../tap-trace.log"
        FileManager.default.createFile(atPath: trace, contents: nil)
        func log(_ line: String) {
            guard let file = FileHandle(forWritingAtPath: trace) else { return }
            file.seekToEndOfFile(); file.write(Data("[DEBUG-2tap] == \(line)\n".utf8)); try? file.close()
        }
        for (round, poll) in ["NO", "YES"].enumerated() {
            for attempt in 1...8 {
                let name = "Launch \(round)-\(attempt)"
                try "# Launch notes\n\nShip the beta to early readers this week.\n\nPricing stays simple and fair for everyone.\n\n- Write the announcement\n- Record the demo\n- Tell the waitlist\n\nThe launch date moves if the beta finds a blocker.\n"
                    .write(toFile: vault + "/Research/\(name).md", atomically: true, encoding: .utf8)
                let app = XCUIApplication()
                app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-tapTrace", trace, "-tapPoll", poll]
                app.launch()
                _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
                app.open(URL(string: "korenative://open?path=Research/Launch%20\(round)-\(attempt).md")!)
                let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
                if allow.waitForExistence(timeout: 2) { allow.tap() }
                Thread.sleep(forTimeInterval: 2.5)
                log("poll \(poll) attempt \(attempt)")
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 97, dy: 197)).doubleTap()
                Thread.sleep(forTimeInterval: 2.5)
                log("end of attempt")
                app.terminate()
            }
        }
    }
}
