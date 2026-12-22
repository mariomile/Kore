import PhotosUI
import SwiftUI

/// Kore's chat, full screen: a quiet greeting on an empty page, the
/// "Ask anything" composer at the foot, a + menu on Liquid Glass, a model
/// picker, and the chat history in a drawer from the left. The reference is
/// the new Claude iPhone app's calm, done in Kore's tokens and icons.
struct ChatScreen: View {
    /// Opens a note from a [[link]] or an activity row (the chat closes).
    let openNote: (String) -> Void
    /// What to open on. A binding, read when Chat opens: the cover's content
    /// is built with the value from before the tap set it.
    var arrival: Binding<ChatArrival> = .constant(.new)
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chat = ChatController()
    @State private var dictation = Dictation()
    @State private var draft = ""
    @State private var showDrawer = false
    @State private var showModels = false
    /// The model menu over the composer; "Other models" opens the full picker.
    @State private var quickModels = false
    @State private var pickingNote = false
    /// The + menu: open, mounted (until it has folded away), and how many
    /// of its pieces are out.
    @State private var addOpen = false
    @State private var addMounted = false
    @State private var addOut = 0
    @State private var composerHeight: CGFloat = 0
    @Namespace private var addGlass
    @State private var pickingPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importingFiles = false
    @State private var shooting = false
    @State private var showMadeWithAI = false
    @State private var toast: String?
    @State private var renamingCurrent = false
    @State private var renameText = ""
    @State private var showAllPrompts = false
    @State private var addingProvider = false
    @FocusState private var composing: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                header
                if chat.isEmpty { greeting } else { transcript }
            }
            .overlay {
                // Behind the + menu: a tap anywhere else folds it away.
                if addOpen {
                    Color(token: Tokens.scrim).opacity(0.12)
                        .ignoresSafeArea()
                        .onTapGesture { closeAdd() }
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .animation(.koreFade, value: addOpen)
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .background(Color(token: Tokens.surfaceApp))
            .overlay(alignment: .bottom) {
                if let toast {
                    GlassToast(text: toast, icon: "CheckCircle").padding(.bottom, 120)
                }
            }

            if showDrawer {
                Color(token: Tokens.text).opacity(0.12)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.koreSnappy) { showDrawer = false } }
                    .transition(.opacity)
                ChatDrawer(chat: chat, close: { withAnimation(.koreSnappy) { showDrawer = false } }, newChat: newChat,
                           madeWithAI: { showMadeWithAI = true })
                    .transition(.move(edge: .leading))
            }
        }
        .gesture(DragGesture(minimumDistance: 24).onEnded { value in
            // An edge swipe opens the drawer, a swipe left closes it.
            if !showDrawer, value.startLocation.x < 40, value.translation.width > 80 { withAnimation(.koreSnappy) { showDrawer = true } }
            if showDrawer, value.translation.width < -60 { withAnimation(.koreSnappy) { showDrawer = false } }
        })
        .sheet(isPresented: $showModels) { ModelPicker(chat: chat) }
        .sheet(isPresented: $showMadeWithAI) {
            MadeWithAIView { path in
                showMadeWithAI = false
                openNote(path)
            }
        }
        .fullScreenCover(isPresented: $shooting) {
            CameraPicker { image in
                guard let image else { return }
                Task { @MainActor in if let photo = await ChatImage.make(image) { chat.attachedImages.append(photo) } }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photoItems, maxSelectionCount: 5, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task { @MainActor in
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let photo = await ChatImage.make(data: data) {
                        chat.attachedImages.append(photo)
                    }
                }
            }
        }
        .fileImporter(isPresented: $importingFiles, allowedContentTypes: ChatFile.pickerTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { @MainActor in
                for url in urls.prefix(5) {
                    if ChatFile.isImage(url) {
                        if let photo = await ChatImage.make(file: url) { chat.attachedImages.append(photo) }
                    } else {
                        do { chat.attachedFiles.append(try await ChatFile.make(file: url)) } catch { flash(error.localizedDescription) }
                    }
                }
            }
        }
        .task {
            switch arrival.wrappedValue {
            case .new: break
            case .conversation(let id): chat.open(id)
            case .note(let path):
                guard let note = store.vault.summary(of: path) else { return }
                chat.newChat()
                chat.attached = [note]
                composing = true
            case .page(let page, let words):
                chat.ask(about: page)
                if let words { draft = words } else { composing = true }
            case .draft(let request):
                // No keyboard: the request is there to read and send, and focus
                // taken while the cover zooms in leaves the composer under it.
                chat.newChat()
                draft = request
            }
        }
        .sheet(isPresented: $pickingNote) {
            ChatFocusSheet(initial: chat.attached) { chat.attached = $0 }
        }
        .onChange(of: dictation.text) { _, words in
            if dictation.listening { draft = words }
        }
        .environment(\.openURL, OpenURLAction { url in
            let vault = store.vault
            func openFound(_ find: @escaping @Sendable (VaultTools) -> String?) {
                Task {
                    // Off the main thread: the answer waits for the index.
                    let path = await Task.detached(priority: .userInitiated) { find(VaultTools(vault: vault, allowPrivate: true)) }.value
                    if let path { openNote(path) }
                }
            }
            if url.scheme == "kore-note" {
                let target = String(url.absoluteString.dropFirst("kore-note://".count)).removingPercentEncoding ?? ""
                openFound { $0.resolve(target) }
                return .handled
            }
            // A web or app link opens outside; a Markdown link to a note (a
            // path, a Mac path, a file:// URL) opens the note, and one outside
            // the vault does nothing (PR 937).
            if let scheme = url.scheme?.lowercased(), scheme != "file" { return .systemAction }
            openFound { AnswerLinks.note(for: url.absoluteString, roots: [vault.root.path], resolve: $0.resolve) }
            return .handled
        })
        .koreFeedback(.success, trigger: chat.streaming) { was, now in was && !now }
        .koreFeedback(.impact(weight: .light), trigger: addOpen)
    }

    // MARK: Header

    private var header: some View {
        HStack {
            roundButton("PanelLeft", label: "Chats") {
                composing = false
                withAnimation(.koreSnappy) { showDrawer = true }
            }
            Spacer()
            if !chat.isEmpty {
                conversationMenu
                    .transition(.opacity)
                Spacer()
            }
            HStack(spacing: Tokens.space2) {
                if !chat.isEmpty {
                    roundButton("Pencil", label: "New chat", action: newChat)
                }
                roundButton("Close", label: "Close") { dismiss() }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.vertical, Tokens.space2)
        .animation(.koreSnappy, value: chat.isEmpty)
    }

    /// The title opens the chat's menu, as Kore's (chat-conversation-menu.tsx):
    /// recent chats to jump back to, then what acts on this one.
    private var conversationMenu: some View {
        let settled = !chat.streaming
        let recent = chat.history.conversations.prefix(3)
        return Menu {
            Section("Recent chats") {
                ForEach(Array(recent)) { conversation in
                    Button { chat.open(conversation.id) } label: {
                        if conversation.id == chat.current.id { Label(conversation.title, image: "Check") } else { Text(conversation.title) }
                    }
                }
            }
            Section("This chat") {
                Button(action: newChat) { Label("New chat", image: "Plus") }.disabled(!settled)
                Button { renameText = chat.current.title; renamingCurrent = true } label: { Label("Rename", image: "Pencil") }.disabled(!settled)
                Button {
                    UIPasteboard.general.string = chat.current.markdown
                    Haptics.notify(.success)
                    flash("Chat copied")
                } label: { Label("Copy chat", image: "Copy") }.disabled(!settled)
                Button(action: saveAsNote) { Label("Save as note", image: "NotePlus") }.disabled(!settled)
                Button(role: .destructive) { chat.deleteCurrent() } label: { Label("Delete", image: "Trash") }.disabled(!settled)
            }
        } label: {
            HStack(spacing: Tokens.space1) {
                Text(chat.current.title)
                    .font(.kore(.control, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                KoreIcon(name: "ChevronDown", size: 14)
                    .foregroundStyle(Color(token: Tokens.textMuted))
            }
            .frame(minHeight: KoreLayout.target)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Chat menu")
        .accessibilityIdentifier("chat-menu")
        .alert("Rename chat", isPresented: $renamingCurrent) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { chat.rename(to: renameText) }
        }
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            KoreIcon(name: icon, size: 22)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    // MARK: Empty state

    /// The page this conversation is about.
    private var page: LivePageEntry? { chat.current.page.map(store.pages.pinned) }

    private var greeting: some View {
        VStack(spacing: Tokens.space4) {
            Spacer()
            // The transparent mark, inverted in light (the desktop boot screen's): no tile, no border.
            Image("MarkKore")
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
                .colorInvert(if: colorScheme == .light)
                .accessibilityHidden(true)
            VStack(spacing: Tokens.space2) {
                Text(page.map { "What should change in \($0.name)?" } ?? ChatGreeting.line(name: ChatSettings.name))
                    .font(.kore(.title))
                    .foregroundStyle(Color(token: Tokens.text))
                    .multilineTextAlignment(.center)
                Text(page != nil ? "Kore tries every change on your notes before it keeps it." : chat.model.onDevice ? "Ask your notes. Answers stay on this iPhone." : "Ask your notes anything.")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Tokens.space5)
            Spacer()
            Spacer()
            if page == nil { suggestions }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { composing = false }
    }

    /// The empty transcript's lists, as Kore's (mobile/chat-suggestions.tsx):
    /// questions a tap sends, then the saved prompts that stand on their own,
    /// which a tap puts in the composer to finish.
    private var suggestions: some View {
        let prompts = AIStore.shared.prompts.filter { !$0.body.contains("{{") }
        let shown = showAllPrompts ? prompts : Array(prompts.prefix(3))
        return VStack(alignment: .leading, spacing: Tokens.space1) {
            if AIStore.shared.providers.isEmpty {
                suggestionRow("Add an AI provider", icon: "Plus") { addingProvider = true }
                    .padding(.bottom, Tokens.space3)
            }
            SectionTitle(text: "Suggestions").padding(.horizontal, Tokens.cardPadding)
            ForEach(Self.starters, id: \.text) { starter in
                suggestionRow(starter.text, icon: starter.icon) {
                    Haptics.impact(.light)
                    send(starter.text)
                }
            }
            if !prompts.isEmpty {
                SectionTitle(text: "Your prompts").padding(.horizontal, Tokens.cardPadding).padding(.top, Tokens.space4)
                ForEach(shown) { prompt in
                    suggestionRow(prompt.label, icon: "Sparkles") {
                        Haptics.impact(.light)
                        draft = prompt.body
                        composing = true
                    }
                }
                if prompts.count > 3, !showAllPrompts {
                    Button { withAnimation(.koreSnappy) { showAllPrompts = true } } label: {
                        Text("Show \(prompts.count - 3) more")
                            .font(.kore(.control, .medium))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .padding(.leading, Tokens.textLeading)
                            .frame(minHeight: Tokens.rowMinHeight)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.screenMargin)
        .padding(.bottom, Tokens.space3)
        .sheet(isPresented: $addingProvider) { NavigationStack { AIPage() } }
    }

    private func suggestionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.iconGap) {
                KoreIcon(name: icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(width: Tokens.iconColumn)
                Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.cardPadding)
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(RowPressStyle())
    }

    private static let starters: [(text: String, icon: String)] = [
        ("Summarize my week", "CalendarDays"),
        ("What should I focus on today?", "Sun"),
        ("Which follow-ups am I missing?", "Flag"),
    ]

    // MARK: Transcript

    private var transcript: some View {
        let cards = chat.current.pageCards, pageUndo = chat.streaming ? nil : chat.current.pageUndo?.id, last = chat.current.messages.last?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.space5) {
                    ForEach(chat.current.messages) { message in
                        MessageView(message: message, streaming: chat.streaming && message.id == last,
                                    isMakingPage: chat.isMakingPage && message.id == last, pageCards: cards, pageUndo: pageUndo,
                                    openNote: openNote, retry: { chat.retry(vault: store.vault, pages: store.pageTools, onWrite: wrote) },
                                    undo: { line in undo(line, in: message) },
                                    saveReply: { saveReply(message.id) })
                            .id(message.id)
                    }
                    Color.clear.frame(maxHeight: 1).id("end")
                }
                .scrollTargetLayout()
                .padding(.horizontal, Tokens.space4)
                .padding(.vertical, Tokens.space4)
            }
            .scrollDismissesKeyboard(.interactively)
            // "Previous message" going back up a reply, ↓ for the latest line.
            .modifier(ChatJumps(ids: chat.current.messages.map(\.id), proxy: proxy, end: "end"))
            .defaultScrollAnchor(.bottom)
            // A growing reply keeps the transcript pinned to its last line.
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onChange(of: chat.current.messages.count) { _, _ in
                withAnimation(.koreSnappy) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    // MARK: Composer

    /// A typed message while a reply streams redirects it (Kore's steering).
    private var steering: Bool {
        chat.streaming && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chat.attachedImages.isEmpty && chat.attachedFiles.isEmpty
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if let page {
                ChatPageChip(page: page)
            }
            if (page == nil && chat.isEmpty || !chat.attached.isEmpty) && !steering {
                // What the question runs over: all notes, or the picked ones.
                let scope = ChatScope(titles: chat.attached.map(\.displayTitle), vault: store.vault.root.lastPathComponent)
                Button { composing = false; pickingNote = true } label: {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: chat.attached.isEmpty ? "Notebook" : "Note", size: 16)
                            .foregroundStyle(Color(token: Tokens.text))
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surface)))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(scope.title).font(.kore(.secondary, .semibold)).foregroundStyle(Color(token: Tokens.text))
                            Text(scope.detail).font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .lineLimit(1)
                        KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    .padding(.vertical, Tokens.space1)
                    .padding(.leading, Tokens.space1)
                    .padding(.trailing, Tokens.space3)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(scope.spoken)
                .accessibilityIdentifier("chat-scope")
            }
            if steering {
                Text("Steering, sent to the current reply").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
            }
            if !chat.attachedImages.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Tokens.space2) {
                        ForEach(chat.attachedImages) { photo in
                            PhotoThumb(data: photo.jpeg, size: 64)
                                .overlay(alignment: .topTrailing) {
                                    Button { chat.attachedImages.removeAll { $0.id == photo.id } } label: {
                                        KoreIcon(name: "Close", size: 12)
                                            .foregroundStyle(Color(token: Tokens.surface))
                                            .frame(width: 20, height: 20)
                                            .background(Circle().fill(Color(token: Tokens.text)))
                                            .frame(width: 44, height: 44, alignment: .topTrailing)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .offset(x: 6, y: -6)
                                    .accessibilityLabel("Remove photo")
                                }
                        }
                    }
                    .padding(.top, Tokens.space2)
                    .padding(.trailing, Tokens.space2)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
            if !chat.attachedFiles.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Tokens.space2) {
                        ForEach(chat.attachedFiles) { file in
                            ComposerFileChip(file: file) { chat.attachedFiles.removeAll { $0.id == file.id } }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            TextField(dictation.listening ? "Listening…" : "Ask anything", text: $draft, axis: .vertical)
                .font(.kore(.body))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1...6)
                .focused($composing)
                .submitLabel(.send)
                .onSubmit { send(draft) }
                .accessibilityIdentifier("chat-composer")
                .padding(.horizontal, Tokens.space1)
                .padding(.top, Tokens.space1)
            HStack(spacing: Tokens.space2) {
                plusButton
                Button { composing = false; quickModels = true } label: {
                    HStack(spacing: Tokens.space2) {
                        if chat.model.onDevice {
                            KoreIcon(name: "Lock", size: 16).foregroundStyle(Color(token: Tokens.textSecondary))
                        } else {
                            ProviderMark(logo: chat.model.logo, size: 16, brand: true).foregroundStyle(Color(token: Tokens.text))
                        }
                        Text(chat.model.short).font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.text))
                        if let tier = chat.model.tier {
                            KoreIcon(name: tier.icon, size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    .lineLimit(1)
                    .padding(.horizontal, Tokens.space3)
                    .padding(.vertical, Tokens.space2)
                    .background(Capsule().fill(Color(token: quickModels ? Tokens.surfaceActive : Tokens.surfaceHover)))
                    .frame(minHeight: KoreLayout.target)
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Model: \(chat.model.name)")
                .accessibilityIdentifier("chat-model")
                .popover(isPresented: $quickModels, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                    ModelQuickMenu(chat: chat, otherModels: {
                        quickModels = false
                        // One presentation at a time: the sheet waits for the popover to go.
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(350))
                            showModels = true
                        }
                    })
                    .presentationCompactAdaptation(.popover)
                }
                Spacer(minLength: 0)
                micButton
                sendButton
            }
        }
        .padding(Tokens.space3)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: Tokens.radius2xl))
        .glassEffectID("composer", in: addGlass)
        .overlay {
            if thinking { ThinkingGlow(cornerRadius: Tokens.radius2xl).transition(.opacity) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
        .overlay(alignment: .bottomLeading) {
            // Stands on top of the composer, growing upward.
            if addMounted {
                AddMenu(chat: chat, actions: addActions, revealed: addOut, glass: addGlass)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, composerHeight + Tokens.space3)
            }
        }
        // One container, so the menu's glass is born out of the composer's.
        .wrappedInGlassContainer(spacing: Tokens.space3)
        .padding(.horizontal, KoreLayout.margin)
        .padding(.bottom, Tokens.space2)
        .animation(.easeInOut(duration: 0.45), value: thinking)
        .animation(.koreSnappy, value: chat.attached)
        .animation(.koreSnappy, value: chat.attachedImages)
        .animation(.koreSnappy, value: chat.attachedFiles)
    }

    /// Waiting for the first words of a reply.
    private var thinking: Bool {
        guard chat.streaming, let last = chat.current.messages.last else { return false }
        return last.role == .assistant && last.text.isEmpty
    }

    private var plusButton: some View {
        Button {
            if addOpen { closeAdd() } else { openAdd() }
        } label: {
            KoreIcon(name: "Plus", size: 22)
                .foregroundStyle(Color(token: Tokens.text))
                .rotationEffect(.degrees(addOpen ? 45 : 0))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .animation(.koreBouncy, value: addOpen)
        .accessibilityLabel(addOpen ? "Close add menu" : "Add")
    }

    private var addActions: AddMenu.Actions {
        AddMenu.Actions(
            camera: { closeAdd { shooting = true } },
            photos: { closeAdd { pickingPhotos = true } },
            files: { closeAdd { importingFiles = true } },
            note: { closeAdd { pickingNote = true } },
            today: { closeAdd(then: attachToday) },
            save: chat.isEmpty ? nil : { closeAdd(then: saveAsNote) },
            newChat: { closeAdd(then: newChat) })
    }

    /// The menu's pieces come out of the composer one after another, the
    /// nearest first, each on a spring.
    private func openAdd() {
        composing = false
        addOpen = true
        addMounted = true
        let total = AddMenu.count(addActions)
        if reduceMotion {
            withAnimation(.koreFade) { addOut = total }
            return
        }
        Task { @MainActor in
            for step in 1...total {
                guard addOpen else { return }
                withAnimation(.koreBouncy) { addOut = step }
                try? await Task.sleep(for: .milliseconds(32))
            }
        }
    }

    /// Folds the menu back into the composer and runs `action` as it goes.
    private func closeAdd(then action: (() -> Void)? = nil) {
        addOpen = false
        withAnimation(.koreSnappy.reduced(reduceMotion)) {
            addOut = 0
        } completion: {
            if !addOpen { addMounted = false }
        }
        action?()
    }

    private func attachToday() {
        let path = store.daily.path(for: .now)
        if let today = store.vault.summary(of: path), !chat.attached.contains(today) { chat.attached.append(today) }
    }

    private func saveAsNote() {
        // As Kore: the transcript becomes a regular note and opens; the chat stays in history.
        guard let path = chat.saveAsNote(vault: store.vault) else {
            Haptics.notify(.error)
            flash("Couldn\u{2019}t save the chat as a note")
            return
        }
        store.noteChangedOnDisk(path)
        Haptics.notify(.success)
        openNote(path)
    }

    private func saveReply(_ id: UUID) {
        guard let path = chat.saveReply(id, vault: store.vault) else {
            Haptics.notify(.error)
            flash("Couldn\u{2019}t save the reply as a note")
            return
        }
        store.noteChangedOnDisk(path)
        Haptics.notify(.success)
        openNote(path)
    }

    private var micButton: some View {
        Button {
            Task { await dictation.toggle() }
        } label: {
            ZStack {
                if dictation.listening {
                    Circle()
                        .fill(Color(token: Tokens.accentSoft))
                        .scaleEffect(1 + CGFloat(dictation.level) * 0.35)
                        .animation(.easeOut(duration: 0.12), value: dictation.level)
                }
                KoreIcon(name: "Microphone", size: 22)
                    .foregroundStyle(Color(token: dictation.listening ? Tokens.accent : Tokens.textSecondary))
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(dictation.listening ? "Stop dictation" : "Dictate")
        .alert("Kore can't listen", isPresented: Binding(get: { dictation.denied }, set: { dictation.denied = $0 })) {
            Button("OK") {}
        } message: {
            Text("Allow the microphone and speech recognition for Kore Native in Settings.")
        }
    }

    private var sendButton: some View {
        let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.attached.isEmpty || !chat.attachedImages.isEmpty || !chat.attachedFiles.isEmpty
        return Button {
            if steering {
                chat.stop()
                send(draft)
            } else if chat.streaming { chat.stop() } else { send(draft) }
        } label: {
            KoreIcon(name: chat.streaming && !steering ? "Stop" : "ArrowUp", size: 22)
                .foregroundStyle(Color(token: Tokens.surface))
                .id(chat.streaming)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color(token: Tokens.text)))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .opacity(chat.streaming || canSend ? 1 : 0.3)
        .animation(.koreSnappy, value: canSend)
        .animation(.koreBouncy, value: chat.streaming)
        .disabled(!chat.streaming && !canSend)
        .accessibilityLabel(steering ? "Steer" : chat.streaming ? "Stop" : "Send")
    }

    // MARK: Actions

    private func send(_ text: String) {
        dictation.stop()
        chat.send(text, vault: store.vault, pages: store.pageTools, onWrite: wrote)
        draft = ""
    }

    private func newChat() {
        dictation.stop()
        draft = ""
        withAnimation(.koreSnappy) {
            chat.newChat()
            showDrawer = false
        }
        composing = true
    }

    /// A tool wrote a note: lists and the open editor pick it up.
    private func wrote(_ path: String) {
        store.noteChangedOnDisk(path)
    }

    /// Undo on a change line: the note goes back, or a toast says why not.
    private func undo(_ line: ToolActivity, in message: ChatMessage) {
        if let why = chat.undo(line, in: message, vault: store.vault) {
            flash(why)
            return
        }
        for path in Set((line.changes ?? []).map(\.path)) where line.page == nil { store.noteChangedOnDisk(path) }
        Haptics.impact(.soft)
        flash("Undone")
    }

    private func flash(_ text: String) {
        withAnimation(.koreSnappy) { toast = text }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.koreSnappy) { toast = nil }
        }
    }
}

private extension View {
    func wrappedInGlassContainer(spacing: CGFloat) -> some View {
        GlassEffectContainer(spacing: spacing) { self }
    }
}

// MARK: - A message

private struct MessageView: View {
    let message: ChatMessage
    let streaming: Bool
    let isMakingPage: Bool
    /// The lines that carry a page's card, and the one with its Undo.
    let pageCards: [UUID: String]
    let pageUndo: UUID?
    let openNote: (String) -> Void
    let retry: () -> Void
    let undo: (ToolActivity) -> Void
    let saveReply: () -> Void

    var body: some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: Tokens.space2) {
                if let files = message.files, !files.isEmpty {
                    VStack(alignment: .trailing, spacing: Tokens.space2) {
                        ForEach(files, id: \.file) { SentFileChip(ref: $0) }
                    }
                }
                if let images = message.images, !images.isEmpty {
                    HStack(spacing: Tokens.space2) {
                        ForEach(images, id: \.self) { name in
                            PhotoThumb(name: name, size: images.count == 1 ? 160 : 96)
                        }
                    }
                }
                let words = Self.userText(message.text)
                if !words.isEmpty {
                    Text(words)
                        .font(.kore(.row))
                        .foregroundStyle(Color(token: Tokens.text))
                        .padding(.horizontal, Tokens.space4)
                        .padding(.vertical, Tokens.space3)
                        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                        .textSelection(.enabled)
                }
            }
            .padding(.leading, 48)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: Tokens.space3) {
                if let paths = message.sources, !paths.isEmpty {
                    ChatContextSources(paths: paths, openNote: openNote)
                }
                if let thinking = message.thinking {
                    ChatThinkingLine(thinking: thinking, live: streaming)
                }
                if !message.activity.isEmpty {
                    let blocks = ActivityRuns.blocks(message.activity)
                    VStack(alignment: .leading, spacing: Tokens.space1) {
                        ForEach(blocks) { block in
                            switch block {
                            case .change(let line) where line.page != nil:
                                ChatPageStep(line: line, undo: line.id == pageUndo ? { undo(line) } : nil)
                                if let page = pageCards[line.id] { ChatPageCard(path: page, open: openNote).padding(.vertical, Tokens.space2) }
                            case .change(let line):
                                if line.failed { FailedToolRow(line: line) } else { activityRow(line) }
                            case .fold(let lines):
                                ActivityFold(lines: lines, streaming: streaming, working: streaming && block.id == blocks.last?.id) { line in
                                    if line.failed { FailedToolRow(line: line) } else { activityRow(line) }
                                }
                            }
                        }
                    }
                }
                if isMakingPage { ChatPageCardComing() }
                if !streaming {
                    let touched = ActivityRuns.touched(message.activity)
                    if !touched.isEmpty { TouchedNoteCards(notes: touched, openNote: openNote) }
                }
                if !message.text.isEmpty {
                    MarkdownText(markdown: message.text, streaming: streaming)
                    if !streaming {
                        HStack(spacing: 0) {
                            CopyReplyButton(text: message.text)
                            Button(action: saveReply) {
                                KoreIcon(name: "NotePlus", size: 16)
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, -10)
                            .accessibilityLabel("Save reply as note")
                            .accessibilityIdentifier("chat-save-reply")
                        }
                    }
                } else if streaming, message.thinking == nil, !isMakingPage {
                    ThinkingDots()
                }
                if let error = message.error {
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                        KoreIcon(name: "Info", size: 16)
                            .onFirstTextLine(capHeight: Tokens.role(.control).capHeight)
                        Text(error).font(.kore(.control))
                        Spacer(minLength: 0)
                        Button("Retry", action: retry)
                            .font(.kore(.control, .semibold))
                            .foregroundStyle(Color(token: Tokens.accent))
                            .frame(minHeight: KoreLayout.target)
                    }
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.horizontal, Tokens.space3)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func activityRow(_ line: ToolActivity) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            activityHead(line)
            // The hunk as a line diff, as Kore's edit card shows it.
            if let changes = line.changes, !streaming {
                ForEach(changes, id: \.path) { change in
                    ChatDiffBlock(rows: ChatDiff.rows(before: change.before ?? "", after: change.after), dimmed: line.undone == true)
                        .padding(.leading, Tokens.space1)
                }
            }
        }
    }

    private func activityHead(_ line: ToolActivity) -> some View {
        HStack(spacing: Tokens.space2) {
            Button {
                if let path = line.paths.first { openNote(path) }
            } label: {
                HStack(spacing: Tokens.space2) {
                    StepGlyph(icon: line.failed ? "Info" : line.icon)
                    Text(line.summary).font(.kore(.secondary)).lineLimit(1)
                        .strikethrough(line.undone == true)
                }
                .foregroundStyle(Color(token: line.failed || line.undone == true ? Tokens.textMuted : Tokens.textSecondary))
                .padding(.vertical, Tokens.space1)
            }
            .buttonStyle(.plain)
            .disabled(line.paths.count != 1)
            if let changes = line.changes, !changes.isEmpty, !streaming {
                if line.undone == true {
                    Text("Undone").font(.kore(.meta)).foregroundStyle(Color(token: Tokens.textMuted))
                } else {
                    // Kore's change card: the chat changed the note directly, one Undo away (#860).
                    Button { undo(line) } label: {
                        HStack(spacing: Tokens.space1) {
                            KoreIcon(name: "Undo", size: 14)
                            Text("Undo").font(.kore(.meta, .medium))
                        }
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, Tokens.space3)
                        .padding(.vertical, Tokens.space1)
                        .background(Capsule().fill(Color(token: Tokens.surface)))
                        .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chat-undo")
                }
            }
        }
    }

    /// The user's words without the attached-notes line the model reads.
    private static func userText(_ text: String) -> String {
        guard let range = text.range(of: "\n\n(Attached notes: ") else { return text }
        let names = text[range.upperBound...].dropLast()
            .components(separatedBy: ", ")
            .compactMap { $0.components(separatedBy: " (path:").first?.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) }
        let words = String(text[..<range.lowerBound])
        return (words.isEmpty ? "" : words + "\n") + "Attached: " + names.joined(separator: ", ")
    }
}

