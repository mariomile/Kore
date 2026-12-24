import XCTest
@testable import Kore_Native

/// Undo on an agent's run, on real files: what the agent did goes back, what
/// the owner wrote stays, and a note that can't be taken apart is left alone.
@MainActor
final class AgentUndoTests: XCTestCase {
    private var root: URL!
    private var vault: Vault { Vault(root: root) }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    // MARK: What agents did, in words

    func testTheSummarySaysTheNounOnce() {
        func run(_ agent: String, _ at: Int64, made: [String], edited: [String]) -> AgentRun {
            AgentRun(id: agent, agent: agent, writes: made.map { AgentWrite(path: $0, agent: agent, why: nil, atMs: at, seq: 0, before: nil, after: "new") }
                + edited.map { AgentWrite(path: $0, agent: agent, why: nil, atMs: at, seq: 0, before: "old", after: "new") })
        }
        XCTAssertEqual(AgentInk.summary([run("Codex", 1, made: ["d.md"], edited: []), run("Claude", 2, made: ["a.md"], edited: ["b.md", "c.md"])]),
                       ["Claude added 1 note, edited 2.", "Codex added 1."])
        XCTAssertEqual(AgentInk.summary([run("Claude", 1, made: [], edited: ["b.md", "c.md"])]), ["Claude edited 2 notes."])
    }

    // MARK: Lines both changed

    func testALineTheOwnerRewroteStaysAlone() {
        let left = undo([("# Trip\nBook a train\nPack\n", "# Trip\nBook a flight\nPack\n")],
                        now: "# Trip\nBook a flight to Oslo\nPack\n")
        XCTAssertEqual(left, "# Trip\nBook a flight to Oslo\nPack\n", "his line alone, not the old one next to it")
    }

    func testTheRestOfTheAgentsBlockGoesBackAroundTheOwnersLine() {
        let left = undo([("one\ntwo\nthree\n", "ONE\nTWO\nTHREE\n")], now: "ONE\nTWO, mine\nTHREE\n")
        XCTAssertEqual(left, "one\nTWO, mine\nthree\n")
    }

    // MARK: Conflict markers

    func testANoteWithConflictMarkersIsLeftAlone() {
        let now = "agent\nmine, later\n<<<<<<< Mac\na\n=======\nb\n>>>>>>> iPhone\n"
        XCTAssertEqual(undo([("before\n", "agent\n")], now: now), now)
    }

    // MARK: Notes deleted and made

    func testANoteTheOwnerMadeAgainIsNeverOverwritten() {
        XCTAssertEqual(undo([("old\n", nil)], now: "mine, new\n"), "mine, new\n")
    }

    func testANoteTheAgentDeletedComesBack() {
        XCTAssertEqual(undo([("old\n", nil)], now: nil), "old\n")
    }

    func testANoteTheOwnerDeletedSinceStaysDeleted() {
        XCTAssertNil(undo([("old\n", "agent\n")], now: nil))
    }

    func testANoteTheAgentMadeGoesAndOneTheOwnerAddedToStays() {
        XCTAssertNil(undo([(nil, "agent\n")], now: "agent\n"))
        XCTAssertEqual(undo([(nil, "agent\n")], now: "agent\nmine\n"), "agent\nmine\n")
    }

    // MARK: Writing in the middle of the agent's run

    func testWhatTheOwnerWroteBetweenTwoWritesOfOneRunStays() {
        let left = undo([("a\nb\nc\n", "A\nb\nc\n"), ("A\nb\nc\nmine\n", "A\nB\nc\nmine\n")], now: "A\nB\nc\nmine\n")
        XCTAssertEqual(left, "a\nb\nc\nmine\n")
    }

    // MARK: What it says

    func testItSaysHowManyLinesStayedAndWhichNoteWasLeft() throws {
        try "agent, mine\nand more\n".write(to: root.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
        try "new\nmine\n".write(to: root.appendingPathComponent("B.md"), atomically: true, encoding: .utf8)
        let writes = [AgentWrite(path: "A.md", agent: "Test", why: nil, atMs: 0, seq: 0, before: "old\n", after: "agent\n"),
                      AgentWrite(path: "B.md", agent: "Test", why: nil, atMs: 1, seq: 1, before: nil, after: "new\n")]
        let result = AgentInk.shared.undo([AgentRun(id: "cloud:Test:\(UUID().uuidString)", agent: "Test", writes: writes)], in: vault)
        XCTAssertEqual(result.changed, [])
        XCTAssertEqual(result.words, "\u{201C}B\u{201D} was left as it is: you added to it since.")
    }

    /// The Mac's card undoes all of an agent's runs at once.
    func testTwoRunsOnOneNoteComeOutTogetherAndCountOnce() {
        let url = root.appendingPathComponent("Note.md")
        try? "A\nmine\nB\n".write(to: url, atomically: true, encoding: .utf8)
        let first = AgentWrite(path: "Note.md", agent: "Test", why: nil, atMs: 0, seq: 0, before: "a\nb\n", after: "A\nb\n")
        let second = AgentWrite(path: "Note.md", agent: "Test", why: nil, atMs: 1, seq: 1, before: "A\nmine\nb\n", after: "A\nmine\nB\n")
        let runs = [second, first].map { AgentRun(id: "cloud:Test:\(UUID().uuidString)", agent: "Test", writes: [$0]) }
        XCTAssertEqual(AgentInk.shared.undo(runs, in: vault).words, "Undone. The line you changed stayed.")
        XCTAssertEqual(try? String(contentsOf: url, encoding: .utf8), "a\nmine\nb\n")
    }

    func testANoteTakenBackInPartIsNotCalledUntouched() {
        try? "agent\nmine\nagain\n".write(to: root.appendingPathComponent("Note.md"), atomically: true, encoding: .utf8)
        let result = AgentInk.shared.undo([run([(nil, "agent\n"), ("agent\nmine\n", "agent\nmine\nagain\n")])], in: vault)
        XCTAssertEqual(result.words, "Undone. \u{201C}Note\u{201D} went back only in part: you added to it since.")
    }

    // MARK: Unreadable

    func testAFileThatCannotBeReadIsNotTakenForMissing() throws {
        let bytes = Data([0x6d, 0x69, 0x6e, 0x65, 0xff, 0xfe])
        try bytes.write(to: root.appendingPathComponent("Note.md"))
        let result = AgentInk.shared.undo([run([("old\n", "agent\n")])], in: vault)
        XCTAssertEqual(result.words, "\u{201C}Note\u{201D} was left as it is: its file couldn\u{2019}t be read or saved.")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Note.md")), bytes)
    }

    // MARK: Helpers

    private func run(_ edits: [(before: String?, after: String?)]) -> AgentRun {
        AgentRun(id: "cloud:Test:\(UUID().uuidString)", agent: "Test", writes: edits.enumerated().map { index, edit in
            AgentWrite(path: "Note.md", agent: "Test", why: nil, atMs: Int64(index), seq: index, before: edit.before, after: edit.after)
        })
    }

    /// The note as Undo leaves it, from `now` on disk; nil is no file.
    private func undo(_ edits: [(before: String?, after: String?)], now: String?) -> String? {
        let url = root.appendingPathComponent("Note.md")
        try? FileManager.default.removeItem(at: url)
        try? now?.write(to: url, atomically: true, encoding: .utf8)
        AgentInk.shared.undo([run(edits)], in: vault)
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
