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
                ChatMessages(chat: chat, inset: NotesTable.inset)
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
        // The notes beside the chat in its split ride every message
        // (Mario 2026-12-20); the pills over the field show them.
        .onChange(of: SplitKey(paths: session.splitNotePaths, version: store.notesVersion), initial: true) { _, key in
            chat.showSplit(key.paths.compactMap { store.note(at: $0) }, vault: store.vault)
        }
        .onDisappear { chat.showSplit([], vault: store.vault) }
        // A page just made stands beside the chat that made it.
        .onChange(of: chat.freshPage) { _, page in
            if let page, let pane { session.showFreshPage(page, besideChat: pane) }
        }
    }

    private func column(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .panelWidth(upTo: MacTokens.readingWidth + 32)
            .padding(.horizontal, MacTokens.space6)
    }

    private struct SplitKey: Equatable {
        let paths: [String]
        let version: Int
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
                ChatList(chat: chat) { showsChats = false }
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
                    session.notify(copied ? "Chat copied" : "Could not copy the chat", failed: !copied)
                }
                .disabled(chat.isEmpty || chat.streaming)
                Button("Save as note") {
                    if let path = chat.saveAsNote(vault: store.vault) {
                        store.noteChangedOnDisk(path)
                        session.go(.note(path))
                    } else {
                        session.notify("Could not save the chat as a note", failed: true)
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

/// The conversation, scrolled to its newest line; `[[links]]` open notes.
struct ChatMessages: View {
    let chat: ChatController
    var inset: CGFloat
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let cards = chat.current.pageCards, undo = chat.current.pageUndo?.id
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: MacTokens.space6) {
                    ForEach(chat.current.messages) { message in
                        ChatMessageView(
                            message: message,
                            streaming: chat.streaming && message.id == chat.current.messages.last?.id,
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
                        .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: MacTokens.readingWidth)
                .padding(.horizontal, inset)
                .padding(.top, MacTokens.space4)
                .padding(.bottom, MacTokens.space6)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: chat.current.messages.last?.text) { reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: chat.current.messages.count) { withAnimation(MacTokens.smooth) { reader.scrollTo("end", anchor: .bottom) } }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "kore-note" else {
                session.openWeb(url, flip: NSEvent.modifierFlags.contains(.option))
                return .handled
            }
            session.openLink(url.host(percentEncoded: false).map { $0 + url.path(percentEncoded: false) } ?? url.path(percentEncoded: false))
            return .handled
        })
    }
}

