import XCTest
@testable import Kore_Native

/// What the Dynamic Island says of an agent at work: Kore Cloud's push names
/// the agent alone, and the note is added here once its write came in.
final class AgentIslandTests: XCTestCase {
    private typealias State = AgentActivityAttributes.ContentState
    private let started = State(agent: "Claude", startedAt: 1_000, lastAt: 1_000)

    private func write(_ path: String = "Trips/Lisbon.md", at seconds: Int64 = 1_010, seq: Int = 1, before: String? = "# Lisbon trip\n\nThree days.\n",
                       after: String? = "# Lisbon trip\n\nThree days.\n\n- [ ] Book the **night train**\n") -> AgentWrite {
        AgentWrite(path: path, agent: "Claude", why: nil, atMs: seconds * 1000, seq: seq, before: before, after: after)
    }

    /// The Worker's own JSON (apps/cloud/src/agent-activity.ts).
    func testKoreCloudsPushIsEnough() throws {
        let sent = #"{"agent":"Claude","startedAt":1000,"lastAt":1000}"#
        XCTAssertEqual(try JSONDecoder().decode(State.self, from: Data(sent.utf8)), started)
    }

    func testAWriteAddsTheNoteAndItsLastWords() throws {
        let next = try XCTUnwrap(started.after([write(seq: 2), write("Other.md", at: 1_005)]))
        XCTAssertEqual(next.path, "Trips/Lisbon.md")
        XCTAssertEqual(next.title, "Lisbon trip")
        XCTAssertEqual(next.words, "Book the night train")
        XCTAssertEqual(next.lastAt, 1_010)
        XCTAssertEqual(next.startedAt, 1_000)
        XCTAssertNil(next.after([write(seq: 2)]), "the same write again is no news")
    }

    func testAPrivateNoteIsNeverNamed() throws {
        let next = try XCTUnwrap(try XCTUnwrap(started.after([write()])).after([write("Diary.md", at: 1_020, before: nil, after: "---\nprivate: true\n---\n# Diary\n\nA secret.\n")]))
        XCTAssertEqual([next.path, next.title, next.words], [nil, nil, nil])
        XCTAssertEqual(next.lastAt, 1_020)
    }

    /// Kore Cloud's later pushes hold no note: this iPhone puts back what it had added.
    func testKoreCloudsNextPushKeepsTheNote() throws {
        let known = try XCTUnwrap(started.after([write()]))
        let pushed = State(agent: "Claude", startedAt: 1_000, lastAt: 1_060)
        let whole = try XCTUnwrap(pushed.named(as: known))
        XCTAssertEqual([whole.path, whole.title, whole.words], [known.path, known.title, known.words])
        XCTAssertEqual(whole.lastAt, 1_060)
        XCTAssertNil(whole.named(as: known), "it is all there")
        XCTAssertNil(State(agent: "Codex", startedAt: 1_000, lastAt: 1_060).named(as: known), "another agent's note is not this one")
        XCTAssertNil(pushed.named(as: started), "a private note left nothing to put back")
    }

    func testAnOldWriteOrADeletionSaysNothing() {
        XCTAssertNil(started.after([]))
        XCTAssertNil(started.after([write(at: 200)]), "a catch-up of this morning's")
        XCTAssertNil(started.after([write(after: nil)]))
    }
}
