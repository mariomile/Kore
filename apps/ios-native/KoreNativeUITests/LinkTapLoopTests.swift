import XCTest

/// [DEBUG-d4y5] Throwaway: SEL-04's own double tap on a `[[link]]`, and a quick
/// double tap on a task's box, many times: every round once as the app is and
/// once with the fix (-KoreTapFix), so both meet the same runner.
final class LinkTapLoopTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: URL { URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent").deletingLastPathComponent().appendingPathComponent("tap-loop") }
    private var trace: URL { vault.appendingPathComponent("../tap-trace.log").standardizedFileURL }
    private var note: URL { vault.appendingPathComponent("Research/Gestures.md") }
    private var text: String { (try? String(contentsOf: note, encoding: .utf8)) ?? "" }

    /// Opens a fresh note with `body`, double taps at `point` and has `judge` name what happened.
    private func pass(_ name: String, rounds: Int, body: String, at point: CGVector, good: String, judge: () -> String) throws {
        try? FileManager.default.removeItem(at: vault)
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Research"), withIntermediateDirectories: true)
        try "# Wiki Link\n\nThe other note.\n".write(to: vault.appendingPathComponent("Research/Wiki Link.md"), atomically: true, encoding: .utf8)
        var count: [String: [String: Int]] = [:]
        for round in 1...rounds {
            for variant in round.isMultiple(of: 2) ? ["fixed", "tip"] : ["tip", "fixed"] {
                app.terminate()
                try? FileManager.default.removeItem(at: trace)
                try body.write(to: note, atomically: true, encoding: .utf8)
                app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-editor.textSize", "17", "-appearance.theme", "light",
                                       "-KoreDayTrace", trace.path, "-KoreTapFix", variant == "fixed" ? "YES" : "NO"]
                app.launch()
                _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
                app.open(URL(string: "korenative://open?path=Research/Gestures.md")!)
                let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
                if allow.waitForExistence(timeout: round == 1 ? 3 : 0.5) { allow.tap() }
                Thread.sleep(forTimeInterval: 2.5)
                app.coordinate(withNormalizedOffset: .zero).withOffset(point).doubleTap()
                Thread.sleep(forTimeInterval: 1)
                let verdict = judge()
                count[variant, default: [:]][verdict, default: 0] += 1
                print("TAPLOOP \(variant) \(name) \(round) \(verdict)")
                if verdict != good || round == 1 {
                    print("TAPLOOP \(variant) \(name) \(round) file: \(text.replacingOccurrences(of: "\n", with: "|"))")
                    for line in ((try? String(contentsOf: trace, encoding: .utf8)) ?? "").split(separator: "\n") where line.contains("tap") || line.contains("touch") {
                        print("TAPTRACE \(variant) \(name) \(round) \(line)")
                    }
                }
                print("TAPLOOP \(name) so far tip \(count["tip"] ?? [:]) fixed \(count["fixed"] ?? [:])")
            }
        }
    }

    private func link(_ name: String, rounds: Int) throws {
        let body = "# Gestures\n\nThe quick brown fox jumps.\n\nSay **bold** now, see [[Wiki Link]].\n\n- Write the announcement\n- Record the demo\n\n## Section heading\n\nLast paragraph ends here.\n"
        try pass(name, rounds: rounds, body: body, at: CGVector(dx: 163, dy: 228), good: "ok") {
            // SEL-04's own two checks: a keyboard, and the word typed over.
            guard app.keyboards.firstMatch.exists || app.buttons["format-bold"].firstMatch.exists else { return "OPENED" }
            app.typeText("Z")
            let end = Date.now.addingTimeInterval(4)
            while !text.contains("Z"), Date.now < end { Thread.sleep(forTimeInterval: 0.2) }
            return text.contains("[[Z Link]]") ? "ok" : "WRONG"
        }
    }

    func testCalm() throws { try link("calm", rounds: 20) }

    /// Open again = no toggle or two; done = one.
    func testBox() throws {
        try pass("box", rounds: 5, body: "# Gestures\n\n- [ ] Write the landing\n- [ ] Ship it\n", at: CGVector(dx: 30, dy: 197), good: "open") {
            Thread.sleep(forTimeInterval: 1.5)
            return text.contains("- [ ] Write the landing") ? "open" : text.contains("- [x] Write the landing") ? "done" : "OTHER"
        }
    }

    /// The same link with every core busy.
    func testZBusy() throws {
        let stop = Stop()
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
            Thread.detachNewThread {
                var value = 1.0
                while !stop.asked { for _ in 0..<1_000_000 { value = (value * 1.0000001).truncatingRemainder(dividingBy: 97) } }
            }
        }
        defer { stop.asked = true }
        try link("busy", rounds: 10)
    }
}