/// A run of read-only tool lines (PR 937): open while the answer streams,
/// folded to "Worked · N steps" once it is done; a tap opens or folds it.
struct ActivityFold<Row: View>: View {
    let lines: [ToolActivity]
    let streaming: Bool
    /// Still at work on this run: "Working" with a spinner instead of the count.
    let working: Bool
    @ViewBuilder let row: (ToolActivity) -> Row
    @State private var toggled: Bool?

    private var open: Bool { toggled ?? streaming }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            Button {
                withAnimation(.koreSnappy) { toggled = !open }
            } label: {
                HStack(spacing: Tokens.space2) {
                    if working { ProgressView().controlSize(.mini) }
                    Text(working ? "Working" : ActivityRuns.title(lines.count)).font(.kore(.secondary)).fixedSize()
                    if !working, let note = ActivityRuns.failedNote(lines.filter(\.failed).count) {
                        Text(note).font(.kore(.secondary)).lineLimit(1)
                    }
                    KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 14)
                }
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(minHeight: KoreLayout.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("chat-activity-fold")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                VStack(alignment: .leading, spacing: Tokens.space1) {
                    ForEach(lines) { line in row(line) }
                }
                .padding(.leading, Tokens.space1)
                .accessibilityLabel("Tool activity")
                .transition(.opacity)
            }
        }
    }
}

