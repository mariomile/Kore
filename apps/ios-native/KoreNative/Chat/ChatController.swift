import Foundation
import Observation

/// The open conversation and the reply streaming into it. The screen reads
/// it; history, settings and models sit behind it.
@MainActor
@Observable
final class ChatController {
    let history = ChatHistory()
    private(set) var current: Conversation {
        didSet { if current.id != openID { openID = current.id } }
    }
    /// The open conversation's id: `current` changes with every word of an
    /// answer, this only with the chat, so a list can follow it.
    private(set) var openID: UUID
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
    /// The words in the composer, kept with their chat until they are sent:
    /// they are there again when the person comes back to it.
    var draft: String {
        get { suggestion ?? drafts[slot] }
        set {
            guard newValue != draft else { return }
            if suggestion != nil, !drafts[slot].isEmpty {
                suggestion = newValue
            } else {
                (suggestion, drafts[slot]) = (nil, newValue)
            }
        }
    }
    /// A request Kore wrote for the person to read and send. It stands over
    /// their own words, which stay kept under it; with none, it is theirs once
    /// they change it.
    private var suggestion: String?
    @ObservationIgnored private let drafts: ChatDrafts
    private var slot: ChatDrafts.Slot { isEmpty ? current.page.map { .page($0) } ?? .new : .chat(current.id) }

    func suggest(_ request: String) { suggestion = request }

    /// Another chat came on screen, with its own words.
    private func showDraft() {
        suggestion = nil
        drafts.show(slot)
    }

    /// Notes the user attached to the next message.
    var attached: [NoteSummary] = []
    /// Photos the user added to the next message.
    var attachedImages: [ChatImage] = []
    /// Files (PDF, text, Markdown, CSV, JSON) the user added to the next message.
    var attachedFiles: [ChatFile] = []
    /// The notes the user has open: the one the chat was opened over and, on
    /// the Mac, those beside it in a split. The chat's page sets them with
    /// `showOpen`; they ride every message, as the attached notes do, and show
    /// over the field until the user takes one off (`leftOut`).
    private(set) var openNotes: [NoteSummary] = []
    /// Open notes the user took off this conversation's context.
    var leftOut: Set<String> = []

    /// The open notes still in the context, without the ones also attached.
    var openContext: [NoteSummary] {
        openNotes.filter { note in !leftOut.contains(note.path) && !attached.contains { $0.path == note.path } }
    }

    /// Every note the next message carries: attached first, then the open ones.
    var context: [NoteSummary] { attached + openContext }

    /// The notes the user has open. A `private: true` note (or one that can't
    /// be read now) never joins: its title and path would reach a cloud model
    /// in the message itself.
    func showOpen(_ notes: [NoteSummary], vault: Vault) {
        let shared = notes.filter { Self.shareable($0.path, in: vault) }
        if shared.map(\.path) != openNotes.map(\.path) { openNotes = shared }
    }

    /// The chat is about exactly `notes`: an open one not among them stays out.
    func focus(on notes: [NoteSummary]) {
        let picked = Set(notes.map(\.path)), open = Set(openNotes.map(\.path)), before = Set(attached.map(\.path))
        attached = notes.filter { !open.contains($0.path) || before.contains($0.path) }
        leftOut = open.subtracting(picked)
    }

    /// A note attached here is not for the model that answers: it gets the title.
    func attachesPrivate(in vault: Vault) -> Bool {
        let tools = VaultTools(vault: vault, allowPrivate: model.onDevice)
        return attached.contains { tools.hidden($0.path) }
    }

    /// Whether a cloud model may hear of the note at all.
    private static func shareable(_ path: String, in vault: Vault) -> Bool {
        (try? vault.read(path)).map { !NoteText.isPrivate($0) } ?? false
    }
    /// Extra instructions for the whole conversation (Tauri's
    /// setInstructions): a folder's "Ask about" names itself here.
    var instructions = ""
    /// The model is writing a page: its card is on the way.
    private(set) var isMakingPage = false
    /// The page a reply just made or changed: the Mac shows it beside the chat.
    private(set) var freshPage: String?
    /// The line to a cloud provider; tests answer in its place.
    @ObservationIgnored var wire = ModelWire.live
    /// Where the last reply can go on from, should it end on an error.
    @ObservationIgnored private var kept: Kept?
    private struct Kept {
        /// The reply as it stood at the checkpoint, or as it began.
        var reply: ChatMessage
        let model: ChatModelChoice
        /// The conversation as the model got it.
        let asked: [String]
        var checkpoint: ReplyCheckpoint?
    }
    @ObservationIgnored private var replyTask: Task<Void, Never>?

