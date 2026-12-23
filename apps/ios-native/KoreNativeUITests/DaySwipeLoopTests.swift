import XCTest

/// [DEBUG-d4y5] Throwaway: type on a day, swipe to the next one, many times.
/// The app's own trace says whether the page turned, so asking is not part
/// of the judging. Three ways, in turn:
///   quiet  nothing asks the app anything after the swipe
///   asks   the gate's own way: the test keeps asking for the strip's day
///   light  as `asks`, with a short note on today instead of the long post
final class DaySwipeLoopTests: XCTestCase {
    private let app = XCUIApplication()
    private var vault: URL!
    private var trace: URL { vault.appendingPathComponent("../day-trace.log").standardizedFileURL }

    override func setUp() { continueAfterFailure = true }

    private func start(long: Bool) throws {
        app.terminate()
        let env = ProcessInfo.processInfo.environment
        vault = URL(fileURLWithPath: env["KORE_VAULT"] ?? "/nonexistent").deletingLastPathComponent().appendingPathComponent("day-loop")
        try? FileManager.default.removeItem(at: vault)
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("daily"), withIntermediateDirectories: true)
        var post = ["- **Ada Lovelace** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/1) [[X posts]]", ""]
        for n in 1...(long ? 30 : 1) {
            post += ["  > ### Phase \(n) (Audit)", "  > Agents read the codebase before they edit it, and keep a short record of what they found there.",
                     "  > #### \(n). Shape the codebase", "  > - Read `AGENTS.md` first", "  >"]
        }
        try post.joined(separator: "\n").write(to: file(0), atomically: true, encoding: .utf8)
        for days in [-2, -1, 1, 2] { try "- A short day\n- The line under it\n".write(to: file(days), atomically: true, encoding: .utf8) }
        app.launchArguments = ["-KoreVaultPath", vault.path, "-list.openOnFolders", "NO", "-appearance.theme", "light", "-KoreDayTrace", trace.path]
        app.launch()
        _ = app.buttons["Daily"].firstMatch.waitForExistence(timeout: 15)
        Thread.sleep(forTimeInterval: 2)
    }

    private func date(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) ?? .now }

    private func file(_ offset: Int) -> URL {
        let name = Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day().format(date(offset))
        return vault.appendingPathComponent("daily/\(name).md")
    }

    private func lines() -> [Substring] { ((try? String(contentsOf: trace, encoding: .utf8)) ?? "").split(separator: "\n") }

    /// Whether the trace gets a line with `text` after its first `from` lines.
    private func traced(_ text: String, after from: Int, within timeout: Double) -> Bool {
        let end = Date.now.addingTimeInterval(timeout)
        repeat {
            if lines().dropFirst(from).contains(where: { $0.contains(text) }) { return true }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date.now < end
        return false
    }

    /// The gate's question, for up to 3 seconds: how long it took, nil for never.
    private func strip(on offset: Int) -> Double? {
        let label = date(offset).formatted(date: .complete, time: .omitted)
        let day = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        let start = Date.now
        guard day.waitForExistence(timeout: 3) else { return nil }
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: day)
        return XCTWaiter.wait(for: [selected], timeout: 3) == .completed ? Date.now.timeIntervalSince(start) : nil
    }

    /// One round: two days back, a tap, some words, a swipe on.
    private func round(_ load: String, _ round: Int, _ way: String) throws {
        try start(long: way != "light")
        let asks = way != "quiet"
        for day in [-1, -2] {
            let from = lines().count
            app.swipeRight(velocity: .fast)
            let turned = traced("rested \(day) ", after: from, within: 6)
            let answer = asks ? strip(on: day) : 0
            if !turned || answer == nil { print("DAYLOOP \(load) \(way) \(round) back to \(day): turned=\(turned) strip=\(answer.map { "\($0)" } ?? "NO")") }
        }
        Thread.sleep(forTimeInterval: 1)
        var from = lines().count
        // Under the note's two lines, where the gate's tap lands.
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 201, dy: 437)).tap()
        let keyboard = traced("KeyboardDidShow", after: from, within: 8)
        guard keyboard else {
            print("DAYLOOP \(load) \(way) \(round) NOKEYBOARD")
            lines().dropFirst(from).forEach { print("DAYTRACE \(load) \(way) \(round) \($0.prefix(400))") }
            return
        }
        app.typeText(" with words")
        from = lines().count
        app.swipeLeft(velocity: .fast)
        let answer = asks ? strip(on: -1) : 0
        let turned = traced("rested -1 ", after: from, within: 6)
        let since = lines().dropFirst(from)
        let stalls = since.filter { $0.contains("stall") }.compactMap { Int($0.split(separator: " ").dropLast().last ?? "") }
        print("DAYLOOP \(load) \(way) \(round) \(turned ? "TURNED" : "STAYED") strip=\(answer.map { String(format: "%.1f", $0) } ?? "NO") stalls=\(stalls)")
        if !turned || answer == nil || round == 1 {
            since.forEach { print("DAYTRACE \(load) \(way) \(round) \($0.prefix(400))") }
        }
    }

    private func pass(_ load: String, rounds: Int) throws {
        let ways = ["quiet", "asks", "light"]
        for number in 1...rounds {
            for turn in 0..<3 { try round(load, number, ways[(number + turn) % 3]) }
        }
    }

    func testCalm() throws { try pass("calm", rounds: 10) }

    /// The same with half the cores taken. Runs last: a round that dies here
    /// can leave its threads running.
    func testZBusy() throws {
        let stop = Stop()
        for _ in 0..<max(1, ProcessInfo.processInfo.activeProcessorCount / 2) {
            Thread.detachNewThread {
                var value = 1.0
                while !stop.asked {
                    for _ in 0..<1_000_000 { value = (value * 1.0000001).truncatingRemainder(dividingBy: 97) }
                }
            }
        }
        defer { stop.asked = true }
        try pass("busy", rounds: 5)
    }
}

final class Stop: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var asked: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
