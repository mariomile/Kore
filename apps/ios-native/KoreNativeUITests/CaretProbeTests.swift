import XCTest

/// Throwaway: where a tap and the first keys go in a short note.
final class CaretProbeTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func testWhereTheFirstKeysGo() throws {
        let vault = try XCTUnwrap(env["KORE_VAULT"]) + "-caret", log = try XCTUnwrap(env["KORE_SHOTS"]) + "/caret-log.txt"
        try? FileManager.default.createDirectory(atPath: vault, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log, contents: nil)
        continueAfterFailure = true
        let notes = ["three": "# Note 03\n\nWritten on the phone.\n", "title": "# Note 03\n", "plain": "Written on the phone.\n"]
        // Window points. `element` is XCUITest's own tap on the text view, the control.
        let title = CGPoint(x: 60, y: 153), under = CGPoint(x: 200, y: 466)
        var cases: [(kind: String, spot: String, taps: [CGPoint], wait: Double, slow: String)] = [("three", "element", [], 0, "0")]
        for slow in ["0", "0.8"] {
            for wait in [0.0, 1.5] {
                for kind in ["three", "title", "plain"] { cases.append((kind, "under", [under], wait, slow)) }
            }
        }
        for kind in ["three", "title", "plain"] { cases.append((kind, "just under", [CGPoint(x: 60, y: kind == "title" ? 200 : 255)], 0, "0")) }
        for kind in ["three", "title"] {
            cases.append((kind, "margin", [CGPoint(x: 5, y: title.y)], 0, "0"))
            cases.append((kind, "first letter", [CGPoint(x: 19, y: title.y)], 0, "0"))
            cases.append((kind, "under, then margin", [under, CGPoint(x: 5, y: title.y)], 1.5, "0"))
        }
        var wrong: [String] = []
        for (index, probe) in cases.enumerated() {
            // A new name each time: the caret is kept by path.
            let name = "Case \(index + 1)", path = "\(vault)/\(name).md"
            let body = notes[probe.kind]!.replacingOccurrences(of: "Note 03", with: name)
            try body.write(toFile: path, atomically: true, encoding: .utf8)
            let label = "\(name): \(probe.kind), tap \(probe.spot), wait \(probe.wait), focus slowed by \(probe.slow) s"
            say(label, in: log)
            app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.smoothCaret", "YES", "-KoreCaretLog", log, "-KoreSlowFocus", probe.slow,
                                   "-KoreStartURL", "korenative://open?path=" + "\(name).md".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!]
            app.launch()
            let editor = app.textViews.firstMatch
            guard editor.waitForExistence(timeout: 15) else { say("  NO EDITOR", in: log); wrong.append(label); continue }
            Thread.sleep(forTimeInterval: 2)
            say("  the text view is at \(editor.frame)", in: log)
            if probe.taps.isEmpty { editor.tap() }
            for (at, point) in probe.taps.enumerated() {
                if at > 0 { Thread.sleep(forTimeInterval: 1.5) }
                say("  finger at \(point)", in: log)
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            }
            Thread.sleep(forTimeInterval: probe.wait)
            guard app.keyboards.firstMatch.waitForExistence(timeout: 5) else { say("  NO KEYBOARD", in: log); wrong.append(label); app.terminate(); continue }
            app.typeText("zq zq")
            var saved = body
            for _ in 0..<10 where !saved.contains("zq zq") {
                Thread.sleep(forTimeInterval: 0.5)
                saved = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            }
            let isWrong = probe.spot.contains("under") && !probe.spot.contains("margin")
                ? !saved.trimmingCharacters(in: .newlines).hasSuffix("zq zq") : saved.hasPrefix("zq zq")
            say("  \(isWrong ? "WRONG" : "ok") \(saved.debugDescription)", in: log)
            // The control is expected to land in the corner.
            if isWrong, probe.spot != "element" { wrong.append(label) }
            app.terminate()
        }
        XCTAssertEqual(wrong, [])
    }

    private func say(_ line: String, in log: String) {
        guard let handle = FileHandle(forWritingAtPath: log) else { return }
        handle.seekToEndOfFile()
        handle.write((line + "\n").data(using: .utf8)!)
        try? handle.close()
    }
}