/// The composer pill (chat-composer.tsx): "+" adds a note, Return sends,
/// the round button sends or stops; the model sits under it.
struct ChatComposer: View {
    let chat: ChatController
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var draft = ""
    @State private var picking = false
    @State private var importing = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            if let page = chat.current.page, session.shows(page: page) {
                MacPageChip(page: store.pages.pinned(page))
            }
            if !chat.context.isEmpty {
                ChatContextPills(chat: chat)
            }
            if hasAttachments {
                MacComposerAttachments(chat: chat)
            }
            TextField("", text: $draft, prompt: Text(placeholder).foregroundStyle(MacTokens.textMuted), axis: .vertical)
                .textFieldStyle(.plain)
                .font(MacTokens.font(MacAppearance.chatSize))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1...10)
                .focused($focused)
                .accessibilityIdentifier("chat.composer")
                .padding(.horizontal, MacTokens.space2)
                .padding(.vertical, 6)
                .onSubmit(send)
                .onChange(of: draft) { _, new in
                    // "@" opens the note picker, as Tauri's mention menu does.
                    if new.hasSuffix("@") { draft.removeLast(); picking = true }
                }
            HStack(spacing: MacTokens.space2) {
                // Tauri's chat-context-menu.tsx: upload files, or mention a note.
                Menu {
                    Button { importing = true } label: { Label { Text("Upload files") } icon: { KoreIcon(name: "Paperclip") } }
                    Button { picking = true } label: { Label { Text("Mention a note @") } icon: { KoreIcon(name: "Note") } }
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
                ChatModelChip(chat: chat)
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
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
        .modifier(PasteAttachments(active: focused) { attach($0) })
        // Files dragged from Finder onto the composer wait like picked ones.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            attach(files)
            return true
        }
        .onAppear { focused = true }
        // Words drafted for the person to read and send (Suggest with AI).
        .onChange(of: session.chatDraft, initial: true) { _, words in
            guard let words else { return }
            draft = words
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
        let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.context.isEmpty && !hasAttachments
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
        guard !chat.streaming else { return }
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty || !chat.context.isEmpty || hasAttachments else { return }
        draft = ""
        chat.send(words, in: store)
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
/// text on the page, what it read folded over it and the notes it changed under it.
private struct ChatMessageView: View {
    let message: ChatMessage
    let streaming: Bool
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

    var body: some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: MacTokens.space2) {
                MacSentAttachments(message: message)
                if !message.text.isEmpty { userBubble }
            }
            .padding(.leading, 96)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            answer
        }
    }

    private var userBubble: some View {
        Text(Self.userText(message.text))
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
            if let paths = message.sources, !paths.isEmpty { MacChatSources(paths: paths) }
            let steps = ActivityRuns.steps(message.activity)
            if !steps.isEmpty { MacActivityFold(lines: steps, working: streaming) { row($0) } }
            ForEach(ActivityRuns.pages(message.activity)) { line in
                MacPageStep(line: line, undo: line.id == pageUndo ? { undoPage(line) } : nil)
                if let page = pageCards[line.id] { ChatPageCard(path: page) }
            }
            if isMakingPage { ChatPageCardComing() }
            if !message.text.isEmpty {
                MacMarkdownText(markdown: message.text, streaming: streaming)
            } else if streaming, !isMakingPage {
                ThinkingDots()
            }
            let changed = ActivityRuns.changed(message.activity)
            if !changed.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(changed) { note in
                        ChangedNoteRow(note: note, title: ActivityRuns.name(note.path, in: store),
                                       open: { session.go(.note(note.path)) },
                                       undo: streaming ? nil : { undo(note) }) { row($0) }
                    }
                }
            }
            if let error = message.error {
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                    KoreIcon(name: "Info", size: 14).onFirstTextLine(MacTokens.textXs)
                    Text(error).font(MacTokens.font(MacTokens.textXs)).textSelection(.enabled)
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
            if !streaming, !message.text.isEmpty { replyActions }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func row(_ line: ToolActivity) -> some View {
        Button {
            if let path = line.paths.first { session.go(.note(path)) }
        } label: {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: line.failed ? "Info" : line.icon, size: 14).foregroundStyle(MacTokens.textMuted)
                Text(line.summary).font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
                    .strikethrough(line.undone == true)
            }
            .foregroundStyle(line.failed ? MacTokens.textMuted : MacTokens.textSecondary)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .disabled(line.paths.count != 1)
    }

    /// The user's words without the attached-notes line the model reads.
    static func userText(_ text: String) -> String {
        guard let range = text.range(of: "\n\n(Attached notes: ") else { return text }
        let names = text[range.upperBound...].dropLast()
            .components(separatedBy: ", ")
            .compactMap { $0.components(separatedBy: " (path:").first?.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) }
        let words = String(text[..<range.lowerBound])
        return (words.isEmpty ? "" : words + "\n") + "Attached: " + names.joined(separator: ", ")
    }
}

/// What the reply read and looked up: open while it works, then one line
/// that names the notes ("Read Roadmap and Q4 Plan").
private struct MacActivityFold<Row: View>: View {
    let lines: [ToolActivity]
    let working: Bool
    @ViewBuilder let row: (ToolActivity) -> Row
    @Environment(VaultStore.self) private var store
    @State private var toggled: Bool?

    private var open: Bool { toggled ?? working }

