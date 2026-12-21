import XCTest
@testable import Kore_Native

/// Agents live in the vault: the log `kore mcp` writes, who it says is
/// working, and taking a write back. The lines are the CLI's own.
final class AgentPresenceTests: XCTestCase {
    private static let log = """
    {"agent":"Claude Code","at":1000,"client":"claude-code","kind":"read","path":"Launch plan.md","title":"Launch plan"}
    {"added":"\\n- Ask Giulia for the logos\\n","agent":"Claude Code","at":2000,"client":"claude-code","contextAfter":"","contextBefore":"- Beta on Friday\\n","created":false,"kind":"write","path":"Launch plan.md","removed":""}
    {"added":"- Beta on Monday\\n","agent":"Claude Code","at":3000,"client":"claude-code","contextAfter":"\\n","contextBefore":"\\n","created":false,"kind":"write","path":"Launch plan.md","removed":"- Beta on Friday\\n"}
    {"agent":"Claude Code","at":4000,"client":"claude-code","kind":"show","passages":["Ship to **ten teams** first."],"path":"Launch plan.md","title":"Launch plan"}
    """
    private static let before = "---\npinned: true\n---\n# Launch plan\n\nShip to **ten teams** first.\n\n- Beta on Friday\n"
    private static let after = "---\npinned: true\n---\n# Launch plan\n\nShip to **ten teams** first.\n\n- Beta on Monday\n\n- Ask Giulia for the logos\n"

    private let daily = DailyLayout.standard
    private var events: [AgentActivityEvent] { AgentActivity.parse(Self.log, since: 0) }

    private func book(_ events: [AgentActivityEvent]) -> AgentPresenceBook {
        events.reduce(into: AgentPresenceBook()) { $0.apply($1) }
    }

    private func write(_ path: String, _ lines: [String], at: Int64) -> AgentActivityEvent {
        AgentActivityEvent(agent: "Codex", kind: .write, path: path, passages: [], lines: lines, atMs: at)
    }

    // MARK: Who is here

    func testAnAgentIsReadingThenWritingThenShowingThenIdle() {
        let events = events
        func line(_ count: Int, at: Int64) -> String? { book(Array(events.prefix(count))).picture(at: at).first?.line(daily: daily) }
        XCTAssertEqual(line(1, at: 1000), "Reading Launch plan")
        XCTAssertEqual(line(2, at: 2000), "Writing in Launch plan")
        XCTAssertEqual(line(4, at: 4000), "Showing you Launch plan")
        XCTAssertEqual(line(4, at: 17_000), "Added 2 lines to Launch plan")
    }

    func testUndoWaitsUntilTheAgentStops() {
        let book = book(Array(events.prefix(3)))
        XCTAssertEqual(book.picture(at: 3000).first?.canUndo, false)
        XCTAssertEqual(book.picture(at: 15_001).first?.canUndo, true)
        XCTAssertFalse(book.picture(at: 15_001).changesWithTime)
    }

    func testAWriterThatMovedOnIsNoLongerWritingInTheFirstNote() {
        let agent = book([write("a.md", ["one"], at: 1000), write("b.md", ["two"], at: 1500)]).picture(at: 1600)[0]
        XCTAssertFalse(agent.isWriting(in: "a.md"))
        XCTAssertTrue(agent.isWriting(in: "b.md"))
    }

    func testAReaderLeavesOnceQuietAndItsGlowFadesSooner() {
        let book = book([events[0]])
        XCTAssertEqual(book.picture(at: 7000).first?.reading, ["Launch plan.md"])
        XCTAssertEqual(book.picture(at: 7001).first?.reading, [])
        XCTAssertEqual(book.picture(at: 13_000).count, 1)
        XCTAssertTrue(book.picture(at: 13_001).isEmpty)
    }

    func testAnUndoneWriteLeavesThePicture() {
        var book = book([write("a.md", ["one"], at: 1000), write("b.md", ["two"], at: 1500)])
        let agent = book.picture(at: 20_000)[0]
        XCTAssertEqual(agent.line(daily: daily), "Added to 2 notes")
        book.drop(agent.writes[1], of: "Codex")
        XCTAssertEqual(book.picture(at: 20_000)[0].line(daily: daily), "Added a line to a")
        book.drop(agent.writes[0], of: "Codex")
        XCTAssertTrue(book.picture(at: 20_000).isEmpty)
    }

