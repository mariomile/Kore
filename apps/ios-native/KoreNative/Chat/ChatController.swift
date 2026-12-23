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
    /// What the AI is doing while a reply is on its way.
    private(set) var progress = ChatProgress()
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

    /// Renames the open conversation (the chat menu's Rename).
    func rename(to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        current.title = t
        history.rename(current.id, to: t)
    }

    /// Deletes a conversation; the open one leaves its place to a new chat.
    func delete(_ id: UUID) {
        if id == current.id {
            // Stopped before New chat would save it: a deleted chat stays deleted.
            replyTask?.cancel()
            streaming = false
            newChat()
        }
        history.delete(id)
    }

    func open(_ id: UUID) {
        // The chat on screen, picked while it answers, goes on answering: the
        // history doesn't have this reply yet.
        guard !(streaming && id == current.id), let conversation = history.conversation(id) else { return }
        stop()
        current = conversation
        instructions = ""
        attached = []
        attachedImages = []
        attachedFiles = []
        hiddenSplit = []
    }

    /// Sends `text` (and the attached notes) and streams the reply in.
    func send(_ text: String, vault: Vault, onWrite: @escaping (String) -> Void) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = context
        guard !words.isEmpty || (current.messages.isEmpty && !context.isEmpty) || !attachedImages.isEmpty || !attachedFiles.isEmpty, !streaming else { return }
        var question = words
        if !context.isEmpty {
            // The model reads them with its tools; the user sees chips.
            question += "\n\n(Attached notes: " + context.map { "[[\($0.displayTitle)]] (path: \($0.path))" }.joined(separator: ", ") + ")"
        }
        if current.messages.isEmpty {
            current.title = Self.title(from: !words.isEmpty ? words : context.first?.displayTitle ?? attachedFiles.first?.name ?? (attachedImages.count == 1 ? "Photo" : "Photos"))
        }
        let images = attachedImages.compactMap(ChatImages.save)
        let files = attachedFiles.compactMap(ChatFiles.save)
        current.messages.append(ChatMessage(role: .user, text: question, images: images.isEmpty ? nil : images, files: files.isEmpty ? nil : files))
        // The picked notes stay the chat's focus for the whole conversation,
        // as Tauri's focusNotes; photos and files ride one message.
        attachedImages = []
        attachedFiles = []
        respond(vault: vault, onWrite: onWrite)
    }

    /// Asks again after an error, from the last question.
    func retry(vault: Vault, onWrite: @escaping (String) -> Void) {
        guard !streaming, current.messages.last?.role == .assistant else { return }
        current.messages.removeLast()
        respond(vault: vault, onWrite: onWrite)
    }

    /// Ends the reply here, keeping what it wrote: the composer is free at
    /// once, and the task it leaves behind touches the chat no more.
    func stop() {
        guard streaming else { return }
        replyTask?.cancel()
        endReply()
    }

    /// The reply is over, by itself or stopped: the chat goes to the history.
    private func endReply() {
        if let last = current.messages.indices.last { current.messages[last].thinking?.settle(at: Date()) }
        streaming = false
        current.updated = Date()
        history.save(current)
    }

    private func respond(vault: Vault, onWrite: @escaping (String) -> Void) {
        let engine: ChatEngine
        let today = Date.now.formatted(date: .complete, time: .omitted)
        let memoryKit = !model.onDevice && VaultTools(vault: vault, allowPrivate: false).memory != nil
        var system = ChatSettings.systemPrompt(today: today, onDevice: model.onDevice, memory: memoryKit)
        // The active personality's soul and the agents' shared memory
        // (agents/). The on-device model's small window keeps only its brief.
        let agent = model.onDevice ? [] : AgentProfiles.promptLines(vault: vault, profile: AgentProfiles.active(vault), canEdit: model.host?.canEdit ?? true, memoryKit: memoryKit)
        if !agent.isEmpty { system += "\n" + agent.joined(separator: "\n") }
        if !instructions.isEmpty { system += "\n" + instructions }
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
        let tools = VaultTools(vault: vault, allowPrivate: model.onDevice)
        // Private notes never reach a cloud model, also as quoted in earlier
        // on-device answers of this conversation.
        let asked = model.onDevice ? current.messages : current.messages.filter { $0.onDevice != true }
        let sources = ContextSources.paths(in: current.messages.last { $0.role == .user }?.text ?? "")
        current.messages.append(ChatMessage(role: .assistant, text: "", onDevice: model.onDevice ? true : nil,
                                            thinking: ChatThinking(startedAt: Date()), sources: sources.isEmpty ? nil : sources))
        let index = current.messages.count - 1
        streaming = true
        progress = ChatProgress()
        replyTask = Task {
            // The model did something since its last words.
            var stepped = false
            do {
                for try await event in engine.reply(to: asked, tools: tools) {
                    // The note is written, whatever became of the reply.
                    if case .wrote(let path) = event {
                        AIWrites.record(path)
                        noteChanged(path)
                        onWrite(path)
                        continue
                    }
                    guard !Task.isCancelled else { continue }
                    var next = progress
                    next.take(event)
                    if next != progress { progress = next }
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
                        current.messages[index].text = ReplyWords.adding(delta, to: current.messages[index].text, afterStep: stepped)
                        stepped = false
                    case .activity(let line):
                        current.messages[index].activity.append(line)
                        stepped = stepped || line.aside != true
                    case .began, .ended, .reasoning, .wrote: break
                    }
                }
            } catch {
                if !Task.isCancelled { current.messages[index].error = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            endReply()
            #if canImport(UIKit)
            Haptics.impact(.soft)
            #endif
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
        for path in Set(changes.map(\.path)) { noteChanged(path) }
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
