import Foundation
import Observation

/// The open conversation and the reply streaming into it. The screen reads
/// it; history, settings and models sit behind it.
@MainActor
@Observable
final class ChatController {
    let history = ChatHistory()
    private(set) var current = Conversation(title: "New chat")
    private(set) var streaming = false
    /// The model that answers this chat: the one picked in it, else the
    /// default from Settings. A pick stays in its chat.
    var model: ChatModelChoice {
        get { current.model.flatMap { $0.available ? $0.current : nil } ?? ChatSettings.model }
        set { current.model = newValue; savePick() }
    }
    /// The effort this chat runs at, fitted to what its model takes; nil for
    /// a model without effort. Going back to a model with more levels brings
    /// back the level that was picked.
    var effort: ChatEffort? {
        get { (current.effort ?? ChatSettings.effort).fitted(to: model.efforts) }
        set { current.effort = newValue; savePick() }
    }
    /// Keeps a pick made in a chat that is already in the history; a running
    /// reply saves it when it ends.
    private func savePick() {
        if !current.messages.isEmpty, !streaming { history.save(current) }
    }
    /// Notes the user attached to the next message.
    var attached: [NoteSummary] = []
    /// Photos the user added to the next message.
    var attachedImages: [ChatImage] = []
    /// Files (PDF, text, Markdown, CSV, JSON) the user added to the next message.
    var attachedFiles: [ChatFile] = []
    /// The notes on screen next to the chat in a split (the Mac's ChatPage
    /// sets them with `showSplit` as the split changes): they ride every
    /// message, as the attached notes do, and show as pills over the field
    /// until the user takes one off (`hiddenSplit`).
    private(set) var splitNotes: [NoteSummary] = []
    /// Split notes the user took off this conversation's context.
    var hiddenSplit: Set<String> = []

    /// The split notes still in the context, without the ones also attached.
    var splitContext: [NoteSummary] {
        splitNotes.filter { note in !hiddenSplit.contains(note.path) && !attached.contains { $0.path == note.path } }
    }

    /// Every note the next message carries: attached first, then the split's.
    var context: [NoteSummary] { attached + splitContext }

    /// The notes on screen next to the chat. A `private: true` note (or one
    /// that can't be read now) never joins: its title and path would reach a
    /// cloud model in the message itself.
    func showSplit(_ notes: [NoteSummary], vault: Vault) {
        let shared = notes.filter { note in (try? vault.read(note.path)).map { !NoteText.isPrivate($0) } ?? false }
        if shared.map(\.path) != splitNotes.map(\.path) { splitNotes = shared }
    }
    /// Extra instructions for the whole conversation (Tauri's
    /// setInstructions): a folder's "Ask about" names itself here.
    var instructions = ""
    /// The model is writing a page: its card is on the way.
    private(set) var isMakingPage = false
    /// The page a reply just made or changed: the Mac shows it beside the chat.
    private(set) var freshPage: String?
    @ObservationIgnored private var replyTask: Task<Void, Never>?

    var isEmpty: Bool { current.messages.isEmpty }

    func newChat() {
        stop()
        current = Conversation(title: "New chat")
        instructions = ""
        attached = []
        attachedImages = []
        attachedFiles = []
        hiddenSplit = []
    }

    /// "Ask to change it" on a page: back in the conversation it came from
    /// while that is kept, else in a new one about it.
    func ask(about page: LivePageEntry) {
        guard current.page != page.path else { return }
        if let made = history.conversations.first(where: { $0.page == page.path }) {
            open(made.id)
        } else {
            newChat()
            current.page = page.path
            current.title = page.name
        }
    }

    /// Renames the open conversation (the chat menu's Rename).
    func rename(to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        current.title = t
        history.rename(current.id, to: t)
    }

    /// Deletes the open conversation and starts a new one.
    func deleteCurrent() {
        let id = current.id
        newChat()
        history.delete(id)
    }

    func open(_ id: UUID) {
        guard let conversation = history.conversation(id) else { return }
        stop()
        current = conversation
        instructions = ""
        attached = []
        attachedImages = []
        attachedFiles = []
        hiddenSplit = []
    }

