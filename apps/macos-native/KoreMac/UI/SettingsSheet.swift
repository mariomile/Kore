import SwiftUI

/// Settings, as Tauri shows them (settings-modal.tsx + settings-screen.tsx):
/// a card over the dimmed window, its pages listed on the left (Sync, AI in
/// Kore, Connect Agents, Connected apps · Appearance, Writing · Vault, About Kore),
/// the chosen page on the right with its title and its sections, each a quiet
/// label over a sunken card.
/// Escape, a click outside and the close button all put it away.
struct SettingsSheet: View {
    enum Page: String, CaseIterable, Identifiable {
        case sync, ai, agents, integrations, appearance, writing, vault, about
        var id: String { rawValue }

        var title: String {
            switch self {
            case .sync: "Sync"
            case .ai: "AI in Kore"
            case .agents: "Connect Agents"
            case .integrations: "Connected apps"
            case .appearance: "Appearance"
            case .writing: "Writing"
            case .vault: "Vault"
            case .about: "About Kore"
            }
        }

        /// Tauri's group-icons.ts.
        var icon: String {
            switch self {
            case .sync: "Refresh"
            case .ai: "Sparkles"
            case .agents: "Bot"
            case .integrations: "Plug"
            case .appearance: "SunDim"
            case .writing: "Pencil"
            case .vault: "Folder"
            case .about: "Info"
            }
        }

        /// A new cluster starts here (SETTINGS_GROUP_BREAKS).
        var breaks: Bool { self == .appearance || self == .vault }
    }

    static let pageKey = "kore.mac.settingsPage"
    /// The app's look revision: a change redraws the page, in place.
    var look = 0

    @Environment(MacSession.self) private var session
    @AppStorage(SettingsSheet.pageKey) private var stored = Page.sync.rawValue

    private var page: Page { Page(rawValue: stored) ?? .sync }
    @State private var shown = false
    /// The lit row's tone glides to the page chosen.
    @Namespace private var selection

