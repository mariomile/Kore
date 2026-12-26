import XCTest
@testable import Kore_Native

/// Which agent wrote each line of a note, told by place and not by words, and
/// the blocks that wear one mark.
final class AgentBlocksTests: XCTestCase {
    private var seq = 0

    private func run(_ id: String, by agent: String = "Claude", why: String? = nil, _ writes: [(before: String?, after: String?)]) -> AgentRun {
        AgentRun(id: id, agent: agent, writes: writes.map {
            seq += 1
            return AgentWrite(path: "n.md", agent: agent, why: why, atMs: Int64(seq), seq: seq, before: $0.before, after: $0.after)
        })
    }

    private func blocks(_ runs: [AgentRun], in text: String) -> [AgentBlock] {
        LineWriters(runs, path: "n.md").carried(to: text).blocks(in: text)
    }

    /// Each block as its words, from its first line to its last.
    private func words(_ blocks: [AgentBlock], in text: String) -> [String] {
        blocks.map { (text as NSString).substring(with: $0.range) }
    }

    private func words(_ runs: [AgentRun], in text: String) -> [String] { words(blocks(runs, in: text), in: text) }

    // MARK: Runs

    func testAPropertyAnAgentChangedIsNoBlock() {
        let before = "---\ndescription: Old words\n---\n# Acme\n\nIntro\n"
        let after = "---\ndescription: New words\n---\n# Acme\n\nIntro\n"
        XCTAssertEqual(words([run("a", [(before, after)])], in: after), [])
        let more = after + "\n## Log\n- Called them\n"
        XCTAssertEqual(words([run("a", [(before, more)])], in: more), ["## Log\n- Called them"])
    }

    func testALineIsToldFromAnotherWithItsWords() {
        let before = "# Acme\n\nsame\nmine\n", after = "# Acme\n\nsame\nmine\n\n---\nsame\n"
        let found = blocks([run("a", [(before, after)])], in: after)
        XCTAssertEqual(found.map(\.range), [NSRange(location: (after as NSString).length - 5, length: 4)], "the last line, not the owner's that reads the same")
    }

    func testOneAgentsLinesInARowAreOneBlock() {
        let before = "# T\nmine\nend\n", after = "# T\none\n\n---\ntwo\nmine\nthree\nend\n"
        let claude = run("a", [(before, after)])
        XCTAssertEqual(words([claude], in: after), ["one\n\n---\ntwo", "three"], "a blank line or a rule does not part it")
        XCTAssertEqual(words([claude], in: "# T\none\n\n---\ntwo!\nmine\nthree\nend\n"), ["one", "three"], "a line edited here is the owner's")
        let windows = after.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(blocks([claude], in: windows).count, 2, "a file with CRLF breaks")
    }

    func testRunsOfOneAgentShareABlockAndTwoAgentsDoNot() {
        let start = "# T\n", half = "# T\none\n", more = "# T\none\ntwo\n", all = "# T\none\ntwo\nthree\n"
        let runs = [run("a", why: "First", [(start, half)]), run("b", why: "Then", [(half, more)]), run("c", by: "Codex", [(more, all)])]
        let found = blocks(runs.reversed(), in: all)
        XCTAssertEqual(words(found, in: all), ["one\ntwo", "three"])
        XCTAssertEqual(found.map(\.agent), ["Claude", "Codex"])
        XCTAssertEqual(found.map(\.runIds), [["a", "b"], ["c"]])
        XCTAssertEqual(found.map(\.why), ["First \u{00B7} Then", nil])
        XCTAssertEqual(found.map(\.atMs), [2, 3], "as of its latest line")
    }

    func testWhatChangedBetweenTwoWritesIsTheOwners() {
        let first = run("a", [("# T\n", "# T\none\n"), ("# T\none\nmine\n", "# T\none\nmine\ntwo\n")])
        XCTAssertEqual(words([first], in: "# T\none\nmine\ntwo\n"), ["one", "two"])
    }

    func testALineSeparatorInsideALineMovesNothing() {
        let after = "# T\nmine\u{2028}still mine\none\n"
        XCTAssertEqual(words([run("a", [("# T\nmine\u{2028}still mine\n", after)])], in: after), ["one"])
    }

    // MARK: Over the note's history

    func testHistoryNamesTheLinesNoRunWrote() {
        let text = "one\ntwo\nmine\nold\n"
        let ink = LineWriters([run("a", [("one\nmine\nold\n", text)])], path: "n.md").carried(to: text)
        let past = LineWriters(text) { index, _ in index == 2 ? nil : LineWriter(agent: "Claude", atMs: 9, source: .history) }
        let found = ink.over(past).blocks(in: text)
        XCTAssertEqual(words(found, in: text), ["one\ntwo", "old"])
        XCTAssertEqual(found.map(\.runIds), [["a"], []], "only the run can be undone")
    }

    private func kept(_ version: Int, _ author: String?, _ source: String?) -> CloudKeptVersion {
        CloudKeptVersion(id: version, path: "n.md", version: version, author: author, writtenAt: "2026-12-0\(version)T10:00:00Z", replacedAt: "", deleted: false, source: source)
    }
    private func live(_ version: Int, _ author: String?) -> CloudLiveVersion {
        CloudLiveVersion(version: version, author: author, device: nil, why: nil, writtenAt: "2026-12-0\(version)T10:00:00Z")
    }