    /// Sends `text` (and the attached notes) and streams the reply in.
    func send(_ text: String, vault: Vault, pages: PageTools? = nil, onWrite: @escaping (String) -> Void) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = context
        guard !words.isEmpty || (current.messages.isEmpty && !context.isEmpty) || !attachedImages.isEmpty || !attachedFiles.isEmpty, !streaming else { return }
        var question = words
        if !context.isEmpty {
            // The model reads them with its tools; the user sees chips.
            question += "\n\n(Attached notes: " + context.map { "[[\($0.displayTitle)]] (path: \($0.path))" }.joined(separator: ", ") + ")"
        }
        if current.messages.isEmpty, current.page == nil {
            current.title = Self.title(from: !words.isEmpty ? words : context.first?.displayTitle ?? attachedFiles.first?.name ?? (attachedImages.count == 1 ? "Photo" : "Photos"))
        }
        let images = attachedImages.compactMap(ChatImages.save)
        let files = attachedFiles.compactMap(ChatFiles.save)
        current.messages.append(ChatMessage(role: .user, text: question, images: images.isEmpty ? nil : images, files: files.isEmpty ? nil : files))
        // The picked notes stay the chat's focus for the whole conversation,
        // as Tauri's focusNotes; photos and files ride one message.
        attachedImages = []
        attachedFiles = []
        respond(vault: vault, pages: pages, onWrite: onWrite)
    }

    /// Asks again after an error, from the last question.
    func retry(vault: Vault, pages: PageTools? = nil, onWrite: @escaping (String) -> Void) {
        guard !streaming, current.messages.last?.role == .assistant else { return }
        current.messages.removeLast()
        respond(vault: vault, pages: pages, onWrite: onWrite)
    }

    func stop() {
        replyTask?.cancel()
        replyTask = nil
        // New chat or Open cancel a reply whose tail no longer touches
        // `streaming` (it belongs to another conversation): free the composer.
        (streaming, isMakingPage) = (false, false)
    }

    private func respond(vault: Vault, pages: PageTools?, onWrite: @escaping (String) -> Void) {
        let engine: ChatEngine
        // A model that only reads, or runs on the device, makes no pages.
        let pages = model.onDevice || model.host?.canEdit == false ? nil : pages
        let today = Date.now.formatted(date: .complete, time: .omitted)
        let memoryKit = !model.onDevice && VaultTools(vault: vault, allowPrivate: false).memory != nil
        var system = ChatSettings.systemPrompt(today: today, onDevice: model.onDevice, memory: memoryKit)
        // The active personality's soul and the agents' shared memory
        // (agents/). The on-device model's small window keeps only its brief.
        let agent = model.onDevice ? [] : AgentProfiles.promptLines(vault: vault, profile: AgentProfiles.active(vault), canEdit: model.host?.canEdit ?? true, memoryKit: memoryKit)
        if !agent.isEmpty { system += "\n" + agent.joined(separator: "\n") }
        if !instructions.isEmpty { system += "\n" + instructions }
        if let page = current.page, pages != nil, Vault.present(vault.url(for: page)) { system += "\n" + PageTools.brief(on: page) }
        if DemoEngine.on {
            engine = DemoEngine()
        } else if model.onDevice {
            engine = AppleEngine(system: system)
        } else if let host = model.host {
            engine = host.engine(system: system, model: model.model, effort: effort ?? ChatSettings.effort)
        } else if var config = model.config, let key = AIStore.shared.apiKey(for: config) ?? (config.provider == .chatgpt ? "" : nil) {
            config.model = model.model
            engine = ProviderEngine.make(config, key: key, system: system, effort: effort)
        } else {
            current.messages.append(ChatMessage(role: .assistant, text: "", error: ChatError.noKey.localizedDescription))
            return
        }
        // A chat keeps what it started with when the default changes later.
        current.model = model
        current.effort = current.effort ?? ChatSettings.effort
        let tools = VaultTools(vault: vault, allowPrivate: model.onDevice, pages: pages)
        // Private notes never reach a cloud model, also as quoted in earlier
        // on-device answers of this conversation.
        let asked = model.onDevice ? current.messages : current.messages.filter { $0.onDevice != true }
        let sources = ContextSources.paths(in: current.messages.last { $0.role == .user }?.text ?? "")
        current.messages.append(ChatMessage(role: .assistant, text: "", onDevice: model.onDevice ? true : nil,
                                            thinking: ChatThinking(startedAt: Date()), sources: sources.isEmpty ? nil : sources))
        let index = current.messages.count - 1
        let id = current.id
        streaming = true
        freshPage = nil
        replyTask = Task {
            // The model did something since its last words.
            var stepped = false
            do {
                for try await event in engine.reply(to: asked, tools: tools) {
                    guard current.id == id, index < current.messages.count else { break }
                    // Anything but the summary means the model moved on.
                    if case .reasoning(let delta) = event {
                        stepped = true
                        current.messages[index].thinking?.add(delta, at: Date())
                        continue
                    }
                    current.messages[index].thinking?.settle(at: Date())
                    switch event {
                    // An empty piece opens a block; its words are still to come.
                    case .text(""): break
                    case .text(let delta):
                        // It answers in words: no page is on its way.
                        isMakingPage = false
                        current.messages[index].text = ReplyWords.adding(delta, to: current.messages[index].text, afterStep: stepped)
                        stepped = false
                    case .activity(let line):
                        current.messages[index].activity.append(line)
                        stepped = stepped || line.aside != true
                        if line.tool == PageTools.make { isMakingPage = false }
                        if let page = line.page { made(page, line) }
                    case .reasoning: break
                    case .began(let tool):
                        // A page sent back for a fix leaves no line, and is a step all the same.
                        stepped = true
                        if tool == PageTools.make { isMakingPage = true }
                    case .wrote(let path) where LivePageDocument.isWeb(path): Vault.filesChanged([path])
                    case .wrote(let path):
                        AIWrites.record(path)
                        noteChanged(path)
                        onWrite(path)
                    }
                }
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                if current.id == id, index < current.messages.count { current.messages[index].error = error.localizedDescription }
            }
            guard current.id == id else { return }
            if index < current.messages.count { current.messages[index].thinking?.settle(at: Date()) }
            (streaming, isMakingPage) = (false, false)
            current.updated = Date()
            history.save(current)
            #if canImport(UIKit)
            Haptics.impact(.soft)
            #endif
        }
    }

    /// `line` made `page` or changed it: from here on the conversation is
    /// about it, by its name unless the person gave one.
    private func made(_ page: String, _ line: ToolActivity) {
        freshPage = page
        guard page != current.page else { return }
        current.page = page
        let asked = current.messages.first { $0.role == .user }?.text ?? ""
        if current.title == Self.title(from: asked), let html = line.changes?.first?.after, case .live(let manifest) = LivePageFile(html: html) {
            current.title = manifest.name
        }
    }

    /// Puts back what one tool line changed (#860) and marks it undone.
    /// Returns why it could not, when a note moved on since.
    func undo(_ line: ToolActivity, in message: ChatMessage, vault: Vault) -> String? {
        guard let changes = line.changes, !changes.isEmpty, line.undone != true,
              let m = current.messages.firstIndex(where: { $0.id == message.id }),
              let a = current.messages[m].activity.firstIndex(where: { $0.id == line.id }) else { return nil }
        do {
            try ChatUndo.revert(changes, in: vault)
        } catch {
            return error.localizedDescription
        }
        current.messages[m].activity[a].undone = true
        history.save(current)
        for path in Set(changes.map(\.path)) {
            if LivePageDocument.isWeb(path) { Vault.filesChanged([path]) } else { noteChanged(path) }
        }
        return nil
    }

    /// Puts back everything a reply changed in one note, newest first. Stops
    /// at the first change it can't undo and returns why.
    func undo(_ note: ActivityRuns.ChangedNote, in message: ChatMessage, vault: Vault) -> String? {
        for line in note.undoable {
            if let problem = undo(line, in: message, vault: vault) { return problem }
        }
        return nil
    }

    /// Saves the conversation as a note in the vault and returns its path.
    func saveAsNote(vault: Vault) -> String? {
        guard !current.messages.isEmpty else { return nil }
        // Kore names it "Chat <dash> title"; a middle dot keeps it a safe file name.
        let path = try? vault.createNote(named: "Chat \u{00B7} " + current.title, body: current.markdown)
        if let path { noteChanged(path) }
        return path
    }

    /// Saves one reply as a note titled after the question it answers
    /// (Kore's chat-save-note-button.tsx); the chat stays as it is.
    func saveReply(_ id: UUID, vault: Vault) -> String? {
        guard let index = current.messages.firstIndex(where: { $0.id == id }) else { return nil }
        let question = current.messages[..<index].last { $0.role == .user }?.text ?? current.title
        var words = question
        if let range = words.range(of: "\n\n(Attached notes: ") { words = String(words[..<range.lowerBound]) }
        let title = Self.title(from: words.isEmpty ? current.title : words)
        let path = try? vault.createNote(named: title, body: current.messages[index].text)
        if let path { noteChanged(path) }
        return path
    }

    static func title(from text: String) -> String {
        let line = text.split(separator: "\n").first.map(String.init) ?? text
        return line.count > 48 ? String(line.prefix(47)) + "…" : line
    }
}