    func testDailyNotesReadAsDays() throws {
        let now = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9)))
        func line(_ path: String) -> String? { book([write(path, ["one"], at: 1)]).picture(at: 1).first?.line(daily: daily, now: now) }
        XCTAssertEqual(line("daily/2026-12-21.md"), "Writing in today")
        let other = try XCTUnwrap(line("daily/2026-12-20.md"))
        XCTAssertTrue(other.contains("20"))
        XCTAssertFalse(other.contains("2026"))
    }

    // MARK: Taking a write back

    func testUndoingEachWriteNewestFirstGivesTheNoteBack() throws {
        let undos = events.compactMap(\.undo)
        XCTAssertEqual(undos.count, 2)
        var text = Self.after
        for undo in undos.reversed() { text = try undo.applied(to: text) }
        XCTAssertEqual(text, Self.before)
    }

    func testUndoKeepsWhatWasTypedElsewhere() throws {
        let typed = Self.after.replacingOccurrences(of: "# Launch plan\n", with: "# Launch plan\n\nMy own line.\n")
        XCTAssertTrue(try XCTUnwrap(events[2].undo).applied(to: typed).contains("My own line."))
    }

    func testANoteTheAgentMadeHasNoUndo() {
        let line = #"{"added":"New one\n","agent":"Codex","at":1,"contextAfter":"","contextBefore":"","created":true,"kind":"write","path":"notes/fresh.md","removed":""}"#
        XCTAssertEqual(AgentActivity.parse(line, since: 0).map(\.undo), [nil])
    }

    func testAnEditRefusesWhatItCannotPlace() {
        func refusal(_ old: String, _ new: String, in text: String) -> NoteEdit.Refusal? {
            do { _ = try NoteEdit(oldText: old, newText: new).applied(to: text); return nil } catch { return error as? NoteEdit.Refusal }
        }
        XCTAssertEqual(refusal("gone", "", in: "one\n"), .notFound)
        XCTAssertEqual(refusal("one", "", in: "one\none\n"), .ambiguous)
        XCTAssertEqual(refusal("one", "one", in: "one\n"), .noChange)
        XCTAssertEqual(refusal("one", "", in: "---\nprivate: true\n---\none\n"), .isPrivate)
        XCTAssertEqual(refusal("pinned", "", in: "---\npinned: true\n---\none\n"), .notFound, "the frontmatter is out of reach")
    }

    // MARK: The lines on the page

    func testAWritesLinesAreFoundWholeAndNeverInTheFrontmatter() {
        let note = "---\nBeta: one\n---\n# Plan\n\n---\n\n  - Beta on Monday\n- Beta on Monday, maybe\nBeta: one\nok\n"
        let found = AgentActivity.lineRanges(in: note, lines: ["- Beta on Monday", "Beta: one", "---", "ok"])
        XCTAssertEqual(found.map { (note as NSString).substring(with: $0) }, ["  - Beta on Monday", "Beta: one"])
        XCTAssertGreaterThan(found[1].location, found[0].location)
    }

    func testLinesOfAWindowsNoteAreFoundToo() {
        let line = #"{"added":"- Beta on Monday\r\n- Ship it\r\n","agent":"Codex","at":1,"contextAfter":"","contextBefore":"","created":false,"kind":"write","path":"a.md","removed":""}"#
        XCTAssertEqual(AgentActivity.parse(line, since: 0).map(\.lines), [["- Beta on Monday", "- Ship it"]])
    }

    func testAPassageWithANamedLinkIsFound() {
        let note = "# Plan\n\nAsk [[People/Ada|Ada]] about it.\n"
        for passage in ["Ask [[People/Ada|Ada]] about it.", "Ask Ada about it."] {
            XCTAssertEqual(AgentActivity.passageRanges(in: note, passages: [passage]).count, 1, passage)
        }
    }

    // MARK: The feed

    @MainActor
    func testTheFeedHandsOverEventsAndDropsAnotherVaultsRequest() async throws {
        let feed = AgentActivityFeed()
        let (first, second) = (try vault(logging: Self.log), try vault(logging: ""))
        defer { feed.stop(); for root in [first, second] { try? FileManager.default.removeItem(at: root) } }
        var (kinds, shown): ([AgentActivityEvent.Kind], [String]) = ([], [])
        feed.now = { 5000 }
        // Still typing: the request waits.
        feed.lastTypedMs = 4500
        feed.onEvent = { kinds.append($0.kind) }
        feed.onShow = { shown.append($0.path) }
        feed.start(root: first)
        for _ in 0..<50 where kinds.count < 4 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(kinds, [.read, .write, .write, .show])
        XCTAssertEqual(shown, [])
        feed.start(root: second)
        feed.lastTypedMs = 0
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(shown, [], "a request made in one vault never opens in the next")
        feed.start(root: first)
        for _ in 0..<50 where shown.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(shown, ["Launch plan.md"])
    }

    private func vault(logging log: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".kore"), withIntermediateDirectories: true)
        try (log + "\n").write(to: root.appendingPathComponent(AgentActivity.logPath), atomically: true, encoding: .utf8)
        return root
    }
}
