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

    func testHostModelsKeepTheAccountDefaultFirst() {
        // Routines and a chat with no pick run on the first model.
        XCTAssertEqual(ClaudeCodeEngine.host.models.first?.id, "default")
        XCTAssertEqual(CodexEngine.host.models.first?.id, "default")
        let claude = ModelSections.sections(hosts: [ClaudeCodeEngine.host], providers: [], models: { $0.info.models },
                                        current: ChatModelChoice(providerID: ClaudeCodeEngine.id, model: "opus"))[0]
        XCTAssertEqual(claude.via, "your subscription")
        XCTAssertEqual(claude.featured.map(\.label), ["Account default", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
        let codex = ModelSections.sections(hosts: [CodexEngine.host], providers: [], models: { $0.info.models }, current: .apple,
                                       now: ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z")!)[0]
        XCTAssertEqual(codex.featured.map(\.choice.model), ["default", "gpt-6.3-astra", "gpt-6.2-sol", "gpt-6-luna"])
        XCTAssertEqual(codex.featured.first { $0.choice.model == "gpt-6.3-astra" }?.isNew, true)
    }

    func testTheGreetingFollowsTheHour() {
        var c = DateComponents(year: 2026, month: 12, day: 20, hour: 20)
        let evening = Calendar.current.date(from: c)!
        XCTAssertEqual(ChatGreeting.line(name: "Mario", now: evening), "Good evening, Mario")
        c.hour = 9
        XCTAssertEqual(ChatGreeting.line(name: "", now: Calendar.current.date(from: c)!), "Good morning")
    }
}
