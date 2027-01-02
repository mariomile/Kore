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

    /// The push that starts it, which the Worker's tests hold their own code to
    /// (apps/cloud/src/agent-activity.ts). iOS reads the state with a plain
    /// decoder and drops, in silence, a push it can't: nothing would show.
    func testKoreCloudsPushStartsIt() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/agent-activity-start.json")
        let push = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let aps = try XCTUnwrap(push["aps"] as? [String: Any])
        XCTAssertEqual(aps["attributes-type"] as? String, String(describing: AgentActivityAttributes.self))
        func sent(_ key: String) throws -> Data { try JSONSerialization.data(withJSONObject: XCTUnwrap(aps[key])) }
        XCTAssertNoThrow(try JSONDecoder().decode(AgentActivityAttributes.self, from: sent("attributes")))
        let state = try JSONDecoder().decode(State.self, from: sent("content-state"))
        XCTAssertEqual(state, State(agent: "Claude", startedAt: 1_797_624_001, lastAt: 1_797_624_000))
        // Its times are Unix seconds, as the push's own: a write right after is news, and it goes stale when the push says.
        XCTAssertNotNil(state.after([write(at: 1_797_624_010)], system: nil))
        XCTAssertEqual(aps["stale-date"] as? Int, state.startedAt + AgentActivityAttributes.quiet)
    }

    func testAWriteAddsTheNoteAndItsLastWords() throws {
        let next = try XCTUnwrap(started.after([write(seq: 2), write("Other.md", at: 1_005)], system: nil))
        XCTAssertEqual(next.path, "Trips/Lisbon.md")
        XCTAssertEqual(next.title, "Lisbon trip")
        XCTAssertEqual(next.words, "Book the night train")
        XCTAssertEqual(next.lastAt, 1_010)
        XCTAssertEqual(next.startedAt, 1_000)
        XCTAssertNil(next.after([write(seq: 2)], system: nil), "the same write again is no news")
    }

    func testAPrivateNoteIsNeverNamed() throws {
        let next = try XCTUnwrap(try XCTUnwrap(started.after([write()], system: nil)).after([write("Diary.md", at: 1_020, before: nil, after: "---\nprivate: true\n---\n# Diary\n\nA secret.\n")], system: nil))
        XCTAssertEqual([next.path, next.title, next.words], [nil, nil, nil])
        XCTAssertEqual(next.lastAt, 1_020)
    }

    /// An agent that makes a private note public wrote words that were private.
    func testANotePrivateUntilThisWriteIsNotNamedEither() throws {
        let next = try XCTUnwrap(started.after([write("Diary.md", before: "---\nprivate: true\n---\n# Diary\n\nA secret.\n", after: "# Diary\n\nA secret.\n\nMore.\n")], system: nil))
        XCTAssertEqual([next.path, next.title, next.words], [nil, nil, nil])
    }

    /// The memory kit logs each write after it: the note stays the one named.
    func testTheMemoryKitsLogsAreNoNote() throws {
        let log = write("Brain/runs/2026-12.md", at: 1_020, seq: 2, after: "# Runs\n\n- write: Trips/Lisbon.md\n")
        XCTAssertEqual(try XCTUnwrap(started.after([write(), log], system: "Brain")).path, "Trips/Lisbon.md")
        XCTAssertNil(started.after([log], system: "Brain"))
        XCTAssertEqual(started.after([log], system: nil)?.path, "Brain/runs/2026-12.md", "a folder like another without the kit")
    }

    /// Kore Cloud's later pushes hold no note: this iPhone puts back what it had added.
    func testKoreCloudsNextPushKeepsTheNote() throws {
        let known = try XCTUnwrap(started.after([write()], system: nil))
        let pushed = State(agent: "Claude", startedAt: 1_000, lastAt: 1_060)
        let whole = try XCTUnwrap(pushed.named(as: known))
        XCTAssertEqual([whole.path, whole.title, whole.words], [known.path, known.title, known.words])
        XCTAssertEqual(whole.lastAt, 1_060)
        XCTAssertNil(whole.named(as: known), "it is all there")
        XCTAssertNil(State(agent: "Codex", startedAt: 1_000, lastAt: 1_060).named(as: known), "another agent's note is not this one")
        XCTAssertNil(pushed.named(as: started), "a private note left nothing to put back")
    }

    func testAnOldWriteOrADeletionSaysNothing() {
        XCTAssertNil(started.after([], system: nil))
        XCTAssertNil(started.after([write(at: 200)], system: nil), "a catch-up of this morning's")
        XCTAssertNil(started.after([write(after: nil)], system: nil))
    }
}
