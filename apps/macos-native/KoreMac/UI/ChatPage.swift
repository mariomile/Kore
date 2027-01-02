import SwiftUI

/// Kore's chat on the Mac (routes/chat, components/chat): the chats list
/// behind the ☰ button, the conversation in a reading column, the composer
/// at its foot (a new chat has it under the greeting). The model is shared with the
/// iPhone (Chat/ChatController); Claude Code answers on the user's
/// subscription, as in the Kore Mac app, and any provider added in Settings
/// joins the picker.
struct ChatPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var showsChats = false
    @State private var showsNotes = false
    @State private var margins = ChatMargins.roomy
    @Environment(\.paneID) private var pane

    var body: some View {
        let chat = session.chat
        // The page a new chat was opened to change.
        let subject = chat.current.page.map(store.pages.pinned)
        VStack(spacing: 0) {
            header(chat)
            if chat.isEmpty {
                Spacer(minLength: 0)
                column { ChatGreetingLine(page: subject) }.padding(.bottom, MacTokens.space4)
            } else {
                ChatMessages(chat: chat, inset: NotesTable.inset, lead: margins.bubble)
            }
            // One composer for both, so its draft and focus survive the first send.
            column { ChatComposer(chat: chat) }
                .padding(.bottom, MacTokens.space3)
                .layoutPriority(2)
            if chat.isEmpty {
                if subject == nil {
                    column { ChatStarters(chat: chat) { chat.send($0, in: store) } }
                        .layoutPriority(1)
                }
                // Twice the room under the block: it sits a third of the way down.
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            }
        }
        .onGeometryChange(for: ChatMargins.self) { ChatMargins(pane: $0.size.width) } action: { margins = $0 }
        // A page just made stands beside the chat that made it.
        .onChange(of: chat.freshPage) { _, page in
            if let page, let pane { session.showFreshPage(page, besideChat: pane) }
        }
    }

    private func column(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .panelWidth(upTo: MacTokens.readingWidth + 32)
            .padding(.horizontal, margins.composer)
    }

    // MARK: Header (☰ title … sliders)

    private func header(_ chat: ChatController) -> some View {
        HStack(spacing: MacTokens.space2) {
            Button { showsChats.toggle() } label: {
                KoreIcon(name: "List").foregroundStyle(MacTokens.textSecondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .iconHelp("Chats")
            .popover(isPresented: $showsChats, arrowEdge: .bottom) {
                ChatMenu(chat: chat) { showsChats = false }
                    .environment(session).environment(store)
            }
            Text(chat.current.title)
                .font(MacTokens.row)
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
            Spacer(minLength: MacTokens.space2)
            Button { showsNotes.toggle() } label: {
                KoreIcon(name: "Note").foregroundStyle(MacTokens.textSecondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .iconHelp("Notes in this chat")
            .accessibilityIdentifier("chat.notesButton")
            .popover(isPresented: $showsNotes, arrowEdge: .bottom) {
                ChatNotesOverview(paths: ContextSources.conversation(chat.current.messages))
                    .environment(session).environment(store)
            }
            Menu {
                Button("New chat") { chat.newChat() }
                Button("Copy chat") {
                    NSPasteboard.general.clearContents()
                    let copied = NSPasteboard.general.setString(chat.current.markdown, forType: .string)
                    session.notify(copied ? "Chat copied" : "Couldn’t copy the chat", failed: !copied)
                }
                .disabled(chat.isEmpty || chat.streaming)
                Button("Save as note") {
                    if let path = chat.saveAsNote(vault: store.vault) {
                        store.noteChangedOnDisk(path)
                        session.go(.note(path))
                    } else {
                        session.notify("Couldn’t save the chat as a note", failed: true)
                    }
                }
                .disabled(chat.isEmpty)
                Divider()
                Button("AI settings…") { MacSession.current?.openSettings(.ai) }
            } label: {
                KoreIcon(name: "Sliders", spoken: "Chat options").foregroundStyle(MacTokens.textSecondary)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .iconHelp("Chat options")
        }
        .padding(.leading, MacTokens.space3)
        .padding(.trailing, visibility.split ? MacTokens.space3 : PaneCorner.room(for: .chat))
        .frame(height: 44)
    }
}

/// The conversation: a chat opened shows its end, a question sent goes to the
/// top and stays there. `[[links]]` open notes.
struct ChatMessages: View {
    let chat: ChatController
    var inset: CGFloat
    /// The room kept before the person's bubble.
    let lead: CGFloat
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var room = ChatRoom(top: MacTokens.space4, gap: MacTokens.space6, tail: MacTokens.space6 * 2 + 1)

    var body: some View {
        let place = ChatPlace(chat.current)
        let cards = chat.current.pageCards, undo = chat.current.pageUndo?.id
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: MacTokens.space6) {
                    ForEach(chat.current.messages) { message in
                        ChatMessageView(
                            message: message,
                            lead: lead,
                            progress: chat.streaming && message.id == chat.current.messages.last?.id ? chat.progress : nil,
                            isMakingPage: chat.isMakingPage && message.id == chat.current.messages.last?.id,
                            pageCards: cards,
                            pageUndo: chat.streaming ? nil : undo,
                            retry: { OwnMcp.watchedChat { chat.retry(vault: store.vault, pages: store.pageTools) { store.noteChangedOnDisk($0) } } },
                            saveReply: {
                                guard let path = chat.saveReply(message.id, vault: store.vault) else { return }
                                store.noteChangedOnDisk(path)
                                session.go(.note(path))
                            },
                            undo: { note in
                                if let problem = chat.undo(note, in: message, vault: store.vault) { session.notify(problem, failed: true) }
                                for path in Set(note.lines.flatMap { ($0.changes ?? []).map(\.path) }) { store.noteChangedOnDisk(path) }
                            },
                            undoPage: { line in
                                if let problem = chat.undo(line, in: message, vault: store.vault) { session.notify(problem, failed: true) }
                            }
                        )
                        .chatRoom(room, message.id, in: place)
                        .id(message.id)
                    }
                    Color.clear.frame(height: 1).id(ChatFollow<EmptyView>.end)
                }
                .scrollTargetLayout()
                .frame(maxWidth: MacTokens.readingWidth)
                .padding(.horizontal, inset)
                .padding(.top, room.top)
                .padding(.bottom, MacTokens.space6)
                .frame(maxWidth: .infinity)
            }
            // With a mouse a bar takes room: an answer that brought one moved the words.
            .scrollIndicators(.never)
            .modifier(MacChatJumps(place: place, answering: chat.streaming, room: room, proxy: reader))
        }
        .environment(\.openURL, OpenURLAction { url in
            session.openReadLink(url)
            return .handled
        })
    }
}

/// The composer pill (chat-composer.tsx): "+" adds a note, Return sends,
/// the round button sends or stops, Esc stops too; the model sits under it.
struct ChatComposer: View {
    @Bindable var chat: ChatController
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var picking = false
    @State private var importing = false
    @State private var attachesPrivate = false
    /// Times words came into the field without being typed there.
    @State private var arrivals = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            if let page = chat.current.page, session.shows(page: page) {
                MacPageChip(page: store.pages.pinned(page))
            }
            if !chat.context.isEmpty {
                ChatContextPills(chat: chat)
                    .task(id: chat.attached.map(\.path) + [chat.model.id]) { attachesPrivate = chat.attachesPrivate(in: store.vault) }
                if attachesPrivate {
                    Text(ContextSources.privateNote)
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, MacTokens.space1)
                        .accessibilityIdentifier("chat.context.private")
                }
            }
            if hasAttachments {
                MacComposerAttachments(chat: chat)
            }
            TextField("", text: $chat.draft, prompt: Text(placeholder).foregroundStyle(MacTokens.textMuted), axis: .vertical)
                .textFieldStyle(.plain)
                .font(MacTokens.font(MacAppearance.chatSize))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1...10)
                .focused($focused)
                .typesOn(after: chat.draft, arrivals: arrivals)
                .accessibilityIdentifier("chat.composer")
                .padding(.horizontal, MacTokens.space2)
                .padding(.vertical, 6)
                .onSubmit(send)
                .onKeyPress(.escape, action: stop)
                .onChange(of: chat.draft) { _, new in
                    // "@" opens the note picker, as Tauri's mention menu does.
                    if new.hasSuffix("@") { chat.draft.removeLast(); picking = true }
                }
            HStack(spacing: MacTokens.space2) {
                // Tauri's chat-context-menu.tsx: upload files, or mention a note.
                Menu {
                    Button { importing = true } label: { Label { Text("Upload files") } icon: { KoreIcon(name: "Paperclip") }.menuIcon() }
                    Button { picking = true } label: { Label { Text("Mention a note @") } icon: { KoreIcon(name: "Note") }.menuIcon() }
                } label: {
                    KoreIcon(name: "Plus", spoken: "Add files or notes to the chat")
                        .foregroundStyle(MacTokens.textSecondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.korePlain)
                .fixedSize()
                .accessibilityIdentifier("chat.add")
                .iconHelp("Add files or notes to the chat")
                .fileImporter(isPresented: $importing, allowedContentTypes: ChatFile.pickerTypes, allowsMultipleSelection: true) { result in
                    guard case .success(let urls) = result else { return }
                    attach(urls)
                }
                .popover(isPresented: $picking, arrowEdge: .top) {
                    NotePicker(prompt: "Add a note") { note in
                        if !chat.attached.contains(where: { $0.path == note.path }) { chat.attached.append(note) }
                        picking = false
                        focused = true
                    }
                }
                // First in line for the room, before the spacer takes half of it.
                ChatModelChip(chat: chat).layoutPriority(1)
                Spacer(minLength: 0)
                sendButton
            }
        }
        .padding(MacTokens.space2)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(MacTokens.surface)
                .shadow(color: .black.opacity(0.06), radius: 10, y: 2)
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(MacTokens.border).opacity(chat.streaming ? 0 : 1)
            .animation(ComposerGlowMotion.fade, value: chat.streaming).allowsHitTesting(false))
        .composerGlow(chat.streaming, tones: MacAppearance.accent.glow, radius: 24)
        .modifier(PasteAttachments(active: focused) { attach($0) })
        // Files dragged from Finder onto the composer wait like picked ones.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            attach(files)
            return true
        }
        .onAppear { focused = true }
        .onChange(of: chat.current.id) { arrivals += 1 }
        // Words drafted for the person to read and send (Suggest with AI).
        .onChange(of: session.chatDraft, initial: true) { _, words in
            guard let words else { return }
            chat.suggest(words)
            arrivals += 1
            session.chatDraft = nil
            focused = true
        }
    }

    /// A chat about one note (••• > Ask about this note) asks about it by name.
    private var placeholder: String {
        let names = chat.context.map(\.displayTitle)
        switch names.count {
        case 1: return "Ask about \(names[0])…"
        case 2: return "Ask about \(names[0]) and \(names[1])…"
        case 0: return chat.isEmpty ? "Ask your notes anything…" : "Reply…"
        default: return "Ask about these \(names.count) notes…"
        }
    }

    private var hasAttachments: Bool { !chat.attachedImages.isEmpty || !chat.attachedFiles.isEmpty }

    private func attach(_ urls: [URL]) { attach(.files(urls)) }

    private func attach(_ picked: MacChatAttachments.Pasted) {
        Task {
            switch picked {
            case .files(let urls): await MacChatAttachments.add(urls, to: chat, session: session)
            case .picture(let data):
                if let photo = await ChatImage.make(data: data) { chat.attachedImages.append(photo) }
            }
            focused = true
        }
    }

    private var sendButton: some View {
        let empty = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.attached.isEmpty && !hasAttachments
        let idle = empty && !chat.streaming
        return Button {
            if chat.streaming { chat.stop() } else { send() }
        } label: {
            KoreIcon(name: chat.streaming ? "Stop" : "ArrowUp")
                .foregroundStyle(idle ? MacTokens.textMuted : MacTokens.textOnAccent)
                .frame(width: 30, height: 30)
                .background(Circle().fill(idle ? MacTokens.surfaceHover : MacTokens.accentFill))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .disabled(idle)
        .iconHelp(chat.streaming ? "Stop" : "Send")
    }

    private func send() {
        chat.send(chat.draft, in: store)
    }

    /// Esc stops the answer on its way; the words in the field stay.
    private func stop() -> KeyPress.Result {
        // A word being composed (Japanese, an accent) keeps its keys.
        guard chat.streaming, (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return .ignored }
        chat.stop()
        return .handled
    }
}

