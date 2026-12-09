import XCTest

/// A long note (properties, ~150 lines of bullets with date pills, nested and
/// numbered lists, headings, wiki links, a link card) scrolled down to the
/// end and back up, by drags and by flings. The app's scroll probe writes
/// every frame to a file; the test fails on a jump nobody's finger made, on a
/// reload or rebuild of the note, and on a blank stretch inside the text
/// (device feedback on 0.2.3, bench/feedback/2026-12-09/scroll-jump).
/// Vault: bench/make-scroll-vault.py.
///
///     KORE_VAULT=<vault> xcodebuild test-without-building \
///       -only-testing:KoreNativeUITests/EditorScrollTests
final class EditorScrollTests: XCTestCase {
    let app = XCUIApplication()

    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var vault: String { env["KORE_VAULT"] ?? "/nonexistent" }
    private var probe: String { vault + "/.scroll-probe.log" }

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.removeItem(atPath: probe)
        app.launchArguments = ["-KoreVaultPath", vault, "-list.openOnFolders", "NO", "-editor.textSize", "17",
                               "-KoreScrollProbe", "YES", "-KoreScrollProbeFile", probe,
                               // Sync's "this note changed" every 2 s, as Kore Cloud retrying a 500.
                               "-KoreScrollProbeSyncPath", "Projects/Flat Hunt.md"]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 10)
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func open(_ path: String) {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? path
        app.open(URL(string: "korenative://open?path=\(encoded)")!)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        Thread.sleep(forTimeInterval: 2)
    }

    private func drag(_ editor: XCUIElement, up: Bool, fast: Bool) {
        let a = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.75 : 0.3))
        let b = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.3 : 0.75))
        a.press(forDuration: 0.02, thenDragTo: b, withVelocity: fast ? .fast : .slow, thenHoldForDuration: fast ? 0 : 0.1)
    }

    private func value(_ key: String, in line: String) -> Double? {
        guard let r = line.range(of: key + "=") else { return nil }
        return Double(line[r.upperBound...].prefix { "-0123456789.".contains($0) })
    }

    func testLongNoteScrollsWithoutJumpsOrGaps() throws {
        // The note is open when its editor shows it (a second try if the
        // first link landed while the app was still starting).
        func shown() -> XCUIElement? {
            app.textViews.allElementsBoundByIndex.first { $0.frame.width > 0 && (($0.value as? String)?.contains("Flat Hunt") ?? false) }
        }
        open("Projects/Flat Hunt.md")
        if shown() == nil { open("Projects/Flat Hunt.md") }
        let editor = try XCTUnwrap(shown(), "the long note opened")

        // Down by slow drags, as when reading, then by flings, then back up.
        for _ in 0..<8 { drag(editor, up: true, fast: false) }
        // Mid-note, sync really changes the note (at its end) once.
        let file = vault + "/Projects/Flat Hunt.md"
        let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        try? (text + "- Added by sync at the end\n").write(toFile: file, atomically: true, encoding: .utf8)
        Thread.sleep(forTimeInterval: 2.5)
        drag(editor, up: true, fast: false)
        for _ in 0..<6 { drag(editor, up: true, fast: true); Thread.sleep(forTimeInterval: 0.6) }
        for _ in 0..<12 { drag(editor, up: false, fast: true); Thread.sleep(forTimeInterval: 0.6) }
        for _ in 0..<6 { drag(editor, up: false, fast: false) }
        Thread.sleep(forTimeInterval: 1.5)

        let lines = ((try? String(contentsOfFile: probe, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        let ticks = lines.filter { $0.contains("scroll_tick") }
        XCTAssertGreaterThan(ticks.count, 50, "the probe saw the scroll")

        // Nobody's finger moved it: a jump.
        // (Opening the note settles the inset under the bar: not a jump.)
        let opened = lines.lastIndex { $0.contains("scroll_note_load") && $0.contains("Flat Hunt") && $0.contains("offset=0.0") } ?? 0
        let firstTick = lines.firstIndex { $0.contains("scroll_tick") && $0.contains("tracking=1") } ?? opened
        let jumps = lines[firstTick...].filter { $0.contains("scroll_offset_jump") && $0.contains("tracking=0 decel=0") }
        XCTAssertTrue(jumps.isEmpty, "offset jumps:\n" + jumps.prefix(10).joined(separator: "\n"))

        // The note is built once and loaded once, plus once for the real
        // change; every other notice (nothing changed) is ignored.
        let loads = lines.filter { $0.contains("scroll_note_load") && $0.contains("Flat Hunt") }
        XCTAssertEqual(loads.count, 2, "loads:\n" + loads.joined(separator: "\n"))
        XCTAssertGreaterThan(lines.filter { $0.contains("scroll_disk_change_ignored") }.count, 10)
        XCTAssertEqual(lines.filter { $0.contains("scroll_make_view") && $0.contains("Flat Hunt") }.count, 1)

        // No blank stretch inside the text (two body lines are about 50pt).
        let gappy = ticks.filter { (value("gap", in: $0) ?? 0) >= 60 }
        XCTAssertTrue(gappy.isEmpty, "blank gaps:\n" + gappy.prefix(8).joined(separator: "\n"))

        // The page height settles: it never swings by more than a screen mid-scroll.
        let swings = lines.filter { line in
            guard line.contains("scroll_content_size"), line.contains("tracking=1") else { return false }
            let nums = line.split(separator: " ").compactMap { Double($0) }
            return nums.count >= 2 && abs(nums[1] - nums[0]) > 400
        }
        XCTAssertTrue(swings.isEmpty, "content size swings:\n" + swings.prefix(5).joined(separator: "\n"))

        // Back at the top.
        let last = ticks.last.flatMap { value("offset", in: $0) } ?? 999
        XCTAssertLessThan(last, 50, "ends at the top")
    }
}
