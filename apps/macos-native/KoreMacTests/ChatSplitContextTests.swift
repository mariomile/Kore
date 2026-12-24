import XCTest
@testable import Kore_Native

/// A chat in a split reads the pages beside it (Mario 2026-12-20), and the
/// Mac's Claude Code and Codex rows carry what the menu shows.
@MainActor
final class ChatSplitContextTests: XCTestCase {
    func testTheChatSeesThePagesBesideIt() {
        var tab = MacTab(route: .note("Active/Roadmap.md"))
        XCTAssertTrue(tab.besideChat.isEmpty, "one pane: nothing beside a chat")
        let roadmap = tab.focus
        let plan = tab.split(roadmap, side: .bottom, route: .note("Active/Goals/Q4 Plan.md"))
        XCTAssertTrue(tab.besideChat.isEmpty, "a split without a chat")
        _ = tab.split(plan, side: .right, route: .chat)
        XCTAssertEqual(tab.besideChat, [.note("Active/Roadmap.md"), .note("Active/Goals/Q4 Plan.md")])
    }

    func testHostModelsAreRealModels() {
        // Routines and a chat with no pick run on the first model; what was
        // saved as "Account default" runs there too.
        XCTAssertEqual(ClaudeCodeEngine.host.modelID("default"), "opus")
        XCTAssertEqual(CodexEngine.host.modelID("default"), "gpt-6.3-astra")
        XCTAssertEqual(CodexEngine.host.modelID("gpt-5.6-sol"), "gpt-6.3-astra")
        let claude = ModelSections.sections(hosts: [ClaudeCodeEngine.host], providers: [], models: { $0.info.models },
                                        current: ChatModelChoice(providerID: ClaudeCodeEngine.id, model: "opus"))[0]
        XCTAssertEqual(claude.title, "Claude")
        XCTAssertEqual(claude.via, "Claude Code")
        XCTAssertEqual(claude.listed.map(\.label), ["Opus 5.6", "Sonnet 5.6", "Haiku 5.5"])
        let codex = ModelSections.sections(hosts: [CodexEngine.host], providers: [], models: { $0.info.models }, current: .apple,
                                       now: ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z")!)[0]
        XCTAssertEqual(codex.listed.map(\.choice.model), ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6-luna"])
        XCTAssertEqual(codex.listed.first { $0.choice.model == "gpt-6.3-astra" }?.isNew, true)
    }

    func testTheCLIsGetTheModelAndTheEffort() throws {
        XCTAssertEqual(ClaudeCodeEngine.modelArguments("opus", .xhigh), ["--model", "opus", "--effort", "xhigh"])
        XCTAssertEqual(ClaudeCodeEngine.modelArguments("claude-haiku-4-5", nil), ["--model", "claude-haiku-4-5"])
        XCTAssertTrue(CodexEngine.handshake(root: "/v", model: "gpt-6.2-sol").contains(#""model":"gpt-6.2-sol""#))
        func params(_ effort: ChatEffort?) throws -> [String: Any] {
            let line = Data(CodexEngine.turn(thread: "t1", input: CodexEngine.turnInput("Hi", images: []), effort: effort).utf8)
            let turn = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
            return try XCTUnwrap(turn["params"] as? [String: Any])
        }
        XCTAssertEqual(try params(.high)["effort"] as? String, "high")
        XCTAssertNil(try params(nil)["effort"])
    }

    func testCodexKeepsItsMessagesApart() {
        let reader = AppServerReader(root: "/v", input: [], effort: nil)
        let done = #"{"method":"item/completed","params":{"item":{"type":"agentMessage","text":"Looking."}}}"#
        let lines = [#"{"method":"item/agentMessage/delta","params":{"delta":"Look"}}"#, #"{"method":"item/agentMessage/delta","params":{"delta":"ing."}}"#, done,
                     #"{"method":"item/agentMessage/delta","params":{"delta":"Do"}}"#, #"{"method":"item/agentMessage/delta","params":{"delta":"ne."}}"#]
        let text = lines.flatMap { reader.read($0) { _ in } }.map { line in
            if case .chat(.text(let delta)) = line { delta } else { "" }
        }.joined()
        XCTAssertEqual(text, "Looking.\n\nDone.")
    }

    func testTheGreetingFollowsTheHour() {
        var c = DateComponents(year: 2026, month: 12, day: 20, hour: 20)
        let evening = Calendar.current.date(from: c)!
        XCTAssertEqual(ChatGreeting.line(name: "Mario", now: evening), "Good evening, Mario")
        c.hour = 9
        XCTAssertEqual(ChatGreeting.line(name: "", now: Calendar.current.date(from: c)!), "Good morning")
    }
}
