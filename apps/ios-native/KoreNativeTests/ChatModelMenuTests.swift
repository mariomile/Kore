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

    func testFeaturedFirstTheRestBehindOtherModels() {
        let anthropic = config(.anthropic, model: "claude-fable-5-2")
        let sections = ModelSections.sections(hosts: [], providers: [anthropic], models: { $0.info.models },
                                          current: ChatModelChoice(providerID: "p1", model: "claude-sonnet-5-6"), now: day("2026-12-22"))
        XCTAssertEqual(sections.count, 1)
        let s = sections[0]
        XCTAssertEqual(s.title, "Anthropic")
        XCTAssertEqual(s.logo, "Logo-claude")
        XCTAssertEqual(s.via, "API key \u{00B7}\u{00B7}\u{00B7}\u{00B7}\u{00B7}9f2a")
        // The entry's own default model stays in the menu even when not featured.
        XCTAssertEqual(s.featured.map(\.label), ["Opus 5.6", "Sonnet 5.6", "Haiku 5.5", "Fable 5.2"])
        XCTAssertEqual(s.featured.map(\.tier), [.smartest, .balanced, .fastest, .smartest])
        XCTAssertEqual(s.others.map(\.choice.model), ["claude-opus-5-5", "claude-sonnet-5-5", "claude-fable-5", "claude-opus-5", "claude-sonnet-5"])
        XCTAssertEqual(ModelSections.otherCount(sections), 5)
    }

    func testNewForAMonth() {
        let chatgpt = config(.chatgpt, model: "gpt-6.2-sol", hint: "")
        func astra(_ now: String) -> ModelMenuItem? {
            ModelSections.sections(hosts: [], providers: [chatgpt], models: { $0.info.models }, current: .apple, now: day(now))[0]
                .featured.first { $0.choice.model == "gpt-6.3-astra" }
        }
        XCTAssertEqual(astra("2026-12-20")?.isNew, true)
        XCTAssertEqual(astra("2027-01-20")?.isNew, false)
        XCTAssertEqual(ModelSections.via(chatgpt), "signed in")
    }

    func testLiveListTakesTheCatalogTiers() {
        let google = config(.google, model: "gemini-4-carbon")
        let live = [AIModelOption(id: "gemini-5-preview", label: "Gemini 5 Preview", contextWindow: 0),
                    AIModelOption(id: "gemini-4-carbon", label: "Gemini 4 Carbon", contextWindow: 0)]
        let s = ModelSections.sections(hosts: [], providers: [google], models: { _ in live }, current: .apple)[0]
        XCTAssertEqual(s.featured.map(\.choice.model), ["gemini-4-carbon"])
        XCTAssertEqual(s.featured.first?.tier, .smartest)
        XCTAssertEqual(s.others.map(\.choice.model), ["gemini-5-preview"])
    }

    func testCustomEndpointShowsItsFirstThree() {
        var local = config(.openAICompatible, model: "a", hint: "")
        local.baseURL = "http://localhost:1234/v1"
        let live = ["a", "b", "c", "d"].map { AIModelOption(id: $0, label: $0.uppercased(), contextWindow: 0) }
        let s = ModelSections.sections(hosts: [], providers: [local], models: { _ in live }, current: .apple)[0]
        XCTAssertEqual(s.featured.map(\.label), ["A", "B", "C"])
        XCTAssertEqual(s.others.map(\.label), ["D"])
        XCTAssertEqual(s.via, "localhost")
    }

    func testHostSectionKeepsThePickedModel() {
        let host = HostEngine(id: "claude-cli", name: "Claude Code", logo: "Logo-claude", via: "your subscription", models: [
            AIModelOption(id: "opus", label: "Opus 5.6", contextWindow: 0, tier: .smartest, featured: true),
            AIModelOption(id: "fable", label: "Fable 5.2", contextWindow: 0),
        ], make: { _, _, _ in DemoEngine() })
        let s = ModelSections.sections(hosts: [host], providers: [], models: { $0.info.models },
                                   current: ChatModelChoice(providerID: "claude-cli", model: "fable"))[0]
        XCTAssertEqual(s.via, "your subscription")
        XCTAssertEqual(s.featured.map(\.choice.model), ["opus", "fable"])
        XCTAssertTrue(s.others.isEmpty)
    }

    func testTheUserDecidesWhatTheMenuLists() {
        let anthropic = config(.anthropic, model: "claude-opus-5-6")
        let opus = ChatModelChoice(providerID: "p1", model: "claude-opus-5-6")
        let haiku = ChatModelChoice(providerID: "p1", model: "claude-haiku-5-5")
        let fable = ChatModelChoice(providerID: "p1", model: "claude-fable-5-2")
        func menu(_ listed: [String: Bool], current: ChatModelChoice = .apple) -> [String] {
            ModelSections.sections(hosts: [], providers: [anthropic], models: { $0.info.models },
                                   current: current, listed: listed, standard: opus)[0].featured.map(\.label)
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
            AIModelOption(id: "opus", label: "Opus 5.6", contextWindow: 0),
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

    func testTouchedNotesAreReadOrChangedOnly() {
        let lines = [
            ToolActivity(tool: "search_notes", summary: "Searched", paths: ["a.md", "b.md", "c.md"]),
            ToolActivity(tool: "read_notes", summary: "Read A", paths: ["a.md"]),
            ToolActivity(tool: "edit_note", summary: "Edited A", paths: ["a.md"]),
            ToolActivity(tool: "read_notes", summary: "Read D", paths: ["d.md"]),
            ToolActivity(tool: "edit_note", summary: "Edited E", paths: ["e.md"], undone: true),
            ToolActivity(tool: "read_notes", summary: "Failed", paths: ["f.md"], failed: true),
        ]
        let touched = ActivityRuns.touched(lines)
        XCTAssertEqual(touched.map(\.path), ["a.md", "d.md", "e.md"])
        XCTAssertEqual(touched.map(\.edited), [true, false, false])
        XCTAssertEqual(ActivityRuns.touched(lines, limit: 1).map(\.path), ["a.md"])
        // A note changed after the cards are full still gets one, marked.
        let late = [
            ToolActivity(tool: "read_notes", summary: "Read", paths: ["r1.md", "r2.md", "r3.md"]),
            ToolActivity(tool: "edit_note", summary: "Edited", paths: ["e.md"]),
        ]
        XCTAssertEqual(ActivityRuns.touched(late, limit: 2).map(\.path), ["r1.md", "e.md"])
        XCTAssertEqual(ActivityRuns.touched(late, limit: 2).map(\.edited), [false, true])
    }

    @MainActor
    func testSplitNotesRideTheContext() throws {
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
        chat.showSplit([note("a.md"), note("b.md"), note("p.md"), note("c.md"), note("gone.md")], vault: vault)
        XCTAssertEqual(chat.splitNotes.map(\.path), ["a.md", "b.md", "c.md"])
        XCTAssertEqual(chat.splitContext.map(\.path), ["b.md", "c.md"])
        chat.hiddenSplit.insert("c.md")
        XCTAssertEqual(chat.context.map(\.path), ["a.md", "b.md"])
        // A new chat brings back every note of the split.
        chat.newChat()
        XCTAssertTrue(chat.hiddenSplit.isEmpty)
        XCTAssertEqual(chat.context.map(\.path), ["a.md", "b.md", "c.md"])
    }
}
