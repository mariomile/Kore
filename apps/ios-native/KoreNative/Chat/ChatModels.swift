import Foundation

// Kore's chat on the iPhone, natively: the conversation, the models that can
// answer it, and the history kept on the device. The tools the models call
// live in VaultTools.swift; the screen in UI/ChatScreen.swift.

/// One line of tool work under a reply ("Searched notes for budget"), the
/// same activity rows Kore's chat shows.
struct ToolActivity: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    let tool: String
    let summary: String
    var paths: [String] = []
    var failed = false
    /// What this line changed in the vault, so the chat can undo it (#860):
    /// the text before (nil when the line created the note) and after.
    /// Optional so conversations saved before it still open.
    var changes: [NoteChange]? = nil
    /// Set once the user pressed Undo on this line.
    var undone: Bool? = nil
    /// A helper's step, taken while the model itself may be mid-sentence.
    var aside: Bool? = nil

    /// The page this line made or changed.
    var page: String? { PageTools.writes.contains(tool) && !failed ? paths.first : nil }

    /// The name of the page it changed, which the line shows bold.
    var changedPage: String? = nil

    /// A tool's code name as plain words: "list_issues" and "ListIssues" are "list issues".
    static func words(_ name: String) -> String {
        name.replacing(#/([a-z0-9])([A-Z])/#) { "\($0.1) \($0.2)" }
            .replacing(#/[_-]+/#, with: " ").trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// The connector and the action of an MCP tool (`mcp__linear__list_issues`:
    /// "Linear", "list issues"). One added on claude.ai says so in its code name.
    static func connector(_ tool: String) -> (name: String, action: String)? {
        let parts = tool.components(separatedBy: "__")
        guard parts.count > 2, parts[0] == "mcp" else { return nil }
        let name = parts[1].replacing(#/^claude_ai_/#, with: "").replacing(#/[_-]+/#, with: " ")
        return (name.prefix(1).uppercased() + name.dropFirst(), words(parts[2...].joined(separator: " ")))
    }

    /// The step of a tool Kore has no words of its own for.
    static func used(_ tool: String) -> String {
        connector(tool).map { "Used \($0.name): \($0.action)" } ?? "Used \(words(tool))"
    }

    /// The Kore icon for this tool's row.
    var icon: String {
        switch tool {
        case "search_notes", "library": "Search"
        case "read_notes", "read_properties", "active_note", "open_note": "Note"
        case "list_recent_notes", "list_daily_notes": "History"
        case "list_tags", "set_note_type": "Hash"
        case "list_tag_icons", "set_tag_icon": "Sym-smile"
        case "set_tag_schema": "LayoutGrid"
        case "list_tasks", "complete_task": "CheckCircle"
        case "add_to_today", "append_to_note", "edit_note", "create_note", "set_note_property": "Pencil"
        case "list_collection": "LayoutGrid"
        case "note_neighborhood", "draw_canvas": "Graph"
        case "vault_guide", "load_skill": "Book"
        case "read_assets": "Image"
        case "open_web_page", "read_web_page": "Globe"
        case "remember", "record_decision", "log_episode": "Notebook"
        case PageTools.make: "CheckCircle"
        case PageTools.change: "Pencil"
        case "page_guide", "read_page": LivePageEntry.standard
        case "forget": "Archive"
        case "open_loop", "update_loop", "close_loop": "Flag"
        default: "Sparkles"
        }
    }

    /// The connector's own logo, which stands in for the icon.
    var logo: String? { ToolLogo.asset(tool) }
}

/// One note a chat tool changed: enough to put it back while nobody else touched it.
struct NoteChange: Codable, Hashable, Sendable {
    let path: String
    let before: String?
    let after: String
}

struct ChatMessage: Codable, Hashable, Identifiable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }
    var id = UUID()
    let role: Role
    var text: String
    var activity: [ToolActivity] = []
    /// Set when the reply stopped on an error; shown under it with Retry.
    var error: String?
    /// Set when the user stopped the reply.
    var stopped: Bool? = nil
    /// An answer written by the on-device model: it may quote private notes,
    /// so it is never sent on to a cloud model.
    var onDevice: Bool? = nil
    /// Photos sent with a user message: file names in `ChatImages.folder`.
    var images: [String]? = nil
    /// Files sent with a user message (PDF, text, Markdown, CSV, JSON).
    /// Optional so conversations saved before it still open.
    var files: [ChatFileRef]? = nil
    /// On a reply: the reasoning summary and how long it took.
    var thinking: ChatThinking? = nil
    /// On a reply: paths of the notes that rode along with the question.
    var sources: [String]? = nil

    private static let attached = "\n\n(Attached notes: "

    /// The line that names the notes riding along with a question, for the
    /// model's eyes: `[[Title]] (path: a/b.md)` each.
    static func attaching(_ notes: [String]) -> String {
        notes.isEmpty ? "" : attached + notes.joined(separator: ", ") + ")"
    }

    /// The message as it was typed, without that line.
    var typed: String {
        guard role == .user, let range = text.range(of: Self.attached) else { return text }
        return String(text[..<range.lowerBound])
    }

    /// The question as its bubble shows it: the words, then those notes' names.
    var shown: String {
        guard let notes = Self.attachedNotes(in: text) else { return text }
        let names = notes.dropLast().components(separatedBy: ", ")
            .compactMap { $0.components(separatedBy: " (path:").first?.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) }
        return (typed.isEmpty ? "" : typed + "\n") + "Attached: " + names.joined(separator: ", ")
    }

    /// That line's notes, as it names them; nil without one.
    static func attachedNotes(in question: String) -> Substring? {
        question.range(of: attached).map { question[$0.upperBound...] }
    }

    /// Takes back the words and thoughts that came after `earlier`; the steps
    /// taken stay.
    mutating func unsay(since earlier: ChatMessage) {
        text = earlier.text
        thinking = earlier.thinking
    }
}

