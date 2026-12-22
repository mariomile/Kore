import XCTest

/// [DEBUG-d4y5] Throwaway: tap, type, swipe to the next day, many times, with
/// the app's trace of every one that does not turn the page.
final class DaySwipeLoopTests: XCTestCase {
    private let app = XCUIApplication()
    private var vault: URL!
    private var trace: URL { vault.appendingPathComponent("../day-trace.log").standardizedFileURL }

    override func setUp() { continueAfterFailure = true }

    /// The gate's own vault, fresh, with today's long post beside the short days.
    private func start() throws {
        app.terminate()
        let env = ProcessInfo.processInfo.environment
        vault = URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent").deletingLastPathComponent().appendingPathComponent("day-loop")
        try? FileManager.default.removeItem(at: vault)
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("daily"), withIntermediateDirectories: true)
        var post = ["- **Ada Lovelace** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/1) [[X posts]]", ""]
        for n in 1...30 {
            post += ["  > ### Phase \(n) (Audit)", "  > Agents read the codebase before they edit it, and keep a short record of what they found there.",
                     "  > #### \(n). Shape the codebase", "  > - Read `AGENTS.md` first", "  >"]
        }
        try post.joined(separator: "\n").write(to: file(0), atomically: true, encoding: .utf8)
        for days in [-2, -1, 1, 2] { try "- A short day\n".write(to: file(days), atomically: true, encoding: .utf8) }
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-appearance.theme", "light", "-KoreDayTrace", trace.path]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func date(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) ?? .now }

    private func file(_ offset: Int) -> URL {
        let name = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(date(offset))
        return vault.appendingPathComponent("daily/\(name).md")
    }

    /// Seconds until the strip has `offset` selected, nil after `timeout`.
    private func selected(_ offset: Int, within timeout: Double) -> Double? {
        let label = date(offset).formatted(date: .complete, time: .omitted)
        let day = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        let start = Date.now
        while Date.now.timeIntervalSince(start) < timeout {
            if day.exists, day.isSelected { return Date.now.timeIntervalSince(start) }
        }
        return nil
    }

    private func lines() -> [Substring] { ((try? String(contentsOf: trace, encoding: .utf8)) ?? "").split(separator: "\n") }

    /// The gate's own steps: back to the short day, tap, type, swipe on.
    private func pass(_ name: String, rounds: Int) throws {
        var red = 0, ran = 0
        for round in 1...rounds {
            try start()
            app.swipeRight(velocity: .fast)
            guard selected(-1, within: 6) != nil else { print("DAYLOOP \(name) \(round) lost: first swipe"); continue }
            app.swipeRight(velocity: .fast)
            guard selected(-2, within: 6) != nil else { print("DAYLOOP \(name) \(round) lost: second swipe"); continue }
            Thread.sleep(forTimeInterval: 1)
            let text = app.textViews.allElementsBoundByIndex.first { $0.exists && app.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            guard let text else { print("DAYLOOP \(name) \(round) lost: no page"); continue }
            let frame = text.frame
            text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1)
            let from = lines().count
            app.typeText(" with words")
            app.swipeLeft(velocity: .fast)
            ran += 1
            let took = selected(-1, within: 3)
            let late = took == nil ? selected(-1, within: 4) : nil
            let verdict = took.map { String(format: "ok %.2f", $0) } ?? late.map { String(format: "LATE %.2f", 3 + $0) } ?? "RED"
            print("DAYLOOP \(name) \(round) \(verdict) keyboard=\(app.keyboards.element.exists) text=\(frame)")
            if took == nil || round <= 2 {
                red += took == nil ? 1 : 0
                lines().dropFirst(from).forEach { print("DAYTRACE \(name) \(round) \($0)") }
                if let dir = ProcessInfo.processInfo.environment["KORE_SHOTS"] {
                    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/dayloop-\(name)-\(round).png"))
                }
            }
        }
        XCTAssertEqual(red, 0, "\(name): \(red) of \(ran) swipes while typing did not turn the page")
        XCTAssertGreaterThan(ran, rounds / 2, "\(name): enough rounds got to the swipe")
    }

    func testCalm() throws { try pass("calm", rounds: 25) }

    /// The same on a runner with every core busy.
    func testBusy() throws {
        let stop = Stop()
        for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
            Thread.detachNewThread {
                var value = 1.0
                while !stop.asked {
                    for _ in 0..<1_000_000 { value = (value * 1.0000001).truncatingRemainder(dividingBy: 97) }
                }
            }
        }
        defer { stop.asked = true }
        try pass("busy", rounds: 20)
    }
}

private final class Stop: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var asked: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