extension ChatController {
    /// Sends the person's `words` with all the open vault can do for the answer.
    func send(_ words: String, in store: VaultStore) {
        OwnMcp.watchedChat { send(words, vault: store.vault, pages: store.pageTools) { store.noteChangedOnDisk($0) } }
    }
}

// MARK: Messages

/// One turn: the user's words in a quiet bubble on the right; the answer as
/// text on the page, then cards of the notes it used and the notes it changed.
private struct ChatMessageView: View {
    let message: ChatMessage
    /// The room kept before the person's bubble.
    let lead: CGFloat
    /// What the AI does now; nil once the answer has ended.
    let progress: ChatProgress?
    let isMakingPage: Bool
    /// The lines that carry a page's card, and the one with its Undo.
    let pageCards: [UUID: String]
    let pageUndo: UUID?
    let retry: () -> Void
    let saveReply: () -> Void
    let undo: (ActivityRuns.ChangedNote) -> Void
    let undoPage: (ToolActivity) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @State private var copied = false

    /// The answer came while it was on screen: it fades in.
    @State private var live = false

    private var streaming: Bool { progress != nil }

    var body: some View {
        content.onChange(of: progress?.before, initial: true) { before, now in
            // The words of the try before, back after one that said less, stay put.
            live = now != nil || (live && before != message.text)
        }
    }