struct Conversation: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var created = Date()
    var updated = Date()
    var pinned = false
    var messages: [ChatMessage] = []
    /// The page this conversation made or was opened to change. Optional so
    /// conversations saved before it still open.
    var page: String? = nil

    /// The lines that carry a page's card, each with its page: the first one
    /// that tells of it. A correction updates the card that is there.
    var pageCards: [UUID: String] {
        var seen: Set<String> = [], cards: [UUID: String] = [:]
        for line in messages.flatMap(\.activity) {
            guard let page = line.page, seen.insert(page).inserted else { continue }
            cards[line.id] = page
        }
        return cards
    }

    /// The correction that Undo takes back: the last one still standing.
    var pageUndo: ToolActivity? {
        messages.lazy.flatMap(\.activity).last { $0.tool == PageTools.change && $0.page != nil && $0.undone != true }
    }

    /// The model and effort picked in this chat; nil follows the default.
    /// Optional so conversations saved before them still open.
    var model: ChatModelChoice? = nil
    var effort: ChatEffort? = nil

    /// The transcript as a note body, as Kore's chatToMarkdown (core
    /// ai/chat/export.ts): each question and the prose of its answer, turns
    /// split by a rule; tool activity and errors are left out, photos counted.
    var markdown: String {
        var sections: [String] = []
        var turn: [String] = []
        for message in messages {
            switch message.role {
            case .user:
                if !turn.isEmpty { sections.append(turn.joined(separator: "\n\n")); turn = [] }
                let count = message.images?.count ?? 0
                let names = (message.files ?? []).map(\.name).joined(separator: ", ")
                let block = [message.typed.trimmingCharacters(in: .whitespacesAndNewlines),
                             count == 0 ? "" : "_[\(count) \(count == 1 ? "image" : "images") attached]_",
                             names.isEmpty ? "" : "_[attached: \(names)]_"]
                    .filter { !$0.isEmpty }.joined(separator: "\n\n")
                if !block.isEmpty { turn.append("**You:**\n\n" + block) }
            case .assistant:
                let prose = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !prose.isEmpty { turn.append("**Assistant:**\n\n" + prose) }
            }
        }
        if !turn.isEmpty { sections.append(turn.joined(separator: "\n\n")) }
        return sections.joined(separator: "\n\n---\n\n")
    }
}