    var body: some View {
        GeometryReader { proxy in
            let _ = SettingsTrace.note("reader \(proxy.size.width)x\(proxy.size.height) insets \(proxy.safeAreaInsets.top) \(proxy.safeAreaInsets.leading) \(proxy.safeAreaInsets.trailing) shown \(shown)")
            ZStack {
                // The window stays readable under a light scrim and a soft
                // focus (Tauri's bg-scrim/25 + backdrop-blur-sm). Both only
                // fade: nothing under Settings is blurred frame by frame.
                KoreBackdrop()
                    .opacity(shown ? 1 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                // A fixed size, as Tauri's h-[min(740px,100vh-4rem)]: the card
                // never grows or shrinks with the page it shows.
                let size = CGSize(width: min(1100, proxy.size.width - 64), height: min(740, proxy.size.height - 64))
                card(width: size.width)
                    .panelWidth(size.width).frame(height: size.height)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("settings.card")
                    .opacity(shown ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            SettingsTrace.note("appear")
            if SettingsTrace.scoped { DispatchQueue.main.async { withAnimation(MacTokens.fade) { shown = true } } } else { withAnimation(MacTokens.fade) { shown = true } }
        }
        .onChange(of: session.showsSettings) { _, open in
            // Opened again on its way out, it turns around from where it is.
            withAnimation(MacTokens.fade) { shown = open } completion: {
                if !session.showsSettings { session.settingsBuilt = false }
            }
        }
        .allowsHitTesting(session.showsSettings)
        .background {
            // Escape puts Settings away wherever the focus is, once no dialog lies over it.
            Button("Close Settings") { close() }.keyboardShortcut(.cancelAction).disabled(session.dialog != nil).opacity(0).allowsHitTesting(false)
        }
    }

    private static let navigatorWidth: CGFloat = 224

    private func card(width: CGFloat) -> some View {
        // A look change repaints the card's chrome in place (`look` keys only
        // the parts that colour it), so the scroll and the card itself stay.
        HStack(spacing: 0) {
            navigator.id(look)
            // The page scrolls under its title bar, which softens what passes
            // beneath it (Tahoe's soft scroll edge): the title once, in the
            // page's own column, the close button at the bar's end.
            PageScroll {
                VStack(alignment: .leading, spacing: 0) { content }
                    .id("\(page.rawValue)#\(look)")
                    .padding(.top, MacTokens.space3)
                    .padding(.bottom, MacTokens.pageGutter)
                    .settingsColumn()
                    // The whole pane's width, like the title's: a scroll bar that always
                    // shows (a Mac with a mouse) covers the gutter, it moves nothing.
                    .panelWidth(max(0, width - Self.navigatorWidth))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { SettingsTrace.note("document \($0), pane \(width - Self.navigatorWidth)") }
            }
            .scrollIndicators(.automatic)
            .onScrollGeometryChange(for: String.self) { "offset \($0.contentOffset) insets \($0.contentInsets) content \($0.contentSize) container \($0.containerSize)" } action: { _, now in SettingsTrace.note(now) }
            // On the page's own surface: macOS's soft edge drew the rows through the title.
            .safeAreaInset(edge: .top, spacing: 0) {
                Text(page.title).font(MacTokens.font(MacTokens.textSm, .semibold)).foregroundStyle(MacTokens.text)
                    .accessibilityIdentifier("settings.title")
                    .settingsColumn()
                    .frame(height: 52)
                    .overlay(alignment: .trailing) {
                        StripButton(icon: "Close", help: "Close  esc") { close() }.padding(.trailing, MacTokens.space3)
                    }
                    .background(MacTokens.surface)
                    .id(look)
            }
            .background { MacTokens.surface.id(look) }
            // Over Settings: the window's own notices stand under its scrim.
            .overlay(alignment: .bottom) {
                ZStack {
                    if let notice = session.notice {
                        NoticePill(notice: notice).padding(.bottom, MacTokens.space5).id(notice.id)
                    }
                }
                .animation(MacTokens.snappy, value: session.notice)
            }
        }
        .background { MacTokens.surfaceApp.id(look) }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.16), lineWidth: 1).allowsHitTesting(false))
        // The shadow comes from a plain shape behind the card, never from the
        // card itself: a shadow of the card is redrawn from its content, so
        // every scrolled frame of the page blurred a 28 pt shadow anew.
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(MacTokens.surfaceApp)
                .shadow(color: .black.opacity(0.18), radius: 28, y: 12)
        }
    }

    private var navigator: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(MacTokens.font(MacTokens.textSm, .semibold)).foregroundStyle(MacTokens.text)
                .padding(.leading, MacTokens.space2)
                .frame(height: 52)
                .padding(.bottom, MacTokens.space2)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Page.allCases) { entry in
                    if entry.breaks { Color.clear.frame(height: MacTokens.space3) }
                    PageRow(page: entry, lit: entry == page, selection: selection) { stored = entry.rawValue }
                }
            }
            Spacer()
        }
        // Only the tone glides: the page itself is there at the click.
        .animation(MacTokens.snappy, value: stored)
        .padding(.horizontal, MacTokens.space3)
        .padding(.bottom, MacTokens.space5)
        .panelWidth(Self.navigatorWidth)
        .background(MacTokens.surfaceApp)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .sync: SyncSettings()
        case .ai: AISettings()
        case .agents: ConnectAgentsSettings()
        case .integrations: ConnectedAppsSettings()
        case .appearance: AppearanceSettings()
        case .writing: WritingSettings()
        case .vault: VaultSettings()
        case .about: AboutSettings()
        }
    }

    private func close() { session.showsSettings = false }

    private struct PageRow: View {
        let page: Page
        let lit: Bool
        let selection: Namespace.ID
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                // The main sidebar's row: 28, 13, glyph in ink when chosen (§9).
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: page.icon, size: 16).foregroundStyle(lit ? MacTokens.text : MacTokens.textSecondary)
                        .frame(width: 20)
                    Text(page.title).font(MacTokens.row)
                        .foregroundStyle(MacTokens.text)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacTokens.space2)
                .frame(height: MacTokens.rowSingle)
                .background {
                    let tone = RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    if lit {
                        tone.fill(MacTokens.surfaceActive).matchedGeometryEffect(id: "lit", in: selection)
                    } else {
                        tone.fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(lit ? .isSelected : [])
        }
    }
}

/// Trial only: what Settings was laid out with, in order.
enum SettingsTrace {
    static let path = UserDefaults.standard.string(forKey: "KoreSettingsTrace")
    static let scoped = UserDefaults.standard.bool(forKey: "KoreSettingsScoped")

    static func note(_ line: String) {
        guard let path else { return }
        let text = Data("\(Int(ProcessInfo.processInfo.systemUptime * 1000) % 1_000_000) \(line)\n".utf8)
        if let file = FileHandle(forWritingAtPath: path) {
            file.seekToEndOfFile()
            file.write(text)
            try? file.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: text)
        }
    }
}