    @ViewBuilder private var content: some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: MacTokens.space2) {
                MacSentAttachments(message: message)
                if !message.text.isEmpty { userBubble }
            }
            .padding(.leading, lead)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            answer
        }
    }

    private var userBubble: some View {
        Text(message.shown)
            .font(MacTokens.font(MacAppearance.chatSize))
            .foregroundStyle(MacTokens.text)
            .lineSpacing(3)
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(MacTokens.surfaceHover))
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            ChatStatusLine(message: message, progress: progress, style: status) { row($0) }
            ForEach(ActivityRuns.pages(message.activity)) { line in
                MacPageStep(line: line, undo: line.id == pageUndo ? { undoPage(line) } : nil)
                if let page = pageCards[line.id] { ChatPageCard(path: page) }
            }
            if isMakingPage { ChatPageCardComing() }
            if let error = message.error { errorRow(error).arrives(live) }
            let words = progress?.whole ?? message.text
            if let before = progress?.before, !before.isEmpty {
                MacMarkdownText(markdown: before, sources: true).opacity(0.4)
            } else if !words.isEmpty {
                MacMarkdownText(markdown: words, sources: true, live: live)
            }
            AnswerNoteCards(answer: message, streaming: streaming) { session.openPath($0) }
            if !streaming, !message.text.isEmpty { replyActions.arrives(live, order: 4) }
            // With their Undo, so once the answer has ended.
            let changed = streaming ? [] : ActivityRuns.changed(message.activity)
            if !changed.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(changed) { note in
                        ChangedNoteRow(note: note, title: ActivityRuns.name(note.path, in: store),
                                       open: { session.go(.note(note.path)) },
                                       undo: { undo(note) }) { row($0) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Over what the answer had written, where it is seen at once.
    private func errorRow(_ error: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
            KoreIcon(name: "Info", size: 14).onFirstTextLine(MacTokens.textXs)
            Text(ChatErrorWords.plain(error)).font(MacTokens.font(MacTokens.textXs)).textSelection(.enabled)
                .help(ChatErrorWords.plain(error) == error ? "" : error)
            Spacer(minLength: 0)
            Button("Retry", action: retry)
                .buttonStyle(.korePlain)
                .font(MacTokens.font(MacTokens.textXs, .semibold))
                .foregroundStyle(MacTokens.accent)
        }
        .foregroundStyle(MacTokens.textSecondary)
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
    }

    /// Under a finished answer (chat-copy-button.tsx, chat-save-note-button.tsx):
    /// copy its text, or keep it as a note of its own.
    private var replyActions: some View {
        HStack(spacing: 2) {
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.text, forType: .string)
                withAnimation(MacTokens.snappy) { copied = true }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation(MacTokens.snappy) { copied = false }
                }
            } label: { replyGlyph(copied ? "Check" : "Copy") }
            .buttonStyle(.korePlain)
            .iconHelp(copied ? "Copied" : "Copy reply")
            Button(action: saveReply) { replyGlyph("NotePlus") }
                .buttonStyle(.korePlain)
                .iconHelp("Save reply as note")
        }
        .padding(.leading, -6)
        .padding(.top, -MacTokens.space1)
    }

    private func replyGlyph(_ name: String) -> some View {
        KoreIcon(name: name, size: 14)
            .foregroundStyle(MacTokens.textMuted)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
    }

    private var status: ChatStatusStyle {
        ChatStatusStyle(font: MacTokens.font(MacTokens.textXs), ink: MacTokens.textSecondary, quiet: MacTokens.textMuted, live: MacTokens.text,
                        icon: 16, target: 32)
    }

    private func row(_ line: ToolActivity) -> some View {
        Button {
            if let path = line.paths.first { session.go(.note(path)) }
        } label: {
            HStack(spacing: MacTokens.space2) {
                ToolGlyph(icon: line.failed ? "Info" : line.icon, logo: line.failed ? nil : line.logo, size: 14).foregroundStyle(MacTokens.textMuted)
                Text(line.failed ? ActivityRuns.failedLabel(line.tool) : line.summary).font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
                    .strikethrough(line.undone == true)
            }
            .foregroundStyle(line.failed ? MacTokens.textMuted : MacTokens.textSecondary)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .help(line.failed ? line.summary : "")
        .disabled(line.paths.count != 1)
    }
}