/// The model a chat uses: Apple's, which runs on the iPhone (free, offline,
/// and the only one allowed to read `private: true` notes), or one model of a
/// provider the user added (Settings, AI).
struct ChatModelChoice: Codable, Hashable, Identifiable, Sendable {
    /// The `AIProviderConfig.id`; nil for the on-device model.
    var providerID: String?
    var model: String

    static let apple = ChatModelChoice(providerID: nil, model: "apple")

    var id: String { (providerID ?? "apple") + "/" + model }
    var onDevice: Bool { providerID == nil }
    /// Its provider's entry, set to this model.
    var config: AIProviderConfig? {
        guard var entry = providerID.flatMap({ AIStore.shared.provider($0) }) else { return nil }
        entry.model = model
        return entry
    }
    /// The host's own engine this choice names (the Mac's Claude Code CLI).
    var host: HostEngine? { HostEngines.find(providerID) }

    var name: String {
        if let host { return host.label(model) }
        guard let config else { return "Apple Intelligence" }
        return AICatalog.modelLabel(config.provider, model)
    }

    var short: String {
        if let host { return host.label(model) }
        guard let config else { return "On device" }
        return ModelSections.shortLabel(AICatalog.modelLabel(config.provider, model))
    }

    var detail: String {
        if let host { return host.name }
        guard let config else { return "Free, private, works offline. Reads private notes." }
        return config.label
    }

    var icon: String { onDevice ? "Lock" : "Cloud" }
    /// What the model is for (the menu's Smartest, Balanced, Fastest).
    var tier: ModelTier? { option?.tier }
    /// The effort levels the model takes, lowest first; empty for none.
    var efforts: [ChatEffort] { option?.efforts ?? [] }
    /// The model's entry in its engine's list, when it has one.
    private var option: AIModelOption? {
        if let host { return host.models.first { $0.id == model } }
        return config.flatMap { AICatalog.option($0.provider, model) }
    }
    /// The same choice on a model its engine still offers.
    var current: ChatModelChoice {
        guard let host else { return self }
        return ChatModelChoice(providerID: host.id, model: host.modelID(model))
    }
    /// Its provider is still set up on this device.
    var available: Bool { onDevice || config != nil || AIStore.shared.hosts.contains { $0.id == providerID } }
    /// The provider's own mark; nil for on-device and custom endpoints.
    var logo: String? { host?.logo ?? config?.info.logo }
}

/// How hard a cloud model thinks before it answers. The raw values are the
/// words every provider's API and CLI take.
enum ChatEffort: String, Codable, CaseIterable, Identifiable, Sendable {
    case low, medium, high, xhigh, max

    /// What Gemini and the older GPT models take.
    static let upToHigh: [ChatEffort] = [.low, .medium, .high]

    var id: String { rawValue }
    var name: String { self == .xhigh ? "Extra high" : rawValue.capitalized }
    /// The name where five sit in a row.
    var shortName: String { self == .xhigh ? "Extra" : name }

    /// This level where `levels` has it, else the closest one under it, else
    /// the lowest; nil for a model without effort.
    func fitted(to levels: [ChatEffort]) -> ChatEffort? {
        let order = Self.allCases
        let under = order.prefix(through: order.firstIndex(of: self)!)
        return under.last { levels.contains($0) } ?? levels.first
    }
}

/// What a model streams back while it answers.
enum ChatEvent: Sendable {
    case text(String)
    /// The model is writing a tool call: a long note takes seconds. `began`
    /// follows once the call is whole.
    case calling(String)
    /// A tool call starts, with the notes it names.
    case began(String, notes: [String])
    /// The tool that began is over.
    case ended
    case activity(ToolActivity)
    /// More of the model's reasoning summary.
    case reasoning(String)
    /// A tool changed a note: the screens showing it reload.
    case wrote(String)
    /// What was said so far stands. With a checkpoint the reply can also go on
    /// from here later; a CLI, which keeps its own rounds, has none to give.
    case checkpoint(ReplyCheckpoint?)
    /// The connection dropped and the engine asks again: what the model said
    /// since the last checkpoint is coming a second time.
    case again
}