    func testEachLineKeepsItsLastWriter() {
        let history = CloudNoteHistory(live: live(3, "Codex"), versions: [kept(2, "Claude", "a\nb\nc\n"), kept(1, nil, "a\n")])
        let found = LineWriters(history: history, agreed: (3, "a\nB\nc\n"))
        XCTAssertEqual(found.lines, ["a", "B", "c"])
        XCTAssertEqual(found.writers.map { $0?.agent }, [nil, "Codex", "Claude"])
        XCTAssertEqual(found.writers.map { $0?.atMs }, [nil, 1_796_292_000_000, 1_796_205_600_000], "when each was written")
        // Typed since, not yet in Kore Cloud: the owner's.
        XCTAssertEqual(found.carried(to: "new\na\nB\nc mine\n").writers.map { $0?.agent }, [nil, nil, "Codex", nil])
    }

    func testAWriterIsNeverGuessed() {
        func agents(_ history: CloudNoteHistory, _ agreed: (version: Int, source: String)?, in text: String? = nil) -> [String?] {
            let found = LineWriters(history: history, agreed: agreed)
            return (text.map { found.carried(to: $0) } ?? found).writers.map { $0?.agent }
        }
        // The oldest kept text is not the note's first: its lines have no known writer.
        XCTAssertEqual(agents(CloudNoteHistory(live: nil, versions: [kept(7, "Claude", "a\n")]), nil), [nil])
        // The note's first text is all its writer's.
        XCTAssertEqual(agents(CloudNoteHistory(live: live(1, "Claude"), versions: []), (1, "a\n")), ["Claude"])
        // This device is behind Kore Cloud: the newest writer is left out.
        let behind = CloudNoteHistory(live: live(3, "Claude"), versions: [kept(2, nil, "a\n"), kept(1, nil, "a\n")])
        XCTAssertEqual(agents(behind, (2, "a\n"), in: "a\nb\n"), [nil, nil])
        // A kept text that came without its words breaks the chain.
        let gap = CloudNoteHistory(live: nil, versions: [kept(3, "Claude", "a\nb\n"), kept(2, "Codex", nil), kept(1, nil, "a\n")])
        XCTAssertEqual(agents(gap, nil), [nil, nil])
    }

    // MARK: An open mark

    func testAnOpenMarkLightsAllThatItsUndoTakesBack() {
        let start = "# T\nmine\n", half = "# T\none\nmine\ntwo\n", all = "# T\none\nmine\ntwo\nthree\n"
        let found = blocks([run("a", [(start, half)]), run("b", [(half, all)])], in: all)
        XCTAssertEqual(words(found, in: all), ["one", "two\nthree"])
        func lit(_ index: Int) -> [String] {
            found.lit(with: found[index]).map { (all as NSString).substring(with: NSUnionRange($0.first, $0.last)) }
        }
        XCTAssertEqual(lit(0), ["one", "two"], "its run wrote elsewhere too, and not the last line")
        XCTAssertEqual(lit(1), ["one", "two\nthree"])
    }

    // MARK: While typing

    func testABlockMovesWithTheEditsAroundIt() {
        let text = "one\ntwo\nthree"
        let block = blocks([run("a", [("one", text)])], in: text)
        /// The agent's lines once `typed` stands in place of `range`.
        func moved(_ range: NSRange, _ typed: String) -> [String] {
            let next = (text as NSString).replacingCharacters(in: range, with: typed) as NSString
            return block.moved(by: range, to: typed).flatMap(\.lines).map { next.substring(with: $0.range) }
        }
        XCTAssertEqual(moved(NSRange(location: 0, length: 0), "x"), ["two", "three"], "typed above")
        XCTAssertEqual(moved(NSRange(location: 4, length: 0), "x"), ["xtwo", "three"], "typed at the line's start")
        XCTAssertEqual(moved(NSRange(location: 4, length: 0), "\n"), ["two", "three"], "a line break there pushes it down")
        XCTAssertEqual(moved(NSRange(location: 7, length: 0), "\n"), ["two", "three"], "one at its end leaves it")
        XCTAssertEqual(moved(NSRange(location: 5, length: 1), "xx"), ["txxo", "three"], "typed inside")
        XCTAssertEqual(moved(NSRange(location: 2, length: 4), ""), ["o", "three"], "what is left of it, joined to the line above")
        XCTAssertEqual(moved(NSRange(location: 4, length: 4), ""), ["three"], "deleted whole")
        XCTAssertEqual(moved(NSRange(location: 3, length: 10), ""), [], "both deleted")
    }

    func testTheLineUnderThePointer() {
        let text = "mine\none\n\ntwo\n"
        let found = blocks([run("a", [("mine\n", text)])], in: text)
        func at(_ words: String) -> LineWriter? {
            found.line(in: (text as NSString).lineRange(for: (text as NSString).range(of: words)))?.line.writer
        }
        XCTAssertNil(at("mine"))
        XCTAssertEqual(at("one")?.agent, "Claude")
        XCTAssertEqual(at("two")?.agent, "Claude")
        XCTAssertNil(found.line(in: NSRange(location: 9, length: 1)), "nor a blank line inside the block")
    }

    @MainActor
    func testOnlyTheLatestReadingCounts() async {
        let reader = AgentBlockReader(path: "n.md")
        let first = run("a", [("", "one\n")])
        var read: [[String]] = []
        let done = expectation(description: "read")
        reader.read("one\n", runs: [first], others: []) { _ in XCTFail("a newer reading came") }
        reader.read("one\ntwo\n", runs: [first], others: []) { read.append(self.words($0, in: "one\ntwo\n")); done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(read, [["one"]])
    }
}