/// A tool call that didn't work, quietly (PR 937): "Couldn’t search" with a
/// chevron; a tap shows what went wrong in a muted mono block under it.
struct FailedToolRow: View {
    let line: ToolActivity
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            Button {
                withAnimation(.koreSnappy) { open.toggle() }
            } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Refresh", size: 14)
                    Text(ActivityRuns.failedLabel(line.tool)).font(.kore(.secondary)).lineLimit(1)
                    KoreIcon(name: open ? "ChevronDown" : "ChevronRight", size: 14)
                }
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.vertical, Tokens.space1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("chat-failed-tool")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                Text(line.summary)
                    .font(Font(Tokens.mono(12)))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
                    .padding(.leading, Tokens.space5)
                    .accessibilityIdentifier("chat-failed-detail")
                    .transition(.opacity)
            }
        }
    }
}

/// Three dots that breathe while the first words are on their way.
private struct ThinkingDots: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3) { i in
                Circle()
                    .fill(Color(token: Tokens.textMuted))
                    .frame(width: 7, height: 7)
                    .opacity(on ? 1 : 0.3)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.2), value: on)
            }
        }
        .frame(minHeight: KoreLayout.glyphSlot)
        .onAppear { on = true }
        .accessibilityLabel("Thinking")
    }
}

