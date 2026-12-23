import XCTest
@testable import Kore_Native

final class ChatReplyPartsTests: XCTestCase {
    func testHeadlineTakesTheNewestHeading() {
        XCTAssertNil(ChatThinking.headline("no heading here"))
        XCTAssertEqual(ChatThinking.headline("**Reading notes**\n\nbody\n\n**Planning the day**\n\nmore"), "Planning the day")
        XCTAssertEqual(ChatThinking.headline("**Open heading"), nil)
    }

    func testThoughtForLabel() {
        XCTAssertEqual(ChatThinking.label(durationMs: 400), "Thought")
        XCTAssertEqual(ChatThinking.label(durationMs: 12_000), "Thought for 12s")
        XCTAssertEqual(ChatThinking.label(durationMs: 59_400), "Thought for 59s")
        XCTAssertEqual(ChatThinking.label(durationMs: 125_000), "Thought for 2m")
    }

    func testThinkingClockGoesLiveThenSettles() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var thinking = ChatThinking(startedAt: t0)
        XCTAssertEqual(thinking.line(live: true), "Thinking")
        thinking.add("**Checking the brief**\n\n", at: t0.addingTimeInterval(1))
        XCTAssertEqual(thinking.line(live: true), "Checking the brief")
        thinking.settle(at: t0.addingTimeInterval(12))
        XCTAssertEqual(thinking.durationMs, 12_000)
        XCTAssertEqual(thinking.line(live: false), "Thought for 12s")
        // Settling twice does not count the time again.
        thinking.settle(at: t0.addingTimeInterval(30))
        XCTAssertEqual(thinking.durationMs, 12_000)
    }

    func testThinkingSavesOnlyTextAndDuration() throws {
        var thinking = ChatThinking(startedAt: Date())
        thinking.add("x", at: Date())
        thinking.settle(at: Date().addingTimeInterval(2))
        let back = try JSONDecoder().decode(ChatThinking.self, from: JSONEncoder().encode(thinking))
        XCTAssertEqual(back.text, "x")
        XCTAssertEqual(back.durationMs, thinking.durationMs)
    }

    func testContextSourcePathsComeFromTheAttachedLine() {
        let q = "What is in these?\n\n(Attached notes: [[Atlas]] (path: Projects/Atlas.md), [[Ada (draft)]] (path: People/Ada.md), [[Atlas]] (path: Projects/Atlas.md))"
        XCTAssertEqual(ContextSources.paths(in: q), ["Projects/Atlas.md", "People/Ada.md"])
        XCTAssertEqual(ContextSources.paths(in: "Q\n\n(Attached notes: [[Plan (2026)]] (path: Work/Plan (2026).md), [[Ada (x)]] (path: Ada (x).md))"),
                       ["Work/Plan (2026).md", "Ada (x).md"])
        XCTAssertEqual(ContextSources.paths(in: "plain question"), [])
        XCTAssertEqual(ContextSources.count(1), "1 note")
        XCTAssertEqual(ContextSources.count(3), "3 notes")
    }

    func testScopeChipWording() {
        let all = ChatScope(titles: [], vault: "Vault")
        XCTAssertEqual(all.title, "All notes")
        XCTAssertEqual(all.detail, "Vault")
        XCTAssertEqual(all.spoken, "Chat about all notes in Vault. Change")
        let one = ChatScope(titles: ["Atlas"], vault: "Vault")
        XCTAssertEqual(one.title, "Atlas")
        XCTAssertEqual(one.detail, "This note")
        let many = ChatScope(titles: ["Atlas", "Ada", "Garden"], vault: "Vault")
        XCTAssertEqual(many.detail, "+ 2 more")
        XCTAssertEqual(many.spoken, "Chat about Atlas, Ada, Garden. Change")
    }

    func testDiffRowsPutRemovedBeforeAdded() {
        let rows = ChatDiff.rows(before: "a\nb\nc\n", after: "a\nB\nc\nd\n")
        XCTAssertEqual(rows, [
            DiffRow(kind: .same, text: "a"),
            DiffRow(kind: .removed, text: "b"),
            DiffRow(kind: .added, text: "B"),
            DiffRow(kind: .same, text: "c"),
            DiffRow(kind: .added, text: "d"),
        ])
        // A new note is all added; a trailing newline is not a line.
        XCTAssertEqual(ChatDiff.rows(before: "", after: "x\ny\n").map(\.kind), [.added, .added])
        XCTAssertEqual(ChatDiff.rows(before: "x\n", after: "x").map(\.kind), [.same])
    }

    func testReasoningSummaryOnlyForReasoningModels() {
        XCTAssertTrue(ReasoningModels.openAI("gpt-5.2"))
        XCTAssertTrue(ReasoningModels.openAI("gpt-6.2-sol"))
        XCTAssertTrue(ReasoningModels.openAI("o4-mini"))
        XCTAssertFalse(ReasoningModels.openAI("gpt-5-chat-latest"))
        XCTAssertFalse(ReasoningModels.openAI("gpt-4o"))
    }
}
