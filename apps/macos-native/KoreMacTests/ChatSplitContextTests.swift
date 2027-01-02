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

    private let roadmap = "Active/Roadmap.md", plan = "Active/Goals/Q4 Plan.md"

    func testAChatIsAboutTheNoteItWasOpenedOn() {
        let session = MacSession()
        session.go(.note(roadmap))
        XCTAssertEqual(session.chatNotePaths, [], "no chat on screen")
        session.go(.chat)
        XCTAssertEqual(session.chatNotePaths, [roadmap])
        session.tabs.goBack()
        XCTAssertEqual(session.chatNotePaths, [])
        session.chat.leftOut = [roadmap]
        session.go(.chat)
        XCTAssertEqual(session.chatNotePaths, [roadmap])
        XCTAssertEqual(session.chat.leftOut, [], "a click on Chat brings back a note taken off")
        session.follow(from: roadmap, to: plan)
        XCTAssertEqual(session.chatNotePaths, [plan], "renamed")
        session.go(.allNotes)
        session.go(.chat)
        XCTAssertEqual(session.chatNotePaths, [], "the page left last is no note")
        session.go(.note(roadmap))
        session.newTab(.chat)
        XCTAssertEqual(session.chatNotePaths, [roadmap], "a tab of its own")
    }

    func testAChatInASplitIsAboutThePagesThere() {
        let session = MacSession()
        session.go(.note(roadmap))
        let left = session.tabs.front.focus
        session.split(.right, route: .note(plan))
        session.go(.chat)
        XCTAssertEqual(session.chatNotePaths, [plan, roadmap], "clicked on the plan, the roadmap beside it")
        // Asked from the roadmap, Chat takes the plan's pane: it leaves with it.
        session.go(.note(plan))
        session.tabs.front.focus(left)
        session.openToTheRight(.chat)
        XCTAssertEqual(session.chatNotePaths, [roadmap])
        // A second chat, clicked on the note beside the first.
        session.tabs.front.focus(left)
        session.go(.chat)
        XCTAssertEqual(session.chatNotePaths, [roadmap])
    }

    func testTheDayWrittenInTheStreamStaysWithItsPage() {
        let session = MacSession()
        session.go(.allNotes)
        session.streamPath = "Daily/2026-12-24.md"
        session.go(.today)
        XCTAssertNil(session.streamPath)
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

    /// Codex says when it reconnects by itself: the answer goes on, and only
    /// the message that was cut is said again.
    func testCodexReconnectingIsNotTheEndOfTheAnswer() {
        let reader = AppServerReader(root: "/v", input: [], effort: nil)
        let read = [#"{"method":"item/agentMessage/delta","params":{"delta":"Looking."}}"#,
                    #"{"method":"item/completed","params":{"item":{"type":"agentMessage","text":"Looking."}}}"#,
                    #"{"method":"item/agentMessage/delta","params":{"delta":"Do"}}"#,
                    #"{"method":"error","params":{"willRetry":true,"error":{"message":"Reconnecting... 1/5"}}}"#,
                    #"{"method":"item/agentMessage/delta","params":{"delta":"Done."}}"#,
                    #"{"method":"error","params":{"willRetry":false,"error":{"message":"Gone."}}}"#]
            .flatMap { reader.read($0) { _ in } }
        var said = "", kept = "", failure: String?
        for line in read {
            switch line {
            case .chat(.text(let delta)): said += delta
            case .chat(.checkpoint): kept = said
            case .chat(.again): said = kept
            case .failed(let message): failure = failure ?? message
            default: break
            }
        }
        XCTAssertEqual(said, "Looking.\n\nDone.")
        XCTAssertEqual(failure, "Gone.")
    }

    /// An edit Codex could not make is never told to a second try as saved.
    func testACodexEditCountsOnceItWorked() {
        func edits(_ status: String) -> (lines: [ToolActivity], wrote: [String]) {
            let reader = AppServerReader(root: "/v", input: [], effort: nil)
            let item = #""item":{"type":"fileChange","changes":[{"path":"/v/Plan.md"}],"status":"#
            let read = [#"{"method":"item/started","params":{"# + item + #""inProgress"}}}"#, #"{"method":"item/completed","params":{"# + item + "\"\(status)\"}}}"]
                .flatMap { reader.read($0) { _ in } }
            return (read.compactMap { if case .chat(.activity(let line)) = $0 { line } else { nil } },
                    read.compactMap { if case .chat(.wrote(let path)) = $0 { path } else { nil } })
        }
        XCTAssertEqual(edits("completed").lines.map(\.failed), [false])
        XCTAssertEqual(edits("completed").wrote, ["Plan.md"])
        XCTAssertEqual(edits("declined").lines.map(\.failed), [true])
        XCTAssertEqual(edits("declined").wrote, [])
    }

    func testTheGreetingFollowsTheHour() {
        var c = DateComponents(year: 2026, month: 12, day: 20, hour: 20)
        let evening = Calendar.current.date(from: c)!
        XCTAssertEqual(ChatGreeting.line(name: "Mario", now: evening), "Good evening, Mario")
        c.hour = 9
        XCTAssertEqual(ChatGreeting.line(name: "", now: Calendar.current.date(from: c)!), "Good morning")
    }
}