/// A reply's finished rounds as its provider takes them back, so Retry goes on
/// from there. Kept in memory only.
struct ReplyCheckpoint: @unchecked Sendable {
    /// JSON values on the wire of one model. Nothing changes them once here,
    /// which is what makes them safe to pass between tasks.
    let messages: [[String: Any]]
}

extension AsyncThrowingStream.Continuation where Element == ChatEvent {
    /// Tells the chat what a tool did. A reply stopped while the tool ran
    /// listens no more, and the note it wrote is recorded all the same.
    func report(_ output: VaultTools.Output) {
        yield(.activity(output.activity))
        for path in output.wrote {
            guard case .terminated = yield(.wrote(path)) else { continue }
            Task { @MainActor in AIWrites.landed(path) }
        }
    }
}

enum ChatError: LocalizedError {
    case noKey, refused, appleUnavailable(String), cutOff, tooManySteps, interrupted

    var errorDescription: String? {
        switch self {
        case .noKey: "Add an AI provider in Settings to use a cloud model."
        case .refused: "Claude declined to answer this one."
        case .appleUnavailable(let why): why
        case .interrupted: "Kore was closed before the answer was finished."
        case .cutOff: "The answer was too long and stopped early."
        case .tooManySteps: "Claude looked through too many notes without an answer. Try a narrower question."
        }
    }
}

/// A model that answers a conversation. `history` ends with the new user
/// message; the stream yields text and tool activity as they happen.
protocol ChatEngine: Sendable {
    func reply(to history: [ChatMessage], tools: VaultTools) -> AsyncThrowingStream<ChatEvent, Error>
}

