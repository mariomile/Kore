import XCTest
@testable import Kore_Native

/// What agents wrote this week, on disk and in memory: an agent that keeps
/// writing one long note must cost its lines, not the note each time.
@MainActor
final class AgentInkFileTests: XCTestCase {
    private var root: URL!
    private let now = Int64(Date().timeIntervalSince1970 * 1000)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "ink-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        await AgentInkFile.settled()
        for url in [stored("jsonl"), stored("json")] { try? FileManager.default.removeItem(at: url) }
    }

    func testALongNoteWrittenAllDayIsKeptOnce() async throws {
        let writes = longNote(writes: 60)
        let note = try XCTUnwrap(writes.last?.after)
        AgentInk.shared.open(root)
        for write in writes { AgentInk.shared.record([write]) }
        await AgentInkFile.settled()
        XCTAssertLessThan(try Data(contentsOf: stored("jsonl")).count, note.utf8.count * 3)
        let read = await read()
        XCTAssertEqual(read, writes, "every write comes back")
        XCTAssertEqual(read.map(\.before), writes.map(\.before))
        XCTAssertEqual(read.map(\.after), writes.map(\.after))
    }

    func testTheWeekIsThereAtTheNextLaunch() async {
        let writes = longNote(writes: 3) + [write("New.md", 50, nil, "made"), write("Gone.md", 51, "gone", nil)]
        AgentInk.shared.open(root)
        AgentInk.shared.record(writes)
        await AgentInkFile.settled()
        AgentInk.shared.open(root.appending(path: "another"))
        XCTAssertEqual(AgentInk.shared.runs, [])
        AgentInk.shared.open(root)
        AgentInk.shared.record([write("Late.md", 52, nil, "while the file is read")])
        await loaded()
        XCTAssertEqual(AgentInk.shared.writes.map(\.seq), writes.map(\.seq) + [52])
        XCTAssertEqual(AgentInk.shared.runs(touching: "New.md").first?.kind(of: "New.md"), .added)
        XCTAssertEqual(AgentInk.shared.runs(touching: "Log.md").first?.kind(of: "Log.md"), .edited)
        XCTAssertEqual(AgentInk.shared.runs(touching: "Gone.md").first?.kind(of: "Gone.md"), .deleted)
        let afterwards = await read()
        XCTAssertEqual(afterwards.map(\.seq), writes.map(\.seq) + [52], "and what came meanwhile")
    }

    /// Kore kept them all in one array until December 2026.
    func testTheFileOfAnEarlierKoreIsTakenOver() async throws {
        let writes = longNote(writes: 4) + [write("Old.md", 90, nil, "x", at: now - AgentInk.weekMs - 1000)]
        let old = writes.map { write in
            ["path": write.path, "agent": write.agent, "atMs": write.atMs, "seq": write.seq].merging(
                ["why": write.why, "before": write.before, "after": write.after].compactMapValues { $0 as Any? }) { $1 }
        }
        try FileManager.default.createDirectory(at: stored("json").deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: old).write(to: stored("json"))
        let first = await read()
        XCTAssertEqual(first, Array(writes.prefix(4)), "but for what is over a week old")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stored("json").path))
        let second = await read()
        XCTAssertEqual(second, first)
    }

    func testALineCutShortLosesItselfAlone() async throws {
        let writes = longNote(writes: 3)
        let file = AgentInkFile(of: root)
        file.append([(writes[0], nil), (writes[1], writes[0])])
        await AgentInkFile.settled()
        let whole = try Data(contentsOf: stored("jsonl"))
        try (whole + Data("{\"path\":\"Cut".utf8)).write(to: stored("jsonl"))
        let read = await read()
        XCTAssertEqual(read, Array(writes.prefix(2)))
        file.append([(writes[2], read[1])])
        let again = await self.read()
        XCTAssertEqual(again, writes)
    }

    /// Without the line a text hangs on there are no right words to show.
    func testAWriteWhoseTextIsGoneIsLeftOut() async throws {
        let writes = longNote(writes: 2) + [write("Other.md", 70, nil, "other")]
        AgentInkFile(of: root).append([(writes[1], writes[0]), (writes[2], nil)])
        let read = await read()
        XCTAssertEqual(read, [writes[2]])
    }

    func testAnyTwoTextsComeBackAndGiveTheSameLines() {
        var random = SystemRandomNumberGenerator()
        let words = ["a", "è", "é", "👩‍👩‍👧", "\n", "\n", " ", "\r\n", "b", "\u{301}"]
        func text() -> String { (0..<Int.random(in: 0...12, using: &random)).map { _ in words.randomElement(using: &random)! }.joined() }
        for _ in 0..<3000 {
            let old = text() + text(), new = Bool.random() ? text() : String(old.prefix(4)) + text() + String(old.suffix(3))
            XCTAssertEqual(TextSplice(from: old, to: new).applied(to: old).map { Array($0.utf8) }, Array(new.utf8), "\(old.debugDescription) \(new.debugDescription)")
            var counts: [String: Int] = [:]
            for line in AgentInk.lines(old) { counts[line, default: 0] += 1 }
            let added = AgentInk.lines(new).filter { line in
                guard let left = counts[line], left > 0 else { return true }
                counts[line] = left - 1
                return false
            }
            XCTAssertEqual(AgentInk.addedLines(from: old, to: new).sorted(), added.sorted(), "\(old.debugDescription) \(new.debugDescription)")
        }
    }

    // MARK: Helpers

    /// An agent adding a line at a time to a note of some 60 KB.
    private func longNote(writes count: Int) -> [AgentWrite] {
        var text = (0..<800).map { "- line \($0) of a long log, with words like perché" }.joined(separator: "\n") + "\n"
        return (0..<count).map { step in
            let before = text
            text += "- step \(step)\n"
            return write("Log.md", step, before, text)
        }
    }

    private func write(_ path: String, _ seq: Int, _ before: String?, _ after: String?, at: Int64? = nil) -> AgentWrite {
        AgentWrite(path: path, agent: "Claude", why: "test", atMs: at ?? now - 600_000 + Int64(seq), seq: seq, before: before, after: after)
    }

    private func read() async -> [AgentWrite] {
        await withCheckedContinuation { done in
            AgentInkFile(of: root).read(since: now - AgentInk.weekMs) { done.resume(returning: $0) }
        }
    }

    /// What was asked of the disk is back on the main thread.
    private func loaded() async {
        await AgentInkFile.settled()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    private func stored(_ kind: String) -> URL {
        let name = Data(root.standardizedFileURL.path.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_").suffix(80)
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "AgentInk/\(name).\(kind)")
    }
}
