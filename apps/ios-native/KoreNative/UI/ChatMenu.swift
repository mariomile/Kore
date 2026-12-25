import SwiftUI

/// The chats, on a layer under the open one, which slides aside: Made with AI,
/// the chats by day, search and a new chat at the foot, Settings on top.
struct ChatMenu: View {
    /// How far the open chat slides.
    static let width: CGFloat = 334

    let chat: ChatController
    let isOpen: Bool
    let close: () -> Void
    let newChat: () -> Void
    let madeWithAI: () -> Void
    @State private var finder = ChatFinder()
    @State private var showSettings = false
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Over the list's fade, which would cut the shadow of its button.
            header.zIndex(1)
            ChatMenuList(chat: chat, finder: finder, open: { chat.open($0); close() }, madeWithAI: madeWithAI)
            foot
        }
        .frame(maxHeight: .infinity)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
        // The keyboard goes with the list, before the page is back over it.
        .onChange(of: isOpen) { _, open in if !open { searching = false } }
        .task(id: finder.ask(chat.history)) { await finder.find(in: chat.history) }
        .sheet(isPresented: $showSettings) { AISettingsSheet() }
    }

    private var header: some View {
        HStack {
            Text("Chats")
                .font(.kore(.title))
                .kerning(Tokens.trackingSnug * 28)
                .foregroundStyle(Color(token: Tokens.text))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            KoreIconButton(icon: "Settings", label: "Chat settings", tint: Tokens.textSecondary) { showSettings = true }
        }
        .padding(.leading, Tokens.space5)
        .padding(.trailing, Tokens.space4)
        .padding(.vertical, Tokens.space2)
    }

    private var foot: some View {
        HStack(spacing: Tokens.space2) {
            SearchPill(placeholder: "Search", text: $finder.query, focused: $searching, glass: true)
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
        .padding(.top, Tokens.space1)
        .padding(.bottom, searching ? Tokens.space3 : 0)
    }
}

/// Made with AI, then the chats under their days.
private struct ChatMenuList: View {
    let chat: ChatController
    let finder: ChatFinder
    let open: (UUID) -> Void
    let madeWithAI: () -> Void
    @State private var renaming: UUID?
    @State private var newTitle = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let groups = finder.groups(chat.history)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if finder.asking.isEmpty { madeWithAIRow }
                ForEach(groups, id: \.label) { group in
                    SectionLabel(text: group.label)
                        .padding(.horizontal, Tokens.space3)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.items) { row in
                        Button { open(row.id) } label: { ChatMenuRow(row: row, chat: chat, selected: row.id == chat.openID) }
                            .buttonStyle(KorePressStyle())
                            .accessibilityAddTraits(row.id == chat.openID ? .isSelected : [])
                            .contextMenu { menu(row.conversation) }
                    }
                }
                if groups.isEmpty { nothing.padding(.top, Tokens.space8) }
            }
            .padding(.horizontal, Tokens.space2)
            // Room for the last rows over the fade, and over Undo while it is up.
            .padding(.bottom, chat.history.deletedNotice == nil ? Tokens.space6 : 76)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .top) { ScrollEdgeFade(edge: .top, height: 10) }
        .overlay(alignment: .bottom) { ScrollEdgeFade(edge: .bottom, height: 28) }
        .overlay(alignment: .bottom) { ChatDeletedToast(chat: chat) }
        .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let renaming { chat.rename(renaming, to: newTitle) } }
        }
    }

    private var madeWithAIRow: some View {
        Button(action: madeWithAI) {
            HStack(spacing: KoreLayout.glyphGap) {
                KoreIcon(name: "Sparkles", size: KoreLayout.glyphSize)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(width: KoreLayout.glyphSlot, alignment: .leading)
                Text("Made with AI").font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: 0)
                KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            }
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
        .padding(.top, Tokens.space1)
    }

    private var nothing: some View {
        finder.asking.isEmpty
            ? EmptyState(title: "Your chats will be here", icon: "Chat", message: "Ask your notes something to start.")
            : EmptyState(title: "No chats match “\(finder.asking)”", icon: "SearchOff", message: "Search looks in titles and messages.")
    }

    @ViewBuilder private func menu(_ conversation: Conversation) -> some View {
        Button { withAnimation(.koreSnappy.reduced(reduceMotion)) { chat.setPinned(!conversation.pinned, conversation.id) } } label: {
            Label(conversation.pinned ? "Unpin" : "Pin", image: conversation.pinned ? "PinOff" : "Pin")
        }
        Button { newTitle = conversation.title; renaming = conversation.id } label: { Label("Rename", image: "Pencil") }
        Button(role: .destructive) { withAnimation(.koreSnappy.reduced(reduceMotion)) { chat.delete(conversation.id) } } label: { Label("Delete", image: "Trash") }
    }
}

