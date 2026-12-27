import XCTest
@testable import Kore_Native

/// The composer's model menu (Chat/ModelSections.swift), the notes a reply
/// touched, and the split's notes riding a chat's context.
final class ChatModelMenuTests: XCTestCase {
    private func day(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f.date(from: s)!
    }

    private func config(_ provider: AIProviderID, model: String, id: String = "p1", hint: String = "9f2a") -> AIProviderConfig {
        AIProviderConfig(id: id, provider: provider, model: model, baseURL: nil, keyHint: hint)
    }

    func testCatalogKeepsTheCurrentModels() {
        let openai = AICatalog.info(.openai).models
        XCTAssertEqual(openai.first?.id, "gpt-6.3-astra")
        XCTAssertEqual(openai.filter(\.featured).map(\.id), ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6-luna"])
        // Retired by Google on 2026-12-15.
        XCTAssertFalse(AICatalog.info(.google).models.contains { $0.id == "gemini-4-argon" })
        for provider in AICatalog.providers {
            XCTAssertFalse(provider.models.filter(\.featured).isEmpty, "\(provider.id) lists nothing in the menu")
        }
    }

    func testCurrentModelsAreListedTheRestOnlyInSettings() {
        let anthropic = config(.anthropic, model: "claude-fable-5-2")
        let sections = ModelSections.sections(hosts: [], providers: [anthropic], models: { $0.info.models },
                                          current: ChatModelChoice(providerID: "p1", model: "claude-sonnet-5-6"), now: day("2026-12-22"))
        XCTAssertEqual(sections.count, 1)
        let s = sections[0]
        XCTAssertEqual(s.title, "Claude")
        XCTAssertEqual(s.logo, "Logo-claude")
        XCTAssertEqual(s.via, "API key \u{00B7}\u{00B7}\u{00B7}\u{00B7}\u{00B7}9f2a")
        // The entry's own default model stays in the menu even when not featured.
        XCTAssertEqual(s.listed.map(\.label), ["Opus 5.6", "Sonnet 5.6", "Haiku 5.5", "Fable 5.2"])
        XCTAssertEqual(s.listed.map(\.tier), [.smartest, .balanced, .fastest, .smartest])
        XCTAssertEqual(s.models.filter { !$0.listed }.map(\.choice.model), ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5", "claude-opus-5", "claude-sonnet-5"])
    }

    func testNewForAMonth() {
        let chatgpt = config(.chatgpt, model: "gpt-6.2-sol", hint: "")
        func astra(_ now: String) -> ModelMenuItem? {
            ModelSections.sections(hosts: [], providers: [chatgpt], models: { $0.info.models }, current: .apple, now: day(now))[0]
                .listed.first { $0.choice.model == "gpt-6.3-astra" }
        }
        XCTAssertEqual(astra("2026-12-20")?.isNew, true)
        XCTAssertEqual(astra("2027-01-20")?.isNew, false)
        XCTAssertEqual(ModelSections.via(chatgpt), "Signed in")
    }

    func testLiveListTakesTheCatalogTiers() {
        let google = config(.google, model: "gemini-4-carbon")
        let live = [AIModelOption(id: "gemini-5-preview", label: "Gemini 5 Preview"),
                    AIModelOption(id: "gemini-4-carbon", label: "Gemini 4 Carbon")]
        let s = ModelSections.sections(hosts: [], providers: [google], models: { _ in live }, current: .apple)[0]
        XCTAssertEqual(s.listed.map(\.choice.model), ["gemini-4-carbon"])
        XCTAssertEqual(s.listed.first?.tier, .smartest)
        XCTAssertEqual(s.models.filter { !$0.listed }.map(\.choice.model), ["gemini-5-preview"])
    }

    func testCustomEndpointShowsItsFirstThree() {
        var local = config(.openAICompatible, model: "a", hint: "")
        local.baseURL = "http://localhost:1234/v1"
        let live = ["a", "b", "c", "d"].map { AIModelOption(id: $0, label: $0.uppercased()) }
        let s = ModelSections.sections(hosts: [], providers: [local], models: { _ in live }, current: .apple)[0]
        XCTAssertEqual(s.listed.map(\.label), ["A", "B", "C"])
        XCTAssertEqual(s.models.filter { !$0.listed }.map(\.label), ["D"])
        XCTAssertEqual(s.via, "localhost")
    }

    func testHostSectionKeepsThePickedModel() {
        let host = HostEngine(id: "claude-cli", name: "Claude Code", logo: "Logo-claude", maker: "Claude", via: "your subscription", models: [
            AIModelOption(id: "opus", label: "Opus 5.6", tier: .smartest, featured: true),
            AIModelOption(id: "fable", label: "Fable 5.2"),
        ], make: { _, _, _ in DemoEngine() })
        let s = ModelSections.sections(hosts: [host], providers: [], models: { $0.info.models },
                                   current: ChatModelChoice(providerID: "claude-cli", model: "fable"))[0]
        XCTAssertEqual(s.title, "Claude")
        XCTAssertEqual(s.via, "Claude Code")
        XCTAssertEqual(s.listed.map(\.choice.model), ["opus", "fable"])
        XCTAssertEqual(s.models.count, 2)
    }

    func testTheUserDecidesWhatTheMenuLists() {
        let anthropic = config(.anthropic, model: "claude-opus-5-6")
        let opus = ChatModelChoice(providerID: "p1", model: "claude-opus-5-6")
        let haiku = ChatModelChoice(providerID: "p1", model: "claude-haiku-5-5")
        let fable = ChatModelChoice(providerID: "p1", model: "claude-fable-5-2")
        func menu(_ listed: [String: Bool], current: ChatModelChoice = .apple) -> [String] {
            ModelSections.sections(hosts: [], providers: [anthropic], models: { $0.info.models },
                                   current: current, listed: listed, standard: opus)[0].listed.map(\.label)
        }
        XCTAssertEqual(menu([haiku.id: false, fable.id: true]), ["Opus 5.6", "Sonnet 5.6", "Fable 5.2"])
        XCTAssertEqual(menu([opus.id: false]), ["Opus 5.6", "Sonnet 5.6", "Haiku 5.5"], "the default never leaves the menu")
        XCTAssertEqual(menu([haiku.id: false], current: haiku), ["Opus 5.6", "Sonnet 5.6", "Haiku 5.5"], "nor does the open chat's model")
    }

    func testEffortFallsToTheLevelUnder() {
        XCTAssertEqual(ChatEffort.xhigh.fitted(to: ChatEffort.allCases), .xhigh)
        XCTAssertEqual(ChatEffort.max.fitted(to: ChatEffort.upToHigh), .high)
        XCTAssertEqual(ChatEffort.low.fitted(to: [.medium, .high]), .medium)
        XCTAssertNil(ChatEffort.high.fitted(to: []))
    }

    func testEffortOnTheWire() {
        func json(_ body: [String: Any]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: body, options: .sortedKeys), as: UTF8.self)
        }
        XCTAssertEqual(json(EffortWire.anthropic(.xhigh)), #"{"output_config":{"effort":"xhigh"}}"#)
        XCTAssertEqual(json(EffortWire.responses(.max, reasons: true)), #"{"reasoning":{"effort":"max","summary":"auto"}}"#)
        XCTAssertEqual(json(EffortWire.responses(nil, reasons: true)), #"{"reasoning":{"summary":"auto"}}"#)
        XCTAssertEqual(json(EffortWire.chatCompletions(.low)), #"{"reasoning":{"effort":"low"}}"#)
        XCTAssertEqual(json(EffortWire.gemini(.high)), #"{"generationConfig":{"thinkingConfig":{"thinkingLevel":"high"}}}"#)
        // A model without effort gets nothing it could refuse.
        for body in [EffortWire.anthropic(nil), EffortWire.responses(nil, reasons: false), EffortWire.chatCompletions(nil), EffortWire.gemini(nil)] {
            XCTAssertTrue(body.isEmpty)
        }
    }

    func testRetiredHostModelsRunTheFirstOne() {
        let host = HostEngine(id: "claude-cli", name: "Claude Code", logo: "Logo-claude", via: "your subscription", models: [
            AIModelOption(id: "opus", label: "Opus 5.6"),
        ], retired: ["default"], make: { _, _, _ in DemoEngine() })
        XCTAssertEqual(host.modelID("default"), "opus")
        XCTAssertEqual(host.modelID(nil), "opus")
        XCTAssertEqual(host.modelID("claude-opus-5"), "claude-opus-5", "a typed model stays as typed")
    }

    @MainActor
    func testAPickStaysInItsChat() throws {
        let store = AIStore.shared, saved = (store.chatModel, store.chatEffort)
        defer {
            store.setChatModel(saved.0 ?? .apple)
            store.setChatEffort(saved.1)
        }
        let entry = store.add(provider: .anthropic, model: "claude-opus-5-6", baseURL: nil, apiKey: "", makeDefault: false)
        defer { store.remove(entry.id) }
        let opus = ChatModelChoice(providerID: entry.id, model: "claude-opus-5-6")
        let sonnet = ChatModelChoice(providerID: entry.id, model: "claude-sonnet-5-6")
        store.setChatModel(opus)
        store.setChatEffort(.high)

        let chat = ChatController()
        chat.model = sonnet
        chat.effort = .max
        XCTAssertEqual(ChatSettings.model, opus, "the default did not move")
        XCTAssertEqual(ChatSettings.effort, .high)
        chat.model = .apple
        XCTAssertNil(chat.effort, "no effort on the device")
        chat.model = sonnet
        XCTAssertEqual(chat.effort, .max, "the picked level comes back")
        chat.newChat()
        XCTAssertEqual(chat.model, opus)
        XCTAssertEqual(chat.effort, .high)
    }

    @MainActor
    func testTheDefaultIsAlwaysListed() {
        let store = AIStore.shared, saved = store.chatModel
        defer { store.setChatModel(saved ?? .apple) }
        let entry = store.add(provider: .anthropic, model: "claude-opus-5-6", baseURL: nil, apiKey: "", makeDefault: false)
        defer { store.remove(entry.id) }
        let opus = ChatModelChoice(providerID: entry.id, model: "claude-opus-5-6")
        let haiku = ChatModelChoice(providerID: entry.id, model: "claude-haiku-5-5")
        store.setChatModel(opus)
        store.setListed(false, opus)
        XCTAssertNil(store.menuChoices[opus.id], "the default can't be hidden")
        store.setListed(false, haiku)
        XCTAssertEqual(store.menuChoices[haiku.id], false)
        store.setChatModel(haiku)
        XCTAssertEqual(store.menuChoices[haiku.id], true, "a hidden model picked as default shows again")
        XCTAssertEqual(store.provider(entry.id)?.model, "claude-haiku-5-5", "the other AI actions follow")
        XCTAssertEqual(store.defaultProvider?.id, entry.id)
    }

    func testAChatSavedBeforePicksStillOpens() throws {
        let old = try JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "title": "Old", "created": 0, "updated": 0, "pinned": false, "messages": []] as [String: Any])
        let chat = try JSONDecoder().decode(Conversation.self, from: old)
        XCTAssertNil(chat.model)
        XCTAssertNil(chat.effort)
    }

    func testChangedNotesCountWhatStillStands() {
        let change = [NoteChange(path: "a.md", before: "1", after: "2")]
        let first = ToolActivity(tool: "edit_note", summary: "Edited A", paths: ["a.md"], changes: change)
        let second = ToolActivity(tool: "set_note_property", summary: "Set A", paths: ["a.md"], changes: change)
        let schema = ToolActivity(tool: "set_tag_schema", summary: "Set", paths: ["tags/book.md", "Dune.md"],
                                  changes: ["tags/book.md", "Dune.md"].map { NoteChange(path: $0, before: "", after: "x") })
        let cli = ToolActivity(tool: "edit_note", summary: "Edited C", paths: ["c.md", "d.md"])
        let failed = ToolActivity(tool: "edit_note", summary: "No", paths: ["f.md"], failed: true)
        let already = ToolActivity(tool: "set_note_type", summary: "Already a book", paths: ["g.md"], changes: [])
        let changed = ActivityRuns.changed([first, second, schema, cli, failed, already])
        XCTAssertEqual(changed.map(\.path), ["a.md", "tags/book.md", "c.md", "d.md"])
        XCTAssertEqual(changed.map(\.count), ["2 changes", "2 changes", "1 change", "1 change"])
        XCTAssertEqual(changed[0].undoable, [second, first], "newest first")
        XCTAssertTrue(changed[2].undoable.isEmpty, "a CLI's own edit has nothing to put back")
        XCTAssertEqual(ActivityRuns.steps([first, failed, already]), [failed, already])

        var undone = second
        undone.undone = true
        let half = ActivityRuns.changed([first, undone])[0]
        XCTAssertEqual(half.count, "1 change")
        XCTAssertEqual(half.undoable, [first])
        XCTAssertFalse(half.undone)
        XCTAssertTrue(ActivityRuns.changed([undone])[0].undone)
    }

    @MainActor
    func testOpenNotesRideTheContext() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("split-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["a", "b", "c"] {
            try "# \(name)\n".write(to: root.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
        }
        try "---\nprivate: true\n---\n# p\n".write(to: root.appendingPathComponent("p.md"), atomically: true, encoding: .utf8)
        let vault = Vault(root: root)
        func note(_ path: String) -> NoteSummary {
            NoteSummary(path: path, title: path, preview: "", modified: .now, folder: "")
        }
        let chat = ChatController()
        chat.newChat()
        chat.attached = [note("a.md")]
        // A private note never joins: its title would reach a cloud model.
        chat.showOpen([note("a.md"), note("b.md"), note("p.md"), note("c.md"), note("gone.md")], vault: vault)
        XCTAssertEqual(chat.openNotes.map(\.path), ["a.md", "b.md", "c.md"])
        XCTAssertEqual(chat.openContext.map(\.path), ["b.md", "c.md"])
        chat.leftOut.insert("c.md")
        XCTAssertEqual(chat.context.map(\.path), ["a.md", "b.md"])
        chat.focus(on: [note("a.md")])
        XCTAssertEqual(chat.attached.map(\.path), ["a.md"], "a note asked about stays attached")
        XCTAssertEqual(chat.context.map(\.path), ["a.md"])
        // The picker's answer is the whole context: what it lacks stays out.
        chat.focus(on: [note("c.md"), note("d.md")])
        XCTAssertEqual(chat.context.map(\.path), ["d.md", "c.md"])
        chat.focus(on: [])
        XCTAssertTrue(chat.context.isEmpty, "All notes")
        // An open note by itself asks nothing.
        chat.newChat()
        chat.send("", vault: vault) { _ in }
        XCTAssertTrue(chat.isEmpty)
        // Made private with the chat open, it goes before the next message.
        try "---\nprivate: true\n---\n# b\n".write(to: root.appendingPathComponent("b.md"), atomically: true, encoding: .utf8)
        UserDefaults.standard.set(true, forKey: "KoreDemoChat")
        defer { UserDefaults.standard.removeObject(forKey: "KoreDemoChat") }
        chat.attached = [note("d.md")]
        chat.send("What is this?", vault: vault) { _ in }
        let sent = chat.current.id
        defer { chat.delete(sent) }
        let question = try XCTUnwrap(chat.current.messages.first?.text)
        XCTAssertTrue(question.contains("a.md") && question.contains("c.md"), question)
        XCTAssertFalse(question.contains("b.md"), question)
        // Only what the user attached counts as used before the answer reads.
        XCTAssertEqual(chat.current.messages.last?.sources, ["d.md"])
        // A new chat brings back every open note.
        chat.newChat()
        XCTAssertTrue(chat.leftOut.isEmpty)
        XCTAssertEqual(chat.context.map(\.path), ["a.md", "c.md"])
    }

    /// The page on top is the tab's note, also when a swipe back is let go.
    @MainActor
    func testTheTabKnowsTheNoteOnScreen() {
        let tab = TabFront(), day = UUID(), note = UUID()
        XCTAssertNil(tab.note)
        tab.show("daily/2026-12-27.md", on: day)
        tab.show("a.md", on: note)
        tab.leave(day)
        XCTAssertEqual(tab.note, "a.md")
        // A swipe back: the day appears under it, then goes again.
        tab.show("daily/2026-12-27.md", on: day)
        tab.leave(day)
        XCTAssertEqual(tab.note, "a.md", "the swipe was let go")
        tab.show("daily/2026-12-27.md", on: day)
        tab.leave(note)
        XCTAssertEqual(tab.note, "daily/2026-12-27.md")
        tab.show("daily/2026-12-28.md", on: day)
        XCTAssertEqual(tab.note, "daily/2026-12-28.md", "another day on the same page")
        tab.leave(day)
        XCTAssertNil(tab.note)
    }
}

/// A reply that is stopped, or left behind, leaves the next one alone.
@MainActor
final class ChatStopTests: XCTestCase {
    private let vault = Vault(root: FileManager.default.temporaryDirectory)

    override func setUp() async throws { UserDefaults.standard.set(true, forKey: "KoreDemoChat") }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: "KoreDemoChat") }

    /// A chat whose reply is on its way.
    private func asking(_ question: String) async throws -> ChatController {
        let chat = ChatController()
        chat.send(question, vault: vault) { _ in }
        for _ in 0..<200 where chat.current.messages.last?.thinking?.text.isEmpty != false { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(chat.streaming)
        return chat
    }

    func testAStoppedReplyLeavesTheNextOneAlone() async throws {
        let chat = try await asking("First")
        defer { chat.delete(chat.current.id) }
        chat.stop()
        XCTAssertFalse(chat.streaming)
        chat.send("Second", vault: vault) { _ in }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(chat.streaming, "the second reply is still on")
        XCTAssertEqual(chat.current.messages.count, 4)
        XCTAssertNil(chat.current.messages[1].error)
    }

    func testANoteWrittenAsTheReplyStopsIsRecorded() async throws {
        let path = "Stopped \(UUID().uuidString).md"
        let (stream, reply) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        reply.finish()
        reply.report(VaultTools.Output(text: "", activity: ToolActivity(tool: "create_note", summary: "Created it"), wrote: [path]))
        for _ in 0..<100 where !AIWrites.entries.contains(where: { $0.path == path }) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(AIWrites.entries.contains { $0.path == path })
        _ = stream
    }

    func testAChatLeftWhileItAnswersStaysInTheHistory() async throws {
        let chat = try await asking("Left halfway")
        let id = chat.current.id
        chat.newChat()
        XCTAssertFalse(chat.streaming)
        let kept = chat.history.conversation(id)
        XCTAssertEqual(kept?.messages.first?.text, "Left halfway")
        XCTAssertNotNil(kept?.messages.last?.thinking?.durationMs, "its thinking came to an end")
        chat.delete(id)
    }

    func testPickingTheChatThatIsAnsweringLeavesItAnswering() async throws {
        let chat = try await asking("First")
        defer { chat.delete(chat.current.id) }
        chat.stop()
        chat.send("Second", vault: vault) { _ in }
        chat.open(chat.current.id)
        XCTAssertTrue(chat.streaming)
        XCTAssertEqual(chat.current.messages.count, 4, "the second question is still there")
    }

    func testAChatDeletedWhileItAnswersIsGoneUntilUndo() async throws {
        let chat = try await asking("Delete me")
        let id = chat.current.id
        chat.delete(id)
        XCTAssertNil(chat.history.conversation(id))
        XCTAssertFalse(ChatHistory.storedIDs().contains(id))
        chat.undoDelete()
        XCTAssertEqual(chat.current.id, id)
        XCTAssertFalse(chat.streaming)
        XCTAssertNotNil(chat.current.messages.last?.thinking?.durationMs, "what it had thought so far is back")
        XCTAssertEqual(ChatPreview.line(of: chat.current), "Stopped before the end")
        chat.delete(id)
    }
}
