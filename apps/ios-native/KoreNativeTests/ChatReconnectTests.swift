import XCTest
@testable import Kore_Native

/// A provider that answers from a script, one entry per request, and keeps
/// what it was asked.
private final class ScriptedProvider: @unchecked Sendable {
    enum Answer {
        case lines([String])
        /// Says the lines, then the connection drops.
        case drops([String])
        /// The connection never opens.
        case unreachable
        case refuses(Int)
        /// Never answers: only a stop ends it.
        case waits
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var requests: [String] = []

    init(_ answers: [Answer]) { self.answers = answers }

    /// The body of every request so far.
    var asked: [String] { lock.withLock { requests } }
    func then(_ more: [Answer]) { lock.withLock { answers += more } }

    var wire: ModelWire {
        ModelWire { [self] request in
            let answer = lock.withLock {
                requests.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
                return answers.isEmpty ? .refuses(400) : answers.removeFirst()
            }
            switch answer {
            case .lines(let lines): return (200, Self.stream(lines, nil))
            case .drops(let lines): return (200, Self.stream(lines, URLError(.networkConnectionLost)))
            case .unreachable: throw URLError(.timedOut)
            case .waits:
                try await Task.sleep(for: .seconds(60))
                throw URLError(.timedOut)
            case .refuses(let status): return (status, Self.stream([#"{"error":{"message":"No \#(status)"}}"#], nil))
            }
        }
    }

    private static func stream(_ lines: [String], _ error: Error?) -> ModelWire.Lines {
        ModelWire.Lines { continuation in
            lines.forEach { continuation.yield($0) }
            continuation.finish(throwing: error)
        }
    }
}

/// The connection to the model fails mid-answer: the chat asks again by
/// itself, and Retry goes on from the finished steps.
@MainActor
final class ChatReconnectTests: XCTestCase {
    private var root: URL!
    private var vault: Vault!
    private var entry: AIProviderConfig!
    private var chat: ChatController!
    private var savedModel: ChatModelChoice?

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("reconnect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
        try "# Plan\n".write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        savedModel = AIStore.shared.chatModel
        use(.openai, "gpt-6.2-sol")
    }

    override func tearDown() async throws {
        chat.stop()
        chat.delete(chat.current.id)
        AIStore.shared.setChatModel(savedModel ?? .apple)
        AIStore.shared.remove(entry.id)
        try? FileManager.default.removeItem(at: root)
    }

    private func use(_ provider: AIProviderID, _ model: String) {
        if let entry { AIStore.shared.remove(entry.id) }
        entry = AIStore.shared.add(provider: provider, model: model, baseURL: nil, apiKey: "sk-test-0123456789", makeDefault: false)
        chat = ChatController()
        chat.model = ChatModelChoice(providerID: entry.id, model: model)
    }

    private func ask(_ provider: ScriptedProvider, over wire: ModelWire? = nil) async throws {
        chat.wire = wire ?? provider.wire
        chat.wire.waits = Array(repeating: .zero, count: chat.wire.waits.count)
        chat.send("Add a line to the plan", vault: vault) { _ in }
        try await answered()
    }

    private func retry() async throws {
        chat.retry(vault: vault) { _ in }
        try await answered()
    }

    private func answered() async throws {
        for _ in 0..<500 where chat.streaming { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(chat.streaming, "the reply never ended")
    }

    private var reply: ChatMessage { chat.current.messages.last! }
    private var plan: String { (try? vault.read("Plan.md")) ?? "" }

    // MARK: OpenAI's wire

    private static func event(_ object: [String: Any]) -> String {
        "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
    }
    private static func says(_ words: String) -> String { event(["type": "response.output_text.delta", "delta": words]) }
    private static let done = event(["type": "response.completed", "response": [String: Any]()])
    /// The model appends "Ship it" to the plan.
    private static let writes = [
        event(["type": "response.output_item.done",
               "item": ["type": "function_call", "call_id": "c1", "name": "append_to_note", "arguments": #"{"path":"Plan.md","text":"Ship it"}"#]]),
        done,
    ]

    func testADroppedConnectionIsAskedAgain() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .drops([Self.says("Added a li")]), .unreachable, .lines([Self.says("Added a line."), Self.done])])
        try await ask(provider)
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.text, "Added a line.", "the words of the cut answer are not said twice")
        XCTAssertEqual(plan.components(separatedBy: "Ship it").count, 2, "written once")
        XCTAssertEqual(provider.asked.count, 4)
        XCTAssertEqual(Set(provider.asked.dropFirst()).count, 1, "the same round, asked again as it was")
    }

    func testAnAnswerThatEndsHalfwayIsAskedAgain() async throws {
        try await ask(ScriptedProvider([.lines([Self.says("Half an ans")]), .lines([Self.says("A whole answer."), Self.done])]))
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.text, "A whole answer.")
    }

    func testABusyProviderIsAskedAgainARefusalIsNot() async throws {
        let provider = ScriptedProvider([.refuses(503), .refuses(401)])
        try await ask(provider)
        XCTAssertEqual(provider.asked.count, 2)
        XCTAssertNotNil(reply.error)
    }

    func testRetryGoesOnFromTheFinishedSteps() async throws {
        let provider = ScriptedProvider([.lines(Self.writes)] + Array(repeating: .drops([Self.says("Added")]), count: 4))
        try await ask(provider)
        XCTAssertNotNil(reply.error)
        XCTAssertEqual(reply.activity.count, 1)
        let id = reply.id

        provider.then([.lines([Self.says("Added a line."), Self.done])])
        try await retry()
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.id, id)
        XCTAssertEqual(reply.text, "Added a line.")
        XCTAssertEqual(reply.activity.count, 1, "the step is still there, with its Undo")
        XCTAssertEqual(chat.current.messages.count, 2)
        XCTAssertTrue(provider.asked.last!.contains("function_call_output"), "the model gets its finished step back")
        XCTAssertEqual(plan.components(separatedBy: "Ship it").count, 2)
    }

    /// A retry that gets to no answer leaves the longer of the two tries.
    func testARetryWithoutAnAnswerLosesNothing() async throws {
        let half = "Half an answer about the plan", cut = ScriptedProvider(Array(repeating: .drops([Self.says("Half an answer about the plan")]), count: 4))
        try await ask(cut)
        XCTAssertEqual(reply.text, half)
        cut.then([.refuses(401)])
        try await retry()
        XCTAssertNotNil(reply.error)
        XCTAssertEqual(reply.text, half, "refused")
        cut.then([.lines([Self.done])])
        try await retry()
        XCTAssertEqual(reply.text, half, "an empty answer")
        cut.then([.lines([Self.says("Let me check.")] + Self.writes), .refuses(400)])
        try await retry()
        XCTAssertEqual(reply.text, half, "it said less, then failed")
        // On its way when it is stopped: it can't take the next try's answer.
        cut.then([.waits])
        let asked = cut.asked.count
        chat.retry(vault: vault) { _ in }
        XCTAssertEqual(chat.progress.before, half)
        for _ in 0..<500 where cut.asked.count == asked { try await Task.sleep(for: .milliseconds(10)) }
        chat.stop()
        XCTAssertEqual(reply.text, half, "stopped")
        cut.then([.lines([Self.says("Done."), Self.done])])
        try await retry()
        XCTAssertEqual(reply.text, "Done.", "a whole answer takes its place, however short")
    }

    func testRetryWithoutTheStepsTellsWhatIsSaved() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .refuses(400)])
        try await ask(provider)
        XCTAssertNotNil(reply.error)
        // Another model can't take the first one's steps over.
        chat.model = ChatModelChoice(providerID: entry.id, model: "gpt-6-luna")
        provider.then([.lines([Self.says("Done."), Self.done])])
        try await retry()
        XCTAssertEqual(reply.text, "Done.")
        XCTAssertEqual(reply.activity.count, 1, "the change keeps its row and its Undo")
        XCTAssertFalse(provider.asked.last!.contains("function_call_output"))
        XCTAssertTrue(provider.asked.last!.contains("Added to Plan"))
        XCTAssertFalse(chat.current.messages[0].text.contains("Added to Plan"), "said to the model, not in the chat")
    }

    func testAChangeToAPrivateNoteIsNotNamed() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .refuses(429), .lines([Self.says("Done."), Self.done])])
        try await ask(provider)
        try "---\nprivate: true\n---\n# Plan\n".write(to: root.appendingPathComponent("Plan.md"), atomically: true, encoding: .utf8)
        try await retry()
        XCTAssertFalse(provider.asked.last!.contains("Added to Plan"))
        XCTAssertFalse(provider.asked.last!.contains("Plan.md"))
        XCTAssertTrue(provider.asked.last!.contains("a private note"))
    }

    func testAChangeUndoneBeforeRetryIsNotCountedAsMade() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .refuses(429), .lines([Self.says("Done."), Self.done])])
        try await ask(provider)
        XCTAssertNil(chat.undo(reply.activity[0], in: reply, vault: vault))
        try await retry()
        XCTAssertFalse(provider.asked.last!.contains("function_call_output"))
        XCTAssertFalse(provider.asked.last!.contains("Added to Plan"))
    }

    /// A step that read a note the chat may no longer show can't go back.
    func testRetryLeavesOutWhatANoteMadePrivateSaid() async throws {
        _ = try vault.save("# Plan\n- [ ] Call the plumber [[2026-07-06]]\n", to: "Plan.md", base: "# Plan\n")
        let lists = [Self.event(["type": "response.output_item.done", "item": ["type": "function_call", "call_id": "c1", "name": "list_tasks", "arguments": "{}"]]), Self.done]
        let provider = ScriptedProvider([.lines(lists), .refuses(429), .lines([Self.says("Done."), Self.done])])
        try await ask(provider)
        XCTAssertTrue(provider.asked[1].contains("plumber"))
        _ = try vault.save("---\nprivate: true\n---\n# Plan\n- [ ] Call the plumber [[2026-07-06]]\n", to: "Plan.md", base: "# Plan\n- [ ] Call the plumber [[2026-07-06]]\n")
        try await retry()
        XCTAssertEqual(reply.text, "Done.")
        XCTAssertFalse(provider.asked.last!.contains("plumber"))
    }

    /// A request the provider refuses, too long say, isn't sent the same again.
    func testRetryAfterARefusalStartsOver() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .refuses(400), .lines([Self.says("Done."), Self.done])])
        try await ask(provider)
        try await retry()
        XCTAssertFalse(provider.asked.last!.contains("function_call_output"))
        XCTAssertTrue(provider.asked.last!.contains("Added to Plan"))
    }

    /// A locked iPhone shuts the Keychain while the answer goes on.
    func testTheAnswerGoesOnWhenTheKeyCanNoLongerBeRead() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .lines([Self.says("Added a line."), Self.done])])
        let id = entry.id
        try await ask(provider, over: ModelWire { request in
            let answer = try await provider.wire.send(request)
            await MainActor.run { AIStore.shared.remove(id) }
            return answer
        })
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.text, "Added a line.")
    }

    /// iOS may close the app while it answers: the steps, their Undo and
    /// Retry are there when it opens again.
    func testAnUnfinishedReplyIsInTheHistory() async throws {
        // The second round never answers.
        let first = ScriptedProvider([.lines(Self.writes)])
        chat.wire = ModelWire { request in
            if !first.asked.isEmpty { try await Task.sleep(for: .seconds(60)) }
            return try await first.wire.send(request)
        }
        chat.send("Add a line to the plan", vault: vault) { _ in }
        for _ in 0..<500 where reply.activity.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let saved = try XCTUnwrap(ChatHistory().conversation(chat.current.id)?.messages.last)
        XCTAssertEqual(saved.activity.count, 1)
        XCTAssertNotNil(saved.error)
        chat.stop()
        XCTAssertNil(ChatHistory().conversation(chat.current.id)?.messages.last?.error)
    }

    /// A message sent while it answers stops that answer, and tells the model
    /// what it had saved: the same line isn't written twice.
    func testAMessageSentWhileItAnswersGoesOnFromWhatIsSaved() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .waits, .lines([Self.says("Only that, then."), Self.done])])
        chat.wire = provider.wire
        chat.draft = "Add a line to the plan"
        chat.send(chat.draft, vault: vault) { _ in }
        XCTAssertEqual(chat.draft, "")
        for _ in 0..<500 where provider.asked.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        chat.send("  ", vault: vault) { _ in }
        XCTAssertTrue(chat.streaming, "nothing to send stops nothing")

        chat.draft = "Only the plan"
        chat.send(chat.draft, vault: vault) { _ in }
        XCTAssertEqual(chat.draft, "")
        XCTAssertEqual(chat.current.messages.map(\.role), [.user, .assistant, .user, .assistant])
        XCTAssertEqual(chat.current.messages[1].stopped, true)
        // A suggestion tapped, or a request sent, over words being typed.
        chat.draft = "And after lunch"
        try await answered()
        XCTAssertEqual(reply.text, "Only that, then.")
        chat.suggest("Summarize [[Plan]]")
        chat.send(chat.draft, vault: vault) { _ in }
        XCTAssertEqual(chat.draft, "And after lunch", "the person's own words are still to send")
        try await answered()
        XCTAssertTrue(provider.asked[2].contains("Added to Plan"), "the model hears what is saved")
        XCTAssertFalse(chat.current.messages[2].text.contains("Added to Plan"), "said to the model, not in the chat")
        XCTAssertEqual(plan.components(separatedBy: "Ship it").count, 2, "written once")
    }

    /// The path of a private note says things its title doesn't; one made
    /// private later leaves the messages already sent, too.
    func testAPrivateNoteAttachedGoesByItsTitle() async throws {
        func put(_ text: String, _ path: String) throws { try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        func note(_ path: String, _ title: String) -> NoteSummary { NoteSummary(path: path, title: title, preview: "", modified: .now, folder: "") }
        try put("---\nprivate: true\n---\n# Diary\n", "secret-place.md")
        try put("# Trip\n", "trip-file.md")
        let answer = ScriptedProvider.Answer.lines([Self.says("Read."), Self.done])
        let provider = ScriptedProvider([answer, answer, .refuses(400), answer])
        chat.attached = [note("secret-place.md", "Diary"), note("trip-file.md", "Trip"), note("gone-away.md", "Gone")]
        XCTAssertTrue(chat.attachesPrivate(in: vault))
        try await ask(provider)
        XCTAssertTrue(provider.asked[0].contains("(Attached notes: [[Diary]], [[Trip]] (path: trip-file.md), [[Gone]])"), provider.asked[0])
        XCTAssertFalse(provider.asked[0].contains("secret-place") || provider.asked[0].contains("gone-away"))
        XCTAssertEqual(reply.sources, ["secret-place.md", "trip-file.md", "gone-away.md"], "the chat's own chips stay")
        XCTAssertEqual(chat.current.messages[0].shown, "Add a line to the plan\nAttached: Diary, Trip, Gone")

        chat.attached = []
        XCTAssertFalse(chat.attachesPrivate(in: vault))
        try put("---\nprivate: true\n---\n# Trip\n", "trip-file.md")
        try await ask(provider)
        XCTAssertTrue(provider.asked[1].contains("[[Trip]]"))
        XCTAssertFalse(provider.asked[1].contains("trip-file"), "nor in a message sent before")
    }

    /// Retry goes on from what the provider was sent: not with the path of a note made private since.
    func testRetryAfterTheAttachedNoteWasMadePrivateStartsOver() async throws {
        let provider = ScriptedProvider([.lines(Self.writes), .refuses(400), .lines([Self.says("Done."), Self.done])])
        try "# Trip\n".write(to: root.appendingPathComponent("trip-file.md"), atomically: true, encoding: .utf8)
        chat.attached = [NoteSummary(path: "trip-file.md", title: "Trip", preview: "", modified: .now, folder: "")]
        try await ask(provider)
        XCTAssertTrue(provider.asked[0].contains("trip-file"))
        try "---\nprivate: true\n---\n# Trip\n".write(to: root.appendingPathComponent("trip-file.md"), atomically: true, encoding: .utf8)
        try await retry()
        XCTAssertFalse(provider.asked.last!.contains("trip-file"))
        XCTAssertTrue(provider.asked.last!.contains("Added to Plan"))
    }

    func testAnOverloadedProviderIsAskedAgainMidAnswer() async throws {
        let trouble = Self.event(["type": "response.failed", "response": ["error": ["code": "server_error", "message": "Try again"]]])
        try await ask(ScriptedProvider([.lines([Self.says("Half"), trouble]), .lines([Self.says("Whole."), Self.done])]))
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.text, "Whole.")
    }

    func testGeminiAndOpenRouterAreAskedAgainToo() async throws {
        use(.google, "gemini-4-pro")
        func gemini(_ words: String, _ finish: String?) -> String {
            var candidate: [String: Any] = ["content": ["parts": [["text": words]]]]
            candidate["finishReason"] = finish
            return Self.event(["candidates": [candidate]])
        }
        try await ask(ScriptedProvider([.lines([gemini("Half", nil)]), .lines([gemini("Whole.", "STOP")])]))
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.text, "Whole.")

        chat.delete(chat.current.id)
        use(.openrouter, "some/model")
        func choice(_ words: String) -> String { Self.event(["choices": [["delta": ["content": words]]]]) }
        // A server that gives no reason, but says it is done.
        try await ask(ScriptedProvider([.lines([choice("Half")]), .lines([choice("Whole."), "data: [DONE]"])]))
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.text, "Whole.")
    }

    func testClaudeIsAskedAgainToo() async throws {
        use(.anthropic, "claude-opus-5-6")
        let text: [String: Any] = ["type": "text", "text": ""]
        let start = Self.event(["type": "content_block_start", "index": 0, "content_block": text])
        func says(_ words: String) -> String { Self.event(["type": "content_block_delta", "index": 0, "delta": ["type": "text_delta", "text": words]]) }
        try await ask(ScriptedProvider([.lines([start, says("Half")]), .refuses(529), .lines([start, says("Whole."), Self.event(["type": "message_stop"])])]))
        XCTAssertNil(reply.error)
        XCTAssertEqual(reply.text, "Whole.")
    }
}