/// A reply's Markdown: headings, lists, quotes and code blocks as blocks,
/// inline marks through Foundation's parser, and [[wiki links]] as tappable
/// links that open the note.
struct MarkdownText: View {
    let markdown: String
    /// The reply is still arriving: new words fade in.
    var streaming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            let blocks = Self.blocks(markdown)
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(block)
                    // A paragraph after a list reads as a new thought: give it air.
                    .padding(.top, index > 0 && block.isParagraph && blocks[index - 1].isBullet ? Tokens.space2 : 0)
            }
        }
        .textSelection(.enabled)
        .tint(Color(token: Tokens.accent))
    }

    private enum Block {
        case heading(String, Int), bullet(String, Int, String), quote(String), code(String), paragraph(String)
        /// Kore's read-only reply view also draws these (chat-turn.tsx):
        /// a horizontal rule, a table, an image, and a `::note{path}` card.
        case rule, table([String], [[String]]), image(URL, String), note(String)
        var isBullet: Bool { if case .bullet = self { true } else { false } }
        var isParagraph: Bool { if case .paragraph = self { true } else { false } }
    }

    @ViewBuilder private func view(_ block: Block) -> some View {
        switch block {
        case .heading(let text, let level):
            StreamingText(text: Self.inline(text), animate: animates)
                .font(.kore(.headline))
                .foregroundStyle(Color(token: Tokens.text))
                .padding(.top, Tokens.space1)
        case .bullet(let text, let depth, let marker):
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                Text(marker).font(.kore(.row)).foregroundStyle(Color(token: Tokens.textMuted)).frame(minWidth: 14, alignment: .leading)
                StreamingText(text: Self.inline(text), animate: animates).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineSpacing(3)
            }
            .padding(.leading, CGFloat(depth) * Tokens.space4)
        case .quote(let text):
            Text(Self.inline(text))
                .font(.kore(.row))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .padding(.horizontal, Tokens.space3)
                .padding(.vertical, Tokens.space2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        case .code(let text):
            ScrollView(.horizontal) {
                Text(text).font(Font(Tokens.mono(14))).foregroundStyle(Color(token: Tokens.text))
                    .padding(Tokens.space3)
            }
            .scrollIndicators(.hidden)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
        case .paragraph(let text):
            StreamingText(text: Self.inline(text), animate: animates).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text)).lineSpacing(4)
        case .rule:
            // A pause in the answer, drawn as space and a short tone mark, never a full-width line.
            Capsule().fill(Color(token: Tokens.surfaceHover)).frame(width: 32, height: 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Tokens.space2)
        case .table(let header, let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: Tokens.space4, verticalSpacing: Tokens.space2) {
                    GridRow {
                        ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                            Text(Self.inline(cell)).font(.kore(.control, .semibold)).foregroundStyle(Color(token: Tokens.textSecondary))
                        }
                    }
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(0..<header.count, id: \.self) { i in
                                Text(Self.inline(i < row.count ? row[i] : "")).font(.kore(.control)).foregroundStyle(Color(token: Tokens.text))
                            }
                        }
                    }
                }
                .padding(Tokens.space3)
            }
            .scrollIndicators(.hidden)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
        case .image(let url, let alt):
            ReplyImage(url: url, alt: alt)
        case .note(let path):
            ChatNoteCard(path: path)
        }
    }

    private var animates: Bool { streaming && !reduceMotion }

    private static func blocks(_ source: String) -> [Block] {
        var blocks: [Block] = [], paragraph: [String] = [], code: [String]? = nil
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        let lines = source.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let raw = lines[index]
            index += 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let open = code { blocks.append(.code(open.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.isEmpty { flush(); continue }
            // A ::note{path} line of its own becomes a card (core note-directives.ts);
            // an unsafe path stays as text.
            if let match = line.wholeMatch(of: /::note\{path="([^"]+)"\}/), Self.safeNotePath(String(match.1)) {
                flush(); blocks.append(.note(String(match.1))); continue
            }
            if line.wholeMatch(of: /(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,}/) != nil {
                flush(); blocks.append(.rule); continue
            }
            if let match = line.wholeMatch(of: /!\[([^\]]*)\]\((https?:\/\/[^)\s]+)\)/), let url = URL(string: String(match.2)) {
                flush(); blocks.append(.image(url, String(match.1))); continue
            }
            // A table: a | row, then its | --- | divider.
            if line.hasPrefix("|"), index < lines.count, Self.isTableDivider(lines[index]) {
                flush()
                let header = Self.cells(line)
                index += 1
                var rows: [[String]] = []
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(Self.cells(lines[index]))
                    index += 1
                }
                blocks.append(.table(header, rows))
                continue
            }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count / 2
            if let level = ["# ", "## ", "### ", "#### "].firstIndex(where: { line.hasPrefix($0) }) {
                flush(); blocks.append(.heading(String(line.dropFirst(level + 2)), level + 1))
            } else if let box = line.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
                flush(); blocks.append(.bullet(String(line[box.upperBound...]), indent, (NoteMarks.TaskState(marker: line[box]) ?? .todo).sign))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flush(); blocks.append(.bullet(String(line.dropFirst(2)), indent, "•"))
            } else if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty, line[line.index(after: dot)...].hasPrefix(" ") {
                flush(); blocks.append(.bullet(String(line[line.index(dot, offsetBy: 2)...]), indent, String(line[...dot])))
            } else if line.hasPrefix("> ") {
                flush(); blocks.append(.quote(String(line.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    private static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|") { row.removeLast() }
        return row.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableDivider(_ line: String) -> Bool {
        let row = line.trimmingCharacters(in: .whitespaces)
        return row.hasPrefix("|") && row.contains("-") && row.allSatisfy { "|-: ".contains($0) }
    }

    /// A plain vault-relative Markdown path, as core's isSafeNoteDirectivePath.
    static func safeNotePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.count <= 512, !path.hasPrefix("/"), !path.contains("\\"),
              path.range(of: #"^[A-Za-z]:"#, options: .regularExpression) == nil else { return false }
        let segments = path.components(separatedBy: "/")
        return !segments.contains { $0.isEmpty || $0 == "." || $0 == ".." } && path.lowercased().hasSuffix(".md")
    }

    /// Inline Markdown, with `[[Note]]` and `[[Note|label]]` turned into
    /// `kore-note://` links first.
    static func inline(_ text: String) -> AttributedString {
        let linked = text.replacing(#/\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/#) { match in
            let target = String(match.1)
            let label = match.2.map(String.init) ?? target
            let encoded = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? target
            return "[\(label)](kore-note://\(encoded))"
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var out = (try? AttributedString(markdown: linked, options: options)) ?? AttributedString(text)
        for run in out.runs where run.link != nil {
            out[run.range].foregroundColor = Color(token: Tokens.accent)
            out[run.range].underlineStyle = nil
        }
        return out
    }
}

// MARK: - History drawer

/// The chats, from the left: Pinned and Recents, search, Settings and a new
/// chat at the foot, as the reference app lays them out.
private struct ChatDrawer: View {
    let chat: ChatController
    let close: () -> Void
    let newChat: () -> Void
    let madeWithAI: () -> Void
    @State private var query = ""
    @State private var renaming: Conversation?
    @State private var newTitle = ""
    @State private var showSettings = false
    private static let drawerShape = UnevenRoundedRectangle(bottomTrailingRadius: Tokens.radius2xl * 2, topTrailingRadius: Tokens.radius2xl * 2, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Chats")
                .font(.kore(.title))
                .kerning(Tokens.trackingSnug * 28)
                .foregroundStyle(Color(token: Tokens.text))
                .padding(.horizontal, Tokens.screenMargin)
                .padding(.top, Tokens.space4)
                .padding(.bottom, Tokens.space2)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if query.isEmpty {
                        KoreCard {
                            Button(action: madeWithAI) {
                                KoreRow(glyph: "Sparkles", title: "Made with AI", accessory: .chevron).padding(.horizontal, Tokens.rowPadding)
                            }
                            .buttonStyle(KorePressStyle())
                        }
                        .padding(.horizontal, Tokens.screenMargin)
                    }
                    let pinned = filter(chat.history.pinned), recents = filter(chat.history.recents)
                    if !pinned.isEmpty {
                        SectionLabel(text: "Pinned").padding(.horizontal, Tokens.sectionInset).padding(.top, Tokens.space3)
                        ForEach(pinned) { row($0) }
                    }
                    if !recents.isEmpty {
                        SectionLabel(text: "Recents").padding(.horizontal, Tokens.sectionInset).padding(.top, Tokens.space4)
                        ForEach(recents) { row($0) }
                    }
                    if pinned.isEmpty && recents.isEmpty {
                        Text(query.isEmpty ? "Your chats will be here." : "No chats match.")
                            .font(.kore(.control))
                            .foregroundStyle(Color(token: Tokens.textMuted))
                            .padding(.horizontal, Tokens.sectionInset)
                            .padding(.vertical, Tokens.space5)
                    }
                }
            }
            .scrollIndicators(.hidden)
            HStack(spacing: Tokens.space2) {
                KoreIconButton(icon: "Settings", label: "Chat settings", tint: Tokens.textSecondary) { showSettings = true }
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Search", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                    TextField("Search", text: $query).font(.kore(.control))
                }
                .padding(.horizontal, Tokens.space4)
                .frame(minHeight: KoreLayout.target)
                .glassEffect(.regular, in: .capsule)
                Button(action: newChat) {
                    KoreIcon(name: "Pencil", size: 22)
                        .foregroundStyle(Color(token: Tokens.surface))
                        .frame(width: KoreLayout.target, height: KoreLayout.target)
                        .background(Circle().fill(Color(token: Tokens.text)))
                }
                .buttonStyle(KorePressStyle(shape: AnyShape(Circle())))
                .accessibilityLabel("New chat")
            }
            .padding(.horizontal, Tokens.space4)
            .padding(.bottom, Tokens.space3)
        }
        .frame(maxWidth: 340, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
        .clipShape(Self.drawerShape)
        // Cast by the drawer's shape, not by its pixels: the drawer slides,
        // and a shadow of its content would blur the whole list on every frame.
        .background(Self.drawerShape.fill(Color(token: Tokens.surfaceApp)).shadow(color: .black.opacity(0.12), radius: 24, x: 8))
        .sheet(isPresented: $showSettings) {
            NavigationStack { AIPage() }
        }
        .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let r = renaming { chat.history.rename(r.id, to: newTitle) } }
        }
    }

    private func filter(_ list: [Conversation]) -> [Conversation] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return list }
        return list.filter { c in c.title.localizedCaseInsensitiveContains(q) || c.messages.contains { $0.text.localizedCaseInsensitiveContains(q) } }
    }

    private func row(_ conversation: Conversation) -> some View {
        let selected = conversation.id == chat.current.id
        return Button {
            chat.open(conversation.id)
            close()
        } label: {
            HStack(spacing: Tokens.space3) {
                Text(conversation.title)
                    .font(.kore(.row))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(conversation.updated.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                    .font(.kore(.meta))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                if selected { KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent)) }
            }
            .padding(.horizontal, Tokens.cardPadding)
            .frame(minHeight: KoreLayout.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padding(.horizontal, Tokens.screenMargin)
        .contextMenu {
            Button { chat.history.setPinned(!conversation.pinned, conversation.id) } label: {
                Label(conversation.pinned ? "Unpin" : "Pin", image: conversation.pinned ? "PinOff" : "Pin")
            }
            Button { newTitle = conversation.title; renaming = conversation } label: { Label("Rename", image: "Pencil") }
            Button(role: .destructive) {
                if chat.current.id == conversation.id { chat.newChat() }
                chat.history.delete(conversation.id)
            } label: { Label("Delete", image: "Trash") }
        }
    }
}

