import XCTest
@testable import Kore_Native

/// What agents wrote is in the vault's history under their names, with the
/// reason they gave, and comes back from it as ink. Each case is a real Git
/// repository in a temporary folder.
@MainActor
final class AgentCommitsTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try XCTSkipUnless(NoteGit.available, "Git is needed for the backup")
        root = FileManager.default.temporaryDirectory.appending(path: "agent-commits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        git("init", "-q")
        git("config", "user.name", "Ada")
        git("config", "user.email", "ada@example.invalid")
        write(".gitignore", ".kore/\n")
        write("Plan.md", "# Plan\n\nBeta on Friday\n")
        write("Mine.md", "# Mine\n")
        backUp()
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: Into the history

    func testAnAgentsNotesAreCommittedUnderItsNameWithItsReason() throws {
        write("Plan.md", "# Plan\n\nBeta on Friday\nBook the demo room\n")
        write("Mine.md", "# Mine\nTyped by Ada\n")
        journal(["Claude Code", "The demo needs a room", "Plan.md"])
        backUp()

        XCTAssertEqual(git("log", "-2", "--format=%an <%ae>|%cn|%s|%(trailers:key=Kore-Agent,valueonly)%(trailers:key=Kore-Why,valueonly)").components(separatedBy: "\n").filter { !$0.isEmpty },
                       ["Ada <ada@example.invalid>|Ada|Update Mine|", "Claude Code <claude-code@agents.kore>|Ada|Update Plan|Claude Code", "The demo needs a room"])
        XCTAssertEqual(git("show", "--format=", "--name-only", "HEAD~1"), "Plan.md")
        XCTAssertEqual(git("status", "--porcelain"), "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: ".kore/agent-writes.jsonl").path), "the journal is spent")
        XCTAssertEqual(NoteGit.history(of: "Plan.md", in: root).first?.summary, "\u{201C}The demo needs a room\u{201D}", "the version history says why")
    }

    func testEachAgentAndReasonIsACommitOfItsOwn() {
        write("Plan.md", "# Plan\n\nmoved\n")
        write("New.md", "# New\n")
        write("Codex.md", "# Codex\n")
        try? FileManager.default.removeItem(at: root.appending(path: "Mine.md"))
        journal(["Claude", "Tidying", "Plan.md"], ["Claude", "Tidying", "Mine.md"], ["Claude", "", "New.md"], ["Codex", "", "Codex.md"],
                ["Claude", "", ".kore/secret.md"], ["Claude", "", "../outside.md"], ["Claude", "", "Never written.md"])
        let before = git("rev-list", "--count", "HEAD")
        backUp()

        XCTAssertEqual(Int(git("rev-list", "--count", "HEAD")), Int(before)! + 3)
        XCTAssertEqual(git("log", "-3", "--format=%an|%s"), "Codex|Add Codex\nClaude|Add New\nClaude|Update 2 notes")
        XCTAssertEqual(git("status", "--porcelain"), "")
    }

    /// The check that stops a mass deletion stops an agent's too.
    func testAnAgentsMassDeletionWaitsForAYes() {
        for number in 1...30 { write("Note \(number).md", "# Note \(number)\n") }
        backUp()
        let head = git("rev-parse", "HEAD")
        for number in 1...30 {
            try? FileManager.default.removeItem(at: root.appending(path: "Note \(number).md"))
            journal(["Claude", "", "Note \(number).md"])
        }
        guard case .paused = GitBackup.run(root: root, token: nil, allowDeletions: false) else { return XCTFail("30 deletions wait") }
        XCTAssertEqual(git("rev-parse", "HEAD"), head)
        XCTAssertEqual(AgentJournal.read(root).entries.count, 30)
    }

    /// What sync pulls goes in under the name commits carry; clearing leaves
    /// what was added since it was read.
    func testPulledWritesJoinTheJournal() throws {
        try AgentJournal.record([pulled("Plan.md", agent: "  Grok <bot>\n", why: "Because", at: 5)], in: root)
        let read = AgentJournal.read(root)
        XCTAssertEqual(read.entries, [.init(at: 5, agent: "Grok bot", email: "grok-bot@agents.kore", path: "Plan.md", why: "Because")])
        try AgentJournal.record([pulled("Mine.md", agent: "", at: 6)], in: root)
        try AgentJournal.clear(read.lines, in: root)
        XCTAssertEqual(AgentJournal.read(root).entries, [.init(at: 6, agent: "MCP", email: "mcp@agents.kore", path: "Mine.md", why: nil)])
    }

    // MARK: Back from it

    func testTheWeekHoldsEachNoteBeforeAndAfter() throws {
        let known = try XCTUnwrap(AgentCommits.week(of: root, known: nil))
        XCTAssertEqual(known.writes, [], "the owner's commits are not an agent's")
        XCTAssertNil(AgentCommits.week(of: root, known: known.head), "nothing moved")

        write("Plan.md", "# Plan\n\nBeta on Friday\nBook the demo room\n")
        write("Caffè 1.md", "# Caffè\n")
        journal(["Claude", "The demo: it needs a room", "Plan.md"], ["Codex", "", "Caffè 1.md"])
        backUp()
        let writes = try XCTUnwrap(AgentCommits.week(of: root, known: known.head)).writes.sorted { $0.agent < $1.agent }
        XCTAssertEqual(writes.map(\.agent), ["Claude", "Codex"])
        XCTAssertEqual(writes.map(\.path), ["Plan.md", "Caffè 1.md"])
        XCTAssertEqual(writes.map(\.why), ["The demo: it needs a room", nil])
        XCTAssertEqual(writes.map(\.before), ["# Plan\n\nBeta on Friday\n", nil])
        XCTAssertEqual(writes.map(\.after), ["# Plan\n\nBeta on Friday\nBook the demo room\n", "# Caffè\n"])
    }

    func testANoteAnAgentMovedIsNotItsOwn() throws {
        let text = "# Plan\n\nBeta on Friday\n"
        try FileManager.default.moveItem(at: root.appending(path: "Plan.md"), to: root.appending(path: "Launch.md"))
        journal(["Claude", "", "Plan.md"], ["Claude", "", "Launch.md"])
        backUp()
        let week = try XCTUnwrap(AgentCommits.week(of: root, known: nil))
        XCTAssertEqual(week.writes.map(\.path), ["Launch.md"])
        XCTAssertEqual(week.writes.first?.before, text)
        XCTAssertEqual(week.writes.first?.after, text)
        XCTAssertGreaterThan(week.ownerMs, 0)
    }

    /// Right after an agent wrote, its notes alone are committed: what the
    /// owner writes next in them is the owner's.
    func testTheAgentsNotesAreCommittedOnTheirOwnFirst() throws {
        write("Made.md", "# Made\n")
        write("Mine.md", "# Mine\nTyped by Ada\n")
        journal(["Claude", "", "Made.md"])
        GitBackup.commitAgents(in: root)
        XCTAssertEqual(git("log", "-1", "--format=%an|%s"), "Claude|Add Made")
        XCTAssertEqual(git("status", "--porcelain"), "M Mine.md")
        write("Made.md", "# Made\nTyped by Ada\n")
        backUp()
        XCTAssertEqual(try XCTUnwrap(AgentCommits.week(of: root, known: nil)).writes.map(\.after), ["# Made\n"])
    }

    /// A commit of what sync pulled says nothing new; a later one does.
    func testAPulledWriteIsNotCountedAgainFromItsCommit() {
        let first = pulled("Plan.md", agent: "Claude", at: 10_400, before: "a", after: "a\nb")
        let its = pulled("Plan.md", agent: "Claude", at: 10_000, seq: 900, before: "a", after: "a\nb")
        let later = pulled("Plan.md", agent: "Claude", at: 60_000, seq: 901, before: "a\nb", after: "a\nb\nc")
        let other = pulled("Plan.md", agent: "Codex", at: 10_000, seq: 902, before: "a", after: "a\nb")
        XCTAssertEqual(AgentInk.merged([first], [later, its, other]).map(\.seq).sorted(), [1, 901, 902])
        XCTAssertEqual(AgentInk.merged([], [its, pulled("Plan.md", agent: "Claude", at: 20_000, seq: 903, before: "a", after: "a\nb")]).map(\.seq), [900],
                       "the same commit from two Macs is one")
        let twin = pulled("Plan.md", agent: "Claude", at: 20_000, seq: 904, before: "a", after: "a\nb")
        XCTAssertEqual(AgentInk.merged([first], [its, twin]).map(\.seq), [1], "nor does the other Mac's")
        let both = pulled("Plan.md", agent: "Claude", at: 10_000, seq: 905, before: "a", after: "a\nb\nwritten on this Mac")
        XCTAssertEqual(AgentInk.merged([first], [both]).map(\.seq), [1, 905], "a commit that holds more is kept")
    }

    // MARK: On the page

    func testAStretchIsTheRunsLinesInARow() {
        let start = "---\nup: x\n---\nmine\nend\n", half = "---\nup: x\nstate: new\n---\none\n\n---\ntwo\nmine\nend\n"
        let run = sitting([pulled("Plan.md", agent: "Claude", why: "First", at: 1, before: start, after: half),
                           pulled("Plan.md", agent: "Claude", why: "Second", at: 2, before: half,
                                  after: half.replacingOccurrences(of: "mine\n", with: "mine\nthree\n"))])
        let text = "---\nup: x\nstate: new\n---\none\n\n---\ntwo\nmine\nthree\nend\n"
        let found = AgentInk.stretches(of: [run], in: "Plan.md", text: text)
        XCTAssertEqual(found.map(\.line), ["two", "three"], "not in the properties, and a rule does not part them")
        XCTAssertEqual(found.map(\.whys), [["First"], ["Second"]], "each says why these lines")
        XCTAssertEqual(found.map { (text as NSString).substring(with: $0.first) }, ["one", "three"], "the mark goes after the first line")
        XCTAssertEqual(found.map { (text as NSString).substring(with: $0.range) }, ["one\n\n---\ntwo", "three"])
    }

    func testALineTwoRunsWroteIsTheLaterOnes() {
        let first = sitting([pulled("Plan.md", agent: "Codex", at: 1, before: "mine\n", after: "mine\na\nb\nc\n")])
        let later = sitting([pulled("Plan.md", agent: "Claude", at: 2, before: "mine\na\nx\nc\n", after: "mine\na\nb\nc\n")])
        let text = "mine\na\nb\nc\n"
        let found = AgentInk.stretches(of: [later, first], in: "Plan.md", text: text)
        XCTAssertEqual(found.map(\.run.agent), ["Claude", "Codex", "Codex"])
        XCTAssertEqual(found.map { (text as NSString).substring(with: $0.range) }, ["b", "a", "c"])
    }

    func testAnAgentsLinesInARowAreOneBlock() {
        func line(_ index: Int, _ agent: String, _ at: Int64 = 5) -> LineAuthors.Line { .init(index: index, agent: agent, atMs: at) }
        let text = "a\nb\n\nc\nmine\nd\ne\n"
        let blocks = LineAuthors.blocks([line(0, "Claude"), line(1, "Claude", 9), line(3, "Claude"), line(5, "Claude"), line(6, "Codex")], in: text)
        XCTAssertEqual(blocks.map(\.agent), ["Claude", "Claude", "Codex"])
        XCTAssertEqual(blocks.map(\.atMs), [9, 5, 5], "as of its latest line")
        XCTAssertEqual(blocks.map { (text as NSString).substring(with: $0.first) }, ["a", "d", "e"])
        XCTAssertEqual(blocks.map { (text as NSString).substring(with: $0.range) }, ["a\nb\n\nc", "d", "e"], "a blank line does not part them")

        let filed = "---\ntags: x\n---\n# T\na\n"
        let below = LineAuthors.blocks((0..<5).map { line($0, "Claude") }, in: filed, but: [(filed as NSString).range(of: "a\n", options: .backwards)])
        XCTAssertEqual(below.map { (filed as NSString).substring(with: $0.range) }, ["# T"], "neither the properties nor what a run still inked wrote")
    }

    func testAPagesRowsSayWhoWorkedOnItThisWeekAndWhy() {
        let ink = AgentInk.shared
        ink.open(root)
        let now = Int64(Date().timeIntervalSince1970 * 1000), hour: Int64 = 3_600_000
        ink.setHistory([
            pulled("Work/A.md", agent: "Claude", why: "Older", at: now - 5 * hour, seq: 1),
            pulled("Work/A.md", agent: "Claude", why: "Newer", at: now - hour, seq: 2, before: "a", after: "b"),
            pulled("Work/B.md", agent: "Claude", at: now - hour, seq: 3),
            pulled("Work/C.md", agent: "Codex", at: now - 2 * hour, seq: 4),
            pulled("Work/A.md", agent: "Gemini", why: "Long ago", at: now - 8 * 24 * hour, seq: 5),
            pulled("Workshop.md", agent: "Grok", at: now - hour, seq: 6),
        ], ownerMs: 0)
        let note = PageAgents.Row.rows(on: .note("Work/A.md"), ink: ink)
        XCTAssertEqual(note.map { [$0.agent, $0.action, $0.why ?? ""] }, [["Claude", "edited it", "Newer"], ["Claude", "created this note", "Older"]])
        let folder = PageAgents.Row.rows(on: .folder("Work"), ink: ink)
        XCTAssertEqual(folder.map { [$0.agent, $0.action, $0.notes ?? "", $0.why ?? ""] },
                       [["Claude", "worked on 2 notes", "B, A", "Newer"], ["Codex", "worked on 1 note", "C", ""]])
    }

    /// The memory kit's own files are not news on today's page.
    func testAwayLeavesOutTheMemorysBooks() {
        write("AGENTS.md", "---\ncyber_brain: \"0.5\"\n---\n# Contract\n")
        guard let system = MemoryWriter.load(root: root)?.config.systemPath else { return XCTFail("the contract is read") }
        let ink = AgentInk.shared
        ink.open(root)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        ink.setHistory([pulled("\(system)/memory/log.md", agent: "Curator", at: now - 1000, seq: 7_100_001),
                        pulled("\(system)/memory/log.md", agent: "Claude", at: now - 1000, seq: 7_100_002),
                        pulled("Plan.md", agent: "Claude", at: now - 1000, seq: 7_100_003)], ownerMs: 0)
        XCTAssertEqual(ink.away.map(\.agent), ["Claude"])
        XCTAssertEqual(ink.awaySummary, ["Claude added 1 note."])
        ink.setHistory([pulled("Plan.md", agent: "Claude", at: now - 1000, seq: 7_100_003)], ownerMs: now)
        XCTAssertEqual(ink.away, [], "the owner has committed since")
    }

    // MARK: Helpers

    private func pulled(_ path: String, agent: String, why: String? = nil, at: Int64, seq: Int = 1, before: String? = nil, after: String? = "x") -> AgentWrite {
        AgentWrite(path: path, agent: agent, why: why, atMs: at, seq: seq, before: before, after: after)
    }

    private func sitting(_ writes: [AgentWrite]) -> AgentRun { AgentRun(id: "run", agent: writes[0].agent, writes: writes) }

    /// Lines as `kore mcp` writes them: agent, reason ("" for none), path.
    private func journal(_ lines: [String]...) {
        try? AgentJournal.record(lines.map { pulled($0[2], agent: $0[0], why: $0[1].isEmpty ? nil : $0[1], at: Int64(Date().timeIntervalSince1970 * 1000)) }, in: root)
    }

    /// No remote here: it commits, then finds GitHub out of reach.
    private func backUp(file: StaticString = #filePath, line: UInt = #line) {
        guard case .offline = GitBackup.run(root: root, token: nil, allowDeletions: false) else {
            return XCTFail("the backup commits", file: file, line: line)
        }
    }

    private func write(_ path: String, _ text: String) {
        let url = root.appending(path: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    @discardableResult
    private func git(_ args: String...) -> String {
        let out = GitBackup.git(args, in: root)
        XCTAssertEqual(out?.code, 0, "git \(args.joined(separator: " ")): \(out?.err ?? "did not run")")
        return out?.out.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
