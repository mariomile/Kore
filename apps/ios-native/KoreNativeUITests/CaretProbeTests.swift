import XCTest

/// Throwaway: where a tap and the first keys go in a short note.
final class CaretProbeTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func testWhereTheFirstKeysGo() throws {
        let vault = try XCTUnwrap(env["KORE_VAULT"]) + "-caret", log = try XCTUnwrap(env["KORE_SHOTS"]) + "/caret-log.txt"
        try? FileManager.default.createDirectory(atPath: vault, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log, contents: nil)
        let notes = [("three", "# Note 03\n\nWritten on the phone.\n"), ("title", "# Note 03\n"), ("plain", "Written on the phone.\n")]
        var wrong: [String] = [], round = 0
        for slow in ["0", "0.8"] {
            for (kind, text) in notes {
                for spot in ["under", "words"] {
                    for wait in [0.0, 1.5] {
                        round += 1
                        // A new name each time: the caret is kept by path.
                        let name = "Case \(round)", path = "\(vault)/\(name).md"
                        let body = text.replacingOccurrences(of: "Note 03", with: name)
                        try body.write(toFile: path, atomically: true, encoding: .utf8)
                        let title = "\(name): \(kind), tap \(spot), wait \(wait), focus slowed by \(slow) s"
                        say(title, in: log)
                        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.smoothCaret", "YES", "-KoreCaretLog", log, "-KoreSlowFocus", slow,
                                               "-KoreStartURL", "korenative://open?path=" + "\(name).md".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!]
                        app.launch()
                        let editor = app.textViews.firstMatch
                        XCTAssertTrue(editor.waitForExistence(timeout: 15))
                        Thread.sleep(forTimeInterval: 2)
                        if spot == "under" { editor.tap() } else {
                            let y: CGFloat = kind == "three" ? 232 : kind == "title" ? 153 : 200
                            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: y)).tap()
                        }
                        Thread.sleep(forTimeInterval: wait)
                        app.typeText("zq zq")
                        var saved = body
                        for _ in 0..<10 where !saved.contains("zq zq") {
                            Thread.sleep(forTimeInterval: 0.5)
                            saved = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
                        }
                        let isWrong = spot == "under" ? !saved.trimmingCharacters(in: .newlines).hasSuffix("zq zq") : saved.hasPrefix("zq zq") && kind != "plain"
                        say("  \(isWrong ? "WRONG" : "ok") \(saved.debugDescription)", in: log)
                        if isWrong { wrong.append(title) }
                        app.terminate()
                    }
                }
            }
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
