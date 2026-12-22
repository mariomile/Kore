import XCTest

/// [DEBUG-d4y5] Throwaway: SEL-04's own double tap on a `[[link]]`, many
/// times, on whichever app is installed (KORE_VARIANT names it).
final class LinkTapLoopTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func pass(_ load: String, rounds: Int) throws {
        let variant = env["KORE_VARIANT"] ?? "?"
        let vault = URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent").deletingLastPathComponent().appendingPathComponent("tap-loop")
        let trace = vault.appendingPathComponent("../tap-trace.log").standardizedFileURL
        let note = vault.appendingPathComponent("Research/Gestures.md")
        try? FileManager.default.removeItem(at: vault)
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Research"), withIntermediateDirectories: true)
        try "# Wiki Link\n\nThe other note.\n".write(to: vault.appendingPathComponent("Research/Wiki Link.md"), atomically: true, encoding: .utf8)
        let body = "# Gestures\n\nThe quick brown fox jumps.\n\nSay **bold** now, see [[Wiki Link]].\n\n- Write the announcement\n- Record the demo\n\n## Section heading\n\nLast paragraph ends here.\n"
        var count: [String: Int] = [:]
        for round in 1...rounds {
            app.terminate()
            try? FileManager.default.removeItem(at: trace)
            try body.write(to: note, atomically: true, encoding: .utf8)
            app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", "light",
                                   "-KoreDayTrace", trace.path, "-KoreTapFix", variant == "tipfixed" ? "YES" : "NO"]
            app.launch()
            _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
            app.open(URL(string: "korenative://open?path=Research/Gestures.md")!)
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
            if allow.waitForExistence(timeout: round == 1 ? 3 : 0.5) { allow.tap() }
            Thread.sleep(forTimeInterval: 2.5)
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 163, dy: 228)).doubleTap()
            Thread.sleep(forTimeInterval: 1)
            // SEL-04's own two checks: a keyboard, and the word typed over.
            var verdict = "OPENED"
            if app.keyboards.firstMatch.exists || app.buttons["format-bold"].firstMatch.exists {
                app.typeText("Z")
                let end = Date.now.addingTimeInterval(4)
                var text = ""
                repeat { text = (try? String(contentsOf: note, encoding: .utf8)) ?? ""; Thread.sleep(forTimeInterval: 0.2) } while !text.contains("Z") && Date.now < end
                verdict = text.contains("[[Z Link]]") ? "ok" : "WRONG"
                if verdict == "WRONG" { print("TAPLOOP \(variant) \(load) \(round) file: \(text.replacingOccurrences(of: "\n", with: "|"))") }
            }
            count[verdict, default: 0] += 1
            print("TAPLOOP \(variant) \(load) \(round) \(verdict)")
            if verdict != "ok" || round == 1 {
                for line in ((try? String(contentsOf: trace, encoding: .utf8)) ?? "").split(separator: "\n") where line.contains("tap") || line.contains("touch") {
                    print("TAPTRACE \(variant) \(load) \(round) \(line)")
                }
                if let dir = env["KORE_SHOTS"] {
                    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/taploop-\(variant)-\(load)-\(round).png"))
                }
            }
        }
        print("TAPLOOP \(variant) \(load) TOTAL \(count)")
    }

    func testCalm() throws { try pass("calm", rounds: 16) }

    /// The same with every core busy.
    func testBusy() throws {
        let stop = Stop()
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
            Thread.detachNewThread {
                var value = 1.0
                while !stop.asked { for _ in 0..<1_000_000 { value = (value * 1.0000001).truncatingRemainder(dividingBy: 97) } }
            }
        }
        defer { stop.asked = true }
        try pass("busy", rounds: 10)
    }
}