// MARK: - Model picker

private struct ModelPicker: View {
    @Bindable var chat: ChatController
    @Environment(\.dismiss) private var dismiss
    @State private var store = AIStore.shared
    @State private var addingProvider = false

    private var showsEffort: Bool { chat.model.config?.provider == .anthropic }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            Text("Model")
                .font(.kore(.headline))
                .foregroundStyle(Color(token: Tokens.text))
                .padding(.top, Tokens.space5)
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space1) {
                    row(.apple)
                    ForEach(store.providers) { config in
                        HStack(spacing: Tokens.space2) {
                            ProviderMark(logo: config.info.logo, size: 16)
                            Text(config.label).font(.kore(.secondary, .semibold)).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.top, Tokens.space3)
                        .padding(.leading, Tokens.space2)
                        ForEach(models(config)) { option in
                            row(ChatModelChoice(providerID: config.id, model: option.id))
                        }
                    }
                    if store.providers.isEmpty {
                        Button { addingProvider = true } label: {
                            HStack(spacing: Tokens.space3) {
                                KoreIcon(name: "Plus", size: 22).foregroundStyle(Color(token: Tokens.accent))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Add an AI provider").font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                                    Text("Use Claude, GPT, Gemini and more with your own key.")
                                        .font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(2)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, Tokens.space4)
                            .frame(minHeight: KoreLayout.rowDouble)
                            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
            }
            .scrollIndicators(.hidden)
            if showsEffort { EffortSlider(effort: $chat.effort) }
        }
        .padding(.horizontal, Tokens.space4)
        .koreFittedDetent(showsEffort ? 620 : 560)
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
        .animation(.koreSnappy, value: chat.model)
        .sheet(isPresented: $addingProvider) { NavigationStack { AIPage() } }
    }

    /// The models of an entry: its own default first, then what its key can call.
    private func models(_ config: AIProviderConfig) -> [AIModelOption] {
        var list = store.models(for: config)
        if !list.contains(where: { $0.id == config.model }) {
            list.insert(AIModelOption(id: config.model, label: AICatalog.modelLabel(config.provider, config.model), contextWindow: 0), at: 0)
        }
        return list
    }

    private func row(_ choice: ChatModelChoice) -> some View {
        Button {
            chat.model = choice
        } label: {
            HStack(spacing: Tokens.space3) {
                if choice.onDevice {
                    KoreIcon(name: "Lock", size: 22).foregroundStyle(Color(token: chat.model == choice ? Tokens.accent : Tokens.textSecondary))
                } else {
                    ProviderMark(logo: choice.logo, size: 22, brand: true).foregroundStyle(Color(token: Tokens.text))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.name).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                    if choice.onDevice {
                        Text(choice.detail).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if let tier = choice.tier {
                    HStack(spacing: Tokens.space1) {
                        KoreIcon(name: tier.icon, size: 14)
                        Text(tier.label).font(.kore(.secondary))
                    }
                    .foregroundStyle(Color(token: Tokens.textMuted))
                }
                if chat.model == choice {
                    KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.accent))
                }
            }
            .padding(.horizontal, Tokens.space4)
            .frame(minHeight: choice.onDevice ? 60 : 48)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous)
                .fill(Color(token: chat.model == choice ? Tokens.surfaceActive : Tokens.surface)))
        }
        .buttonStyle(RowPressStyle())
        .accessibilityIdentifier("model-\(choice.id)")
    }
}