extension ChatEngine {
    /// The words alone of a one-off prompt's answer: a selection action.
    func text(for prompt: String, tools: VaultTools) -> AsyncThrowingStream<String, Error> {
        let events = reply(to: [ChatMessage(role: .user, text: prompt)], tools: tools)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var said = false
                    for try await event in events {
                        switch event {
                        case .text(let chunk):
                            said = said || !chunk.isEmpty
                            continuation.yield(chunk)
                        // Words already handed over can't be taken back.
                        case .again where said: throw ModelWire.cut
                        default: break
                        }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// An engine the host app brings beside the providers: the Mac's Claude Code
/// CLI, which answers on the user's subscription as the Kore Mac app does.
/// The iPhone registers none. `make` gets Kore's chat brief, the model id and
/// the effort (nil for a model without one).
struct HostEngine: Sendable {
    let id: String
    let name: String
    let logo: String?
    /// Whose models it runs ("Claude" for Claude Code); nil when they are its own.
    var maker: String? = nil
    /// How it is paid for ("your subscription").
    var via = ""
    /// Its models; the first is what runs when nobody picked one.
    let models: [AIModelOption]
    /// Ids Kore once listed and the engine no longer offers: they run the first model.
    var retired: Set<String> = []
    /// False for an engine that only reads notes (the Mac's Cursor CLI): its
    /// brief says so and automations never run on it.
    var canEdit = true
    /// Whether this device has it; may block, so ask off the main thread.
    var installed: @Sendable () -> Bool = { true }
    let make: @Sendable (_ system: String, _ model: String, _ effort: ChatEffort?) -> ChatEngine

    /// The id to run for a saved one; a model outside the list is kept as typed.
    func modelID(_ saved: String?) -> String {
        guard let saved, !saved.isEmpty, !retired.contains(saved) else { return models[0].id }
        return saved
    }

    /// The engine for a saved model id, the effort fitted to what the model takes.
    func engine(system: String, model saved: String?, effort: ChatEffort) -> ChatEngine {
        let id = modelID(saved)
        return make(system, id, effort.fitted(to: models.first { $0.id == id }?.efforts ?? []))
    }

    func label(_ model: String) -> String { models.first { $0.id == model }?.label ?? model }
}

enum HostEngines {
    /// Set once at launch, before any chat opens.
    nonisolated(unsafe) static var all: [HostEngine] = []
    static func find(_ id: String?) -> HostEngine? { id.flatMap { id in all.first { $0.id == id } } }
}

/// The chat's settings, kept in UserDefaults (the keys are in the Keychain).
enum ChatSettings {
    private static let defaults = UserDefaults.standard

    /// The default model, for new chats and automations: the saved one while
    /// its provider still exists, else the default provider's, else Apple's.
    static var model: ChatModelChoice {
        get {
            if let saved = AIStore.shared.chatModel, saved.available { return saved.current }
            if let provider = AIStore.shared.defaultProvider { return ChatModelChoice(providerID: provider.id, model: provider.model) }
            if let host = AIStore.shared.hosts.first { return ChatModelChoice(providerID: host.id, model: host.modelID(nil)) }
            return .apple
        }
        set { AIStore.shared.setChatModel(newValue) }
    }

    /// The default effort; a model that lacks it takes the closest one under it.
    static var effort: ChatEffort {
        get { AIStore.shared.chatEffort }
        set { AIStore.shared.setChatEffort(newValue) }
    }

    /// What the greeting calls the user ("Good evening, Mario"); empty for none.
    static var name: String {
        get { defaults.string(forKey: "chat.name") ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "chat.name") }
    }

    static let instructionsKey = "chat.instructions"

    static var customInstructions: String {
        get { defaults.string(forKey: instructionsKey) ?? "" }
        set { defaults.set(newValue, forKey: instructionsKey) }
    }

    /// Kore's chat brief: answer from the vault, cite notes as [[links]].
    static func systemPrompt(today: String, onDevice: Bool, canEdit: Bool = true, memory: Bool = false) -> String {
        var prompt = """
        You are Kore, the assistant inside the user's notes app. Their notes are a vault of Markdown files. \
        Today is \(today).
        Answer from their notes: search and read before you answer anything about their work, people, \
        projects or plans, and say so plainly when the notes don't hold the answer.
        Attached notes are the ones the user has open or picked: "this note" means them. A question about \
        something else still searches the whole vault.
        When you mention a note, write its title as a wiki link, like [[Project Atlas]], so the user can tap it.
        When one note is the answer's centerpiece and the user should open it, you may also put ::note{path="notes/x.md"} on a line of its own: the app shows that line as a card that opens the note. Use the exact path a tool returned, at most a few cards per reply, never inside a sentence.
        You can change notes: add to today's daily note, append to a note, edit a note, create one, and \
        complete a task. Do it when asked, then say in one line what you changed.
        To say what a note is (a #book, part of #project), call set_note_type, never write the hashtag into its text.
        To change how a type looks, call list_tags for its current icon and list_tag_icons for the symbol names the app can draw, then call set_tag_icon with one of those names exactly: never a guessed name, and never by editing the tags/ definition note by hand.
        To change what a type tracks (its collection columns and the fields its notes get), call list_collection first to read the schema it has now, then call set_tag_schema with the whole list you want: every property you keep plus your change, in order. A property you leave out is removed, so never send only the one you are adding. When a property\u{2019}s key changes, set "replaces" to the old key so the notes\u{2019} stored values move with it. Rollup, reverse and formula properties cannot be created this way: pass them back unchanged, or tell the user to set them up on the type\u{2019}s page.
        Write short, plain answers in the user's language. Use Markdown lists only for parallel items.
        """
        if memory {
            prompt += "\nThis vault keeps a memory (cyber-brain). Keep what will matter later with remember, open_loop and record_decision as it comes up, and end a session that read or changed the vault with one log_episode."
        }
        if onDevice {
            prompt += "\nYou can't make or change pages (live views of the notes, dashboards, trackers): when asked for one, say that it takes one of the cloud models."
        } else {
            prompt += "\nSome notes are private and stay on the device: tools leave them out, so don't guess what they say."
            if canEdit { prompt += "\n" + CollectionFence.guide }
        }
        let custom = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { prompt += "\n\nThe user's own instructions:\n" + custom }
        return prompt
    }
}