    /// Starts on a new chat, or back on the one left with words not sent. One
    /// that didn't end well stays in the list: its answer may still be coming.
    init(drafts: ChatDrafts = .shared) {
        self.drafts = drafts
        let left = drafts.open.flatMap(history.conversation).flatMap { $0.messages.last?.error == nil ? $0 : nil }
        let first = left ?? Conversation(title: "New chat")
        current = first
        openID = first.id
    }

    var isEmpty: Bool { current.messages.isEmpty }

    func newChat() {
        stop()
        kept = nil
        current = Conversation(title: "New chat")
        instructions = ""
        attached = []
        attachedImages = []
        attachedFiles = []
        leftOut = []
        showDraft()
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
            showDraft()
        }
    }

    /// Renames the open conversation (the chat menu's Rename).
    func rename(to title: String) { rename(current.id, to: title) }

    /// Renames a conversation. The open one is saved again with every answer,
    /// so it takes the name too, or the old one would come back.
    func rename(_ id: UUID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if id == current.id { current.title = title }
        history.rename(id, to: title)
    }

    func setPinned(_ pinned: Bool, _ id: UUID) {
        if id == current.id { current.pinned = pinned }
        history.setPinned(pinned, id)
    }

    /// The chat that was open when it was deleted: Undo opens it again.
    @ObservationIgnored private var deletedOpen: UUID?

    /// Deletes a conversation, for as long as `undoDelete` doesn't bring it
    /// back; the open one leaves its place to a new chat.
    func delete(_ id: UUID) {
        guard id == current.id else { return history.delete(id) }
        // What it had answered so far comes back with it.
        stop()
        history.delete(id)
        deletedOpen = id
        newChat()
    }

    /// Brings back the chats just deleted, and to the screen the one that was
    /// there, unless something else has taken its place.
    func undoDelete() {
        history.undoDelete()
        if let deletedOpen, isEmpty, attached.isEmpty, attachedImages.isEmpty, attachedFiles.isEmpty { open(deletedOpen) }
        deletedOpen = nil
    }

    func open(_ id: UUID) {
        // The chat on screen, picked while it answers, goes on answering: the
        // history doesn't have the whole reply yet.
        guard !(streaming && id == current.id), let conversation = history.conversation(id) else { return }
        stop()
        kept = nil
        current = conversation
        instructions = ""
        attached = []
        attachedImages = []
        attachedFiles = []
        leftOut = []
        showDraft()
    }

    /// Sends `text` (and the attached notes) and streams the reply in. Sent
    /// while an answer is on its way, it stops that one and goes on from there.
    func send(_ text: String, vault: Vault, pages: PageTools? = nil, onWrite: @escaping (String) -> Void) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // One made private since the chat opened stays out.
        showOpen(openNotes, vault: vault)
        let context = context
        // An open note rides along: by itself it asks nothing.
        guard !words.isEmpty || (current.messages.isEmpty && !attached.isEmpty) || !attachedImages.isEmpty || !attachedFiles.isEmpty else { return }
        stop()
        // What an answer cut off had saved is not in its words.
        let note = ChatRetry.note(after: ChatRetry.cutOff(in: current.messages), hidden: hidden(in: vault))
        // The model reads the notes with its tools; the user sees chips.
        let question = words + ChatMessage.attaching(context.map { "[[\($0.displayTitle)]] (path: \($0.path))" })
        if current.messages.isEmpty, current.page == nil {
            current.title = Self.title(from: !words.isEmpty ? words : context.first?.displayTitle ?? attachedFiles.first?.name ?? (attachedImages.count == 1 ? "Photo" : "Photos"))
        }
        let images = attachedImages.compactMap(ChatImages.save)
        let files = attachedFiles.compactMap(ChatFiles.save)
        // Words a request or a suggestion was sent over stay in the composer.
        let unsent = suggestion == nil && words == draft.trimmingCharacters(in: .whitespacesAndNewlines) ? "" : drafts[slot]
        (suggestion, drafts[slot]) = (nil, "")
        current.messages.append(ChatMessage(role: .user, text: question, images: images.isEmpty ? nil : images, files: files.isEmpty ? nil : files))
        // The picked notes stay the chat's focus for the whole conversation,
        // as Tauri's focusNotes; photos and files ride one message.
        attachedImages = []
        attachedFiles = []
        // Asked its first question, the chat has a slot of its own.
        drafts[slot] = unsent
        respond(telling: note, vault: vault, pages: pages, onWrite: onWrite)
    }

    /// Goes on after an error. The same model takes the reply up from its last
    /// finished step. Another one, or the app opened again since, starts over
    /// from the question, told what is already saved, so it isn't saved twice.
    func retry(vault: Vault, pages: PageTools? = nil, onWrite: @escaping (String) -> Void) {
        guard !streaming, var reply = current.messages.last, reply.role == .assistant else { return }
        let before = reply.text
        current.messages.removeLast()
        if let kept = resumable(reply, vault: vault), let checkpoint = kept.checkpoint {
            reply.unsay(since: kept.reply)
            reply.error = nil
            respond(with: reply, after: before, from: checkpoint, vault: vault, pages: pages, onWrite: onWrite)
        } else {
            let note = ChatRetry.note(after: ChatRetry.cutOff(in: current.messages) + [reply], hidden: hidden(in: vault))
            respond(with: ChatMessage(role: .assistant, text: "", activity: ChatRetry.saved(reply.activity)), after: before, telling: note, vault: vault, pages: pages, onWrite: onWrite)
        }
    }

    /// Whether the chat's model may not hear of a line: it is on a private note.
    private func hidden(in vault: Vault) -> (ToolActivity) -> Bool {
        let cloud = !model.onDevice
        return { line in cloud && line.paths.contains { !Self.shareable($0, in: vault) } }
    }

    /// What is kept of `reply`, when the chat's model may have it back: not
    /// once a note in its steps has been made private, or can't be told.
    private func resumable(_ reply: ChatMessage, vault: Vault) -> Kept? {
        guard let kept, kept.reply.id == reply.id, kept.model == model,
              kept.asked == asked(with: VaultTools(vault: vault, allowPrivate: model.onDevice)).map(\.text) else { return nil }
        let shareable = model.onDevice || reply.activity.allSatisfy { line in
            !VaultTools.unnamedSources.contains(line.tool) && line.paths.allSatisfy { Self.shareable($0, in: vault) }
        }
        return shareable ? kept : nil
    }

    /// The conversation as the chat's model may have it. Private notes never
    /// reach a cloud one, also as quoted in earlier on-device answers, and one
    /// attached goes by its title.
    private func asked(with tools: VaultTools) -> [ChatMessage] {
        current.messages.filter { model.onDevice || $0.onDevice != true }.map { message in
            guard message.role == .user else { return message }
            var message = message
            message.text = ContextSources.hiding(tools.hidden, in: message.text)
            return message
        }
    }

    /// Ends the reply here, keeping what it wrote: the composer is free at
    /// once, and the task it leaves behind touches the chat no more.
    func stop() {
        guard streaming else { return }
        replyTask?.cancel()
        if let last = current.messages.indices.last { current.messages[last].stopped = true }
        endReply()
    }

    /// The reply is over, by itself or stopped: the chat goes to the history.
    private func endReply() {
        if let last = current.messages.indices.last {
            current.messages[last].thinking?.settle(at: Date())
            keepWords(in: &current.messages[last])
        }
        (streaming, isMakingPage) = (false, false)
        current.updated = Date()
        history.save(current)
    }

    /// A try that got to no answer leaves the words of the one before it, when
    /// that one had said more.
    private func keepWords(in reply: inout ChatMessage) {
        let answered = reply.error == nil && reply.stopped != true && reply.text != progress.whole
        if !answered, progress.before.count > reply.text.count { reply.text = progress.before }
    }

    /// Saves the chat as it stands, should iOS close the app before the reply
    /// ends: opened again, it has the steps so far, their Undo and Retry.
    private func saveUnfinished() {
        var unfinished = current
        unfinished.updated = Date()
        if let last = unfinished.messages.indices.last {
            unfinished.messages[last].thinking?.settle(at: Date())
            unfinished.messages[last].error = ChatError.interrupted.localizedDescription
            keepWords(in: &unfinished.messages[last])
        }
        history.save(unfinished)
    }

    /// Streams the answer into `reply`, which may hold what an earlier try
    /// did; `before` is what that one had written. `note` goes to the model
    /// after the question, not in the chat.
    private func respond(with reply: ChatMessage = ChatMessage(role: .assistant, text: ""), after before: String = "",
                         from checkpoint: ReplyCheckpoint? = nil, telling note: String? = nil,
                         vault: Vault, pages: PageTools?, onWrite: @escaping (String) -> Void) {
        let engine: ChatEngine
        // A model that only reads, or runs on the device, makes no pages.
        let pages = model.onDevice || model.host?.canEdit == false ? nil : pages
        let today = Date.now.formatted(date: .complete, time: .omitted)
        let memoryKit = !model.onDevice && VaultTools(vault: vault, allowPrivate: false).memory != nil
        var system = ChatSettings.systemPrompt(today: today, onDevice: model.onDevice, canEdit: model.host?.canEdit ?? true, memory: memoryKit)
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
            engine = ProviderEngine.make(config, key: key, system: system, effort: effort, wire: wire, from: checkpoint)
        } else {
            var reply = reply
            reply.error = ChatError.noKey.localizedDescription
            if !before.isEmpty { reply.text = before }
            current.messages.append(reply)
            history.save(current)
            return
        }
        // A chat keeps what it started with when the default changes later.
        current.model = model
        current.effort = current.effort ?? ChatSettings.effort
        let tools = VaultTools(vault: vault, allowPrivate: model.onDevice, pages: pages)
        var asked = asked(with: tools)
        let words = asked.map(\.text)
        if let note, let last = asked.indices.last { asked[last].text += note }
        // An open note rides every question by itself: it counts as used only
        // when the answer's own steps read it.
        let open = Set(openContext.map(\.path))
        let sources = ContextSources.paths(in: current.messages.last { $0.role == .user }?.text ?? "").filter { !open.contains($0) }
        var reply = reply
        reply.onDevice = model.onDevice ? true : nil
        reply.thinking = reply.thinking ?? ChatThinking(startedAt: Date())
        reply.sources = sources.isEmpty ? nil : sources
        kept = Kept(reply: reply, model: model, asked: words, checkpoint: checkpoint)
        current.messages.append(reply)
        let index = current.messages.count - 1
        streaming = true
        freshPage = nil
        progress = ChatProgress(whole: reply.text, before: before)
        saveUnfinished()
        let time = BackgroundTime("Answering your question", saying: progress.now.outside)
        replyTask = Task {
            var failed = false
            defer { time.end(done: !failed) }
            // The model did something since its last words.
            var stepped = !reply.activity.isEmpty
            do {
                for try await event in engine.reply(to: asked, tools: tools) {
                    // The note is written, whatever became of the reply.
                    if case .wrote(let path) = event {
                        AIWrites.landed(path)
                        if !LivePageDocument.isWeb(path) { onWrite(path) }
                        continue
                    }
                    guard !Task.isCancelled else { continue }
                    // The connection dropped: the words of this round come again.
                    if case .again = event, let kept { current.messages[index].unsay(since: kept.reply) }
                    var next = progress
                    next.take(event, written: current.messages[index].text)
                    if next != progress {
                        progress = next
                        time.say(next.now.outside)
                    }
                    // Anything but the summary means the model moved on.
                    if case .reasoning(let delta) = event {
                        stepped = true
                        current.messages[index].thinking?.add(delta, at: Date())
                        continue
                    }
                    current.messages[index].thinking?.settle(at: Date())
                    switch event {
                    case .checkpoint(let checkpoint):
                        kept?.checkpoint = checkpoint
                        kept?.reply = current.messages[index]
                    case .again:
                        stepped = true
                        isMakingPage = false
                    // An empty piece opens a block; its words are still to come.
                    case .text(""): break
                    case .text(let delta):
                        // It answers in words: no page is on its way.
                        isMakingPage = false
                        current.messages[index].text = ReplyWords.adding(delta, to: current.messages[index].text, afterStep: stepped)
                        stepped = false
                    case .activity(let line):
                        current.messages[index].activity.append(line)
                        if line.tool == PageTools.make { isMakingPage = false }
                        if let page = line.page { made(page, line) }
                        saveUnfinished()
                        stepped = stepped || line.aside != true
                    case .calling(let tool), .began(let tool, _):
                        // A page sent back for a fix leaves no line, and is a step all the same.
                        if PageTools.writes.contains(tool) { stepped = true }
                        if tool == PageTools.make { isMakingPage = true }
                    case .ended, .reasoning, .wrote: break
                    }
                }
                if !Task.isCancelled { kept = nil }
            } catch {
                if !Task.isCancelled {
                    failed = true
                    current.messages[index].error = error.localizedDescription
                    // Too long, say: the same request would be refused again.
                    if (error as? LLM.Failure)?.isRefusal == true { kept = nil }
                }
            }
            guard !Task.isCancelled else { return }
            endReply()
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
            try vault.undo(changes)
        } catch {
            return error.localizedDescription
        }
        current.messages[m].activity[a].undone = true
        // The model still counts it as done: Retry starts over instead.
        if kept?.reply.id == message.id { kept = nil }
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
        let words = current.messages[..<index].last { $0.role == .user }?.typed ?? current.title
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