/// Effort as a dark track with four stops, the reference's control.
private struct EffortSlider: View {
    @Binding var effort: ChatEffort

    var body: some View {
        VStack(spacing: Tokens.space2) {
            Text(effort.name)
                .font(.kore(.control, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
                .contentTransition(.numericText())
            GeometryReader { geo in
                let stops = ChatEffort.allCases
                let step = geo.size.width / CGFloat(stops.count)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(token: Tokens.text))
                    HStack(spacing: 0) {
                        ForEach(stops) { stop in
                            Circle()
                                .fill(Color(token: Tokens.surface).opacity(stop == effort ? 1 : 0.45))
                                .frame(width: stop == effort ? 12 : 6, height: stop == effort ? 12 : 6)
                                .frame(width: step, height: 44)
                                .contentShape(Rectangle())
                                .onTapGesture { effort = stop }
                        }
                    }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let i = min(max(Int(value.location.x / step), 0), stops.count - 1)
                    if stops[i] != effort { effort = stops[i] }
                })
            }
            .frame(minHeight: KoreLayout.target)
            Text("Higher effort means more thorough answers, but they take longer.")
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .multilineTextAlignment(.center)
        }
        .koreFeedback(.selection, trigger: effort)
        .animation(.koreSnappy, value: effort)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Effort")
        .accessibilityValue(effort.name)
        .accessibilityAdjustableAction { direction in
            let all = ChatEffort.allCases, i = all.firstIndex(of: effort) ?? 1
            switch direction {
            case .increment: effort = all[min(i + 1, all.count - 1)]
            case .decrement: effort = all[max(i - 1, 0)]
            @unknown default: break
            }
        }
    }
}

