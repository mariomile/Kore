import XCTest
@testable import Kore_Native

final class AgentActivityTests: XCTestCase {
    private func ns(_ text: String, _ range: NSRange) -> String { (text as NSString).substring(with: range) }

    func testParsesShowWriteAndReadAndSkipsOldOrBroken() {
        let log = """
        {"at":1000,"agent":"Mario's Claude","path":"a.md","kind":"show","passages":["one","two"]}
        {"at":2000,"agent":"MCP","client":"claude-code","path":"b.md","kind":"write","added":"  new line\\n\\nsecond"}
        {"at":3000,"agent":"Codex","path":"c.md","kind":"read","title":"C"}
        {"at":10,"agent":"Old","path":"d.md","kind":"show"}
        not json
        """
        let events = AgentActivity.parse(log, since: 500)
        XCTAssertEqual(events.map(\.kind), [.show, .write, .read])
        XCTAssertEqual(events[0].passages, ["one", "two"])
        XCTAssertEqual(events[1].agent, "Claude Code")
        XCTAssertEqual(events[1].lines, ["new line", "second"])
    }

    func testDisplayNames() {
        XCTAssertEqual(AgentActivity.displayName(agent: "MCP", client: nil), "Agent")
        XCTAssertEqual(AgentActivity.displayName(agent: "MCP", client: "local-agent-mode-x"), "Claude")
        XCTAssertEqual(AgentActivity.displayName(agent: "MCP", client: "some-tool"), "Some Tool")
        XCTAssertEqual(AgentActivity.displayName(agent: "Emily", client: "x"), "Emily")
    }

    func testPassageFoundThroughMarkdownSyntax() {
        let note = "# Plan\n\nThe **quick** brown fox\njumps over [the lazy](https://x.y) dog\n\n- [ ] ship it\n"
        let ranges = AgentActivity.passageRanges(in: note, passages: ["quick brown fox\njumps over the lazy dog", "- [ ] ship it"])
        XCTAssertEqual(ranges.count, 3)
        XCTAssertEqual(ns(note, ranges[0]), "quick** brown fox")
        XCTAssertEqual(ns(note, ranges[1]), "jumps over [the lazy](https://x.y) dog")
        XCTAssertEqual(ns(note, ranges[2]), "ship it")
    }

    func testLinesMatchInOrderNotEarlierLookAlikes() {
        let note = "ok\nfirst\nok\nsecond\n"
        let ranges = AgentActivity.passageRanges(in: note, passages: ["second\nok"])
        // "second" is found after its own position; "ok" has none after it.
        XCTAssertEqual(ranges.map { ns(note, $0) }, ["second"])
        let both = AgentActivity.passageRanges(in: note, passages: ["first\nok"])
        XCTAssertEqual(both.map(\.location), [3, 9])
    }

    func testNoMatchIsEmpty() {
        XCTAssertTrue(AgentActivity.passageRanges(in: "hello world", passages: ["absent words"]).isEmpty)
        XCTAssertTrue(AgentActivity.passageRanges(in: "hello", passages: ["a"]).isEmpty)
    }

    func testReadSinceReturnsOnlyCompleteLinesAndRestartsOnShrink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("activity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".kore"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent(AgentActivity.logPath)
        XCTAssertEqual(AgentActivity.read(root: root, since: 0).text, "")
        try "a\nb\npart".write(to: file, atomically: true, encoding: .utf8)
        let first = AgentActivity.read(root: root, since: 0)
        XCTAssertEqual(first.text, "a\nb\n")
        XCTAssertEqual(first.offset, 4)
        try "a\nb\npartial\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(AgentActivity.read(root: root, since: first.offset).text, "partial\n")
        try "x\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(AgentActivity.read(root: root, since: 99).text, "x\n")
    }

    func testAWritesLinesAreFoundInTheBodyOnly() {
        let note = "---\nBeta: one\n---\n# Plan\n\n---\n\n  - Beta on Monday\nBeta: one\n"
        let found = AgentActivity.lineRanges(in: note, lines: ["- Beta on Monday", "Beta: one", "---"])
        XCTAssertEqual(found.map { (note as NSString).substring(with: $0) }, ["  - Beta on Monday", "Beta: one"])
    }
}