    private var title: String {
        if working { return "Working" }
        let failed = ActivityRuns.failedNote(lines.count(where: \.failed))
        return [ActivityRuns.title(lines) { ActivityRuns.name($0, in: store) }, failed].compactMap(\.self).joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                withAnimation(MacTokens.snappy) { toggled = !open }
            } label: {
                HStack(spacing: MacTokens.space2) {
                    if working { ProgressView().controlSize(.mini) }
                    Text(title).font(MacTokens.font(MacTokens.textXs)).lineLimit(1)
                    KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 12)
                }
                .foregroundStyle(MacTokens.textMuted)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .accessibilityIdentifier("chat.steps")
            if open {
                VStack(alignment: .leading, spacing: 2) { ForEach(lines) { row($0) } }
                    .transition(.opacity)
            }
        }
    }
}

/// Three dots breathing while the model thinks.
private struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3) { i in
                    Circle()
                        .fill(MacTokens.textMuted)
                        .frame(width: 6, height: 6)
                        .opacity(0.35 + 0.65 * max(0, sin(t * 4 - Double(i) * 0.7)))
                }
            }
            .frame(height: 22)
        }
    }
}

/// The answer's Markdown as the chat draws it: paragraphs, lists, headings,
/// quotes and code, with `[[Note]]` links that open the note.
struct MacMarkdownText: View {
    let markdown: String
    /// The body size: the chat's setting, or a preview's own.
    var size = MacAppearance.chatSize
    /// Off where a press on the words belongs to what they sit on (a canvas card).
    var selectable = true
    /// The text is still arriving.
    var streaming = false