/// A chat: whose model, its title, and how it ended or what it is doing. The
/// open one is a tone up, its ink stronger.
private struct ChatMenuRow: View {
    let row: ChatRow
    let chat: ChatController
    let selected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: KoreLayout.glyphGap) {
            ChatMarkIcon(mark: row.conversation.mark, size: KoreLayout.glyphSize)
                .foregroundStyle(Color(token: selected ? Tokens.text : Tokens.textSecondary))
                .frame(width: KoreLayout.glyphSlot, height: 22, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.title.lit(Color(token: Tokens.accentSoft)))
                    .font(.kore(.row, selected ? .medium : .regular))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                    .frame(minHeight: 22)
                ChatRowLine(row: row, chat: chat, tone: Color(token: Tokens.accentSoft))
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary).mix(with: Color(token: Tokens.text), by: selected ? 0.35 : 0))
                    .frame(minHeight: 20)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space3)
        .padding(.vertical, 7)
        .frame(minHeight: KoreLayout.rowDouble)
        .background(shape.fill(Color(token: selected ? Tokens.surfaceActive : .clear)))
        .contentShape(shape)
        .contentShape(.contextMenuPreview, shape)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous) }
}

/// Undo for the chats just deleted, for as long as they can come back.
struct ChatDeletedToast: View {
    let chat: ChatController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice = chat.history.deletedNotice {
                GlassToast(text: notice, icon: "Trash", action: ("Undo", { withAnimation(.koreSnappy.reduced(reduceMotion)) { chat.undoDelete() } }))
            }
        }
        .animation(.koreSnappy.reduced(reduceMotion), value: chat.history.deletedNotice)
    }
}

/// The open chat beside the list: moved aside as a sheet of its own, with the
/// screen's round corners. The list shows where it was, a tap brings it back.
struct ChatAside: ViewModifier {
    let aside: Bool
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var safe = EdgeInsets()

    func body(content: Content) -> some View {
        let shape = ScreenShape(radius: aside ? 56 : 0, bleed: safe), shade = scheme == .dark ? 0.35 : 0.08
        content
            .accessibilityHidden(aside)
            .overlay {
                if aside {
                    Button(action: close) { Color.clear.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .ignoresSafeArea()
                        .accessibilityLabel("Back to the chat")
                }
            }
            // A step up the ramp in the dark, where a shadow doesn't show.
            .background(shape.fill(Color(token: Tokens.surfaceActive)).opacity(aside && scheme == .dark ? 1 : 0))
            .background(shape.fill(Color(token: Tokens.surfaceApp)))
            .clipShape(shape)
            // Cast by the page's shape, not by its pixels, which would blur the whole chat on every frame.
            .background(shape.fill(Color(token: Tokens.surfaceApp)).shadow(color: .black.opacity(shade), radius: 12, x: -6).opacity(aside ? 1 : 0))
            .overlay(shape.stroke(Color(token: Tokens.border), lineWidth: 1).opacity(aside ? 1 : 0).allowsHitTesting(false))
            .offset(x: aside ? ChatMenu.width : 0)
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safe = $0 }
            // The keyboard is the list's search: the page behind stays put.
            .ignoresSafeArea(aside ? .keyboard : [], edges: .bottom)
    }
}

/// The whole screen from inside its safe area.
private struct ScreenShape: Shape {
    var radius: CGFloat
    let bleed: EdgeInsets
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let screen = CGRect(x: rect.minX - bleed.leading, y: rect.minY - bleed.top,
                            width: rect.width + bleed.leading + bleed.trailing, height: rect.height + bleed.top + bleed.bottom)
        return Path(roundedRect: screen, cornerRadius: radius, style: .continuous)
    }
}