// MARK: - Note picker

/// Pick a note to attach: search over the vault's list.
struct NotePicker: View {
    var title = "Attach a note"
    let pick: (NoteSummary) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(Array((query.isEmpty ? store.notes : store.filtered(query)).prefix(80))) { note in
                Button {
                    pick(note)
                    dismiss()
                } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Note", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.displayTitle).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                            if !note.folder.isEmpty {
                                Text(note.folder).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                            }
                        }
                    }
                    .frame(minHeight: KoreLayout.target)
                }
                .listRowSeparator(.hidden)
            }
            .koreList()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a note")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Copy reply under a finished answer (Kore's chat-copy-button.tsx): the
/// glyph turns to a check for a moment once the text is on the clipboard.
private struct CopyReplyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            Haptics.selection()
            withAnimation(.koreSnappy) { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.koreSnappy) { copied = false }
            }
        } label: {
            KoreIcon(name: copied ? "Check" : "Copy", size: 16)
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -14)
        .padding(.vertical, -10)
        .accessibilityLabel(copied ? "Copied" : "Copy reply")
        .accessibilityIdentifier("chat-copy-reply")
    }
}

/// A note an answer points at (`::note{path}`), as Kore's chat-note-card.tsx:
/// the note's live title over its folder; a tap opens it through the chat's
/// link handler.
private struct ChatNoteCard: View {
    let path: String
    @Environment(VaultStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        let note = store.vault.summary(of: path)
        let folder = (path as NSString).deletingLastPathComponent
        Button {
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? path
            if let url = URL(string: "kore-note://" + encoded) { openURL(url) }
        } label: {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: "Note", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(note?.displayTitle ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                        .font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    if !folder.isEmpty {
                        Text(folder).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .padding(.horizontal, Tokens.space4)
            .frame(minHeight: KoreLayout.rowDouble)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Open \(note?.displayTitle ?? path)")
    }
}

/// An image in a reply, never drawn larger than it is (a favicon stays a
/// favicon), with rounded corners.
private struct ReplyImage: View {
    let url: URL
    let alt: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, 360))
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous)
                    .fill(Color(token: Tokens.surface)).frame(height: 160)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(alt.isEmpty ? "Image" : alt)
        .task(id: url) {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            image = UIImage(data: data)
        }
    }
}