    @ViewBuilder var body: some View {
        if selectable { content.textSelection(.enabled) } else { content.textSelection(.disabled) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            let blocks = Self.blocks(markdown, streaming: streaming)
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(block)
                    .padding(.top, index > 0 && block.isParagraph && blocks[index - 1].isBullet ? MacTokens.space2 : 0)
            }
        }
        .tint(MacTokens.accent)
    }

    enum Block {
        case heading(String, Int), bullet(String, Int, String), quote(String), callout(kind: String, title: String, text: String), code(String), collection(CollectionFence), table(ReplyTable), rule, paragraph(String)
        var isBullet: Bool { if case .bullet = self { true } else { false } }
        var isParagraph: Bool { if case .paragraph = self { true } else { false } }
    }

    @ViewBuilder private func view(_ block: Block) -> some View {
        switch block {
        case .heading(let text, let level):
            Text(Self.inline(text))
                .font(MacTokens.font(level == 1 ? MacTokens.textLg : MacTokens.textBase, .semibold))
                .foregroundStyle(MacTokens.text)
                .padding(.top, MacTokens.space1)
        case .bullet(let text, let depth, let marker):
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text(marker).font(MacTokens.font(size)).foregroundStyle(MacTokens.textMuted).frame(minWidth: 12, alignment: .leading)
                Text(Self.inline(text)).font(MacTokens.font(size)).foregroundStyle(MacTokens.text).lineSpacing(4)
            }
            .padding(.leading, CGFloat(depth) * MacTokens.space4)
        case .quote(let text):
            Text(Self.inline(text))
                .font(MacTokens.font(size))
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, MacTokens.space3)
                .padding(.vertical, MacTokens.space2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        case .callout(let kind, let title, let text):
            // An Obsidian callout (`> [!tip] Title`), as the editor draws it:
            // the kind's tint, its icon and title in that ink, then its words.
            let tint = Color(nsColor: MacTokens.calloutNS(kind))
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: MacBlock.icon(for: kind), size: 16)
                    Text(Self.inline(title)).font(MacTokens.font(size, .semibold))
                }
                .foregroundStyle(tint)
                if !text.isEmpty {
                    Text(Self.inline(text)).font(MacTokens.font(size)).foregroundStyle(MacTokens.text)
                }
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(tint.opacity(0.09)))
        case .code(let text):
            ScrollView(.horizontal) {
                Text(text).font(Font(MacTokens.mono(12.5))).foregroundStyle(MacTokens.text).padding(MacTokens.space3)
            }
            .scrollIndicators(.hidden)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        case .collection(let fence):
            CollectionPreview(fence: fence)
        case .table(let table):
            ReplyTableView(table: table, style: ReplyTableStyle(
                band: MacTokens.surfaceHover, radius: MacTokens.radiusLg,
                headFont: MacTokens.font(size - 1, .semibold), headInk: MacTokens.textSecondary,
                font: MacTokens.font(size - 1), ink: MacTokens.text), inline: Self.inline)
                .equatable()
        case .rule:
            // A pause in the answer: a short tone mark, never a full-width line.
            Capsule().fill(MacTokens.surfaceHover).frame(width: 32, height: 4).padding(.vertical, MacTokens.space2)
        case .paragraph(let text):
            Text(Self.inline(text)).font(MacTokens.font(size)).foregroundStyle(MacTokens.text).lineSpacing(5)
        }
    }

    static func blocks(_ source: String, streaming: Bool = false) -> [Block] {
        var blocks: [Block] = [], paragraph: [String] = [], code: [String]? = nil, language = ""
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        let lines = source.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            if code == nil, let reading = ReplyTable.read(lines, at: &index, streaming: streaming) {
                flush()
                if case .table(let table) = reading { blocks.append(.table(table)) }
                continue
            }
            index += 1
            if line.hasPrefix("```") {
                if let open = code {
                    let body = open.joined(separator: "\n")
                    // A collection fence reads as its card, as in the editor.
                    if language == "collection", let fence = CollectionFence.parse(body) { blocks.append(.collection(fence)) } else { blocks.append(.code(body)) }
                    code = nil
                } else {
                    flush(); code = []
                    language = line.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if line.wholeMatch(of: /(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,}/) != nil { flush(); blocks.append(.rule); continue }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count / 2
            if let level = ["# ", "## ", "### ", "#### "].firstIndex(where: { line.hasPrefix($0) }) {
                flush(); blocks.append(.heading(String(line.dropFirst(level + 2)), level + 1))
            } else if let box = line.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
                flush(); blocks.append(.bullet(String(line[box.upperBound...]), indent, (NoteMarks.TaskState(marker: line[box]) ?? .todo).sign))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flush(); blocks.append(.bullet(String(line.dropFirst(2)), indent, "•"))
            } else if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty, line[line.index(after: dot)...].hasPrefix(" ") {
                flush(); blocks.append(.bullet(String(line[line.index(dot, offsetBy: 2)...]), indent, String(line[...dot])))
            } else if line.hasPrefix(">") {
                // Consecutive `>` lines are one quote; `[!kind] Title` makes it a callout.
                flush()
                let words = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                switch blocks.last {
                case .quote(let open)?: blocks[blocks.count - 1] = .quote(open + "\n" + words)
                case .callout(let kind, let title, let open)?: blocks[blocks.count - 1] = .callout(kind: kind, title: title, text: open.isEmpty ? words : open + "\n" + words)
                default:
                    if let match = words.firstMatch(of: #/^\[!(\w+)\][+-]?\s*(.*)$/#) {
                        let title = String(match.2)
                        let kind = String(match.1).lowercased()
                        blocks.append(.callout(kind: kind, title: title.isEmpty ? kind.capitalized : title, text: ""))
                    } else {
                        blocks.append(.quote(words))
                    }
                }
            } else {
                paragraph.append(line)
            }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    /// `#tag`, as the editor finds it, and a bare ISO day (both look behind,
    /// which Swift's Regex can't).
    nonisolated(unsafe) private static let hashtag = try! NSRegularExpression(pattern: #"(?<![\w/#&])#[\p{L}\p{N}_][\p{L}\p{N}_/-]*"#)
    nonisolated(unsafe) private static let isoDay = try! NSRegularExpression(pattern: #"(?<![\w/\[-])\d{4}-\d{2}-\d{2}(?![\w-])"#)

    /// Inline Markdown, `[[Note]]` and `[[Note|label]]` as `kore-note://` links.
    static func inline(_ text: String) -> AttributedString {
        let linked = text.replacing(#/\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/#) { match in
            let target = String(match.1)
            // `[[2026-12-15]]` reads as its date chip, as in the editor.
            let label = match.2.map(String.init)
                ?? MacMarkdownStyler.isoDay(target).map(MacMarkdownStyler.chipLabel) ?? target
            let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? target
            return "[\(label)](kore-note://\(encoded))"
        }
        // A bare `2026-12-15` reads as Tauri's date chip and opens its day.
        var dated = linked
        for match in isoDay.matches(in: linked, range: NSRange(linked.startIndex..., in: linked)).reversed() {
            guard let range = Range(match.range, in: dated), let day = MacMarkdownStyler.isoDay(String(dated[range])) else { continue }
            dated.replaceSubrange(range, with: "[\(MacMarkdownStyler.chipLabel(day))](kore-note://\(dated[range]))")
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var out = (try? AttributedString(markdown: dated, options: options)) ?? AttributedString(text)
        for run in out.runs where run.link != nil {
            out[run.range].foregroundColor = MacTokens.accent
            out[run.range].underlineStyle = nil
        }
        // `#tags` in the accent, as the editor draws them.
        let plain = String(out.characters)
        for match in hashtag.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let range = Range(match.range, in: plain) else { continue }
            let lower = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let start = out.characters.index(out.startIndex, offsetBy: lower)
            let end = out.characters.index(start, offsetBy: length)
            out[start..<end].foregroundColor = MacTokens.accent
        }
        return out
    }
}

// MARK: Chats, notes

/// The chats behind ☰: search, Pinned and Recents, a new chat on top.
private struct ChatList: View {
    let chat: ChatController
    let done: () -> Void
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                FilterField(text: $query, placeholder: "Search chats", width: nil)
                Button {
                    chat.newChat()
                    done()
                } label: {
                    HStack(spacing: MacTokens.space1) {
                        KoreIcon(name: "Plus", size: 14)
                        Text("New chat").font(MacTokens.secondary)
                    }
                    .foregroundStyle(MacTokens.accent)
                    .padding(.horizontal, MacTokens.space2)
                    .frame(height: 28)
                    .background(Capsule().fill(MacTokens.accentSoft))
                }
                .buttonStyle(.korePlain)
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 2) {
                    section("Pinned", filter(chat.history.pinned))
                    section("Recent chats", filter(chat.history.recents))
                    if chat.history.conversations.isEmpty {
                        Text("No past chats")
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textMuted)
                            .padding(MacTokens.space3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 360)
        }
        .popoverCard(width: 300)
    }

    private func filter(_ list: [Conversation]) -> [Conversation] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? list : list.filter { $0.title.lowercased().contains(q) }
    }

    @ViewBuilder private func section(_ title: String, _ list: [Conversation]) -> some View {
        if !list.isEmpty {
            Text(title)
                .font(MacTokens.font(MacTokens.text2xs))
                .foregroundStyle(MacTokens.textMuted)
                .padding(.horizontal, MacTokens.space2)
                .padding(.top, MacTokens.space2)
            ForEach(list) { conversation in
                ChatListRow(conversation: conversation, active: conversation.id == chat.current.id) {
                    chat.open(conversation.id)
                    done()
                }
                .contextMenu {
                    Button(conversation.pinned ? "Unpin" : "Pin") { chat.history.setPinned(!conversation.pinned, conversation.id) }
                    Button("Delete", role: .destructive) {
                        if conversation.id == chat.current.id { chat.newChat() }
                        chat.history.delete(conversation.id)
                    }
                }
            }
        }
    }
}

private struct ChatListRow: View {
    let conversation: Conversation
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                Text(conversation.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                Text(RelativeDay.recency(conversation.updated)).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted)
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                .fill(active ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

/// A collection fence in a preview: the editor card's head (the type, its
/// count) and its first notes, read only.
private struct CollectionPreview: View {
    let fence: CollectionFence

    var body: some View {
        if let session = MacSession.current, let store = session.store {
            let source = CollectionEmbedSource.resolve(fence, in: store, session: session)
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                HStack(spacing: MacTokens.space2) {
                    if let type = source.type { TypeGlyph(type: type, size: 16) } else { KoreIcon(name: "Sym-database", size: 16).foregroundStyle(MacTokens.textSecondary) }
                    Text(source.title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                    Text("\(source.notes.count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).monospacedDigit()
                }
                ForEach(source.notes.prefix(3), id: \.path) { note in
                    Text(note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                }
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.vertical, MacTokens.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        }
    }
}
