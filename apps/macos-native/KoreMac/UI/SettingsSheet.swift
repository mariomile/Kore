import SwiftUI

/// The Settings page pane, as a coordinate space.
private let settingsPane = "settingsPane"

/// Settings, as Tauri shows them (settings-modal.tsx + settings-screen.tsx):
/// a card over the dimmed window, its pages listed on the left (Sync, AI in
/// Kore, Connect Agents, Connected apps · Appearance, Writing · Vault, About Kore),
/// the chosen page on the right with its title, one line on what it is for,
/// and its sections, each a folding header over a sunken card.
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

        /// One plain sentence under the page title (sections.ts).
        var detail: String {
            switch self {
            case .sync: "Keep your notes the same on every device, and get them back if something goes wrong."
            case .ai: "The AI that answers you inside Kore. It changes your notes for you, always one Undo away."
            case .agents: "Give your other AIs your Kore memory. Notes marked private never leave your devices."
            case .integrations: "Bring meetings, highlights and your calendar into your notes."
            case .appearance: "Theme, color, font and how dense Kore feels."
            case .writing: "How the editor behaves, and what Kore does with what you paste and plan."
            case .vault: "The folder your notes live in, and how Kore reads it."
            case .about: "Version, updates and privacy."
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
    /// The card grows out of the Settings button and goes back into it: a
    /// panel has a place it lives while it is closed.
    @State private var shown = false
    /// Where the page's column starts in its pane: the title's edge.
    @State private var columnLead = MacTokens.pageGutter + MacTokens.space4
    /// The lit row's tone glides to the page chosen.
    @Namespace private var selection

    var body: some View {
        GeometryReader { proxy in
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
                card
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(shown || MacTokens.reduceMotion ? 1 : 0.86, anchor: origin(of: size, in: proxy))
                    .opacity(shown ? 1 : 0)
            }
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(MacTokens.arrive) { shown = true } }
        .onChange(of: session.showsSettings) { _, open in
            // Opened again on its way out, it turns around from where it is.
            withAnimation(open ? MacTokens.arrive : MacTokens.leave) { shown = open } completion: {
                if !session.showsSettings { session.settingsBuilt = false }
            }
        }
        .allowsHitTesting(session.showsSettings)
        .background {
            // Escape puts Settings away wherever the focus is.
            Button("Close Settings") { close() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    /// The Settings button's place, as an anchor of the card. Without one
    /// (the button never drawn) the card grows from its own centre.
    private func origin(of card: CGSize, in proxy: GeometryProxy) -> UnitPoint {
        guard let button = session.settingsOrigins[session.showsSidebar], card.width > 0, card.height > 0 else { return .center }
        let frame = proxy.frame(in: .global)
        let corner = CGPoint(x: frame.minX + (frame.width - card.width) / 2, y: frame.minY + (frame.height - card.height) / 2)
        return UnitPoint(x: (button.x - corner.x) / card.width, y: (button.y - corner.y) / card.height)
    }

    private var card: some View {
        // A look change repaints the card's chrome in place (`look` keys only
        // the parts that colour it), so the scroll and the card itself stay.
        HStack(spacing: 0) {
            navigator.id(look)
            // The page scrolls under its title bar, which softens what passes
            // beneath it (Tahoe's soft scroll edge): the title once, in the
            // page's own column, the close button at the bar's end.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(page.detail).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
                        .frame(maxWidth: 576, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, MacTokens.space6)
                    VStack(alignment: .leading, spacing: 0) { content }
                        .environment(\.settingsPageTitle, page.title)
                        .id("\(page.rawValue)#\(look)")
                }
                .padding(.top, MacTokens.space1)
                .padding(.bottom, MacTokens.pageGutter)
                // The title takes the column's edge as laid out, so a page
                // wider than the pane still starts where its title does.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(settingsPane)).minX } action: { columnLead = $0 }
                .modifier(PageColumn())
            }
            .scrollIndicators(.automatic)
            .safeAreaBar(edge: .top, spacing: 0) {
                Text(page.title).font(MacTokens.font(MacTokens.textSm, .semibold)).foregroundStyle(MacTokens.text)
                    .padding(.leading, columnLead)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 52)
                    .overlay(alignment: .trailing) {
                        StripButton(icon: "Close", help: "Close  esc") { close() }.padding(.trailing, MacTokens.space3)
                    }
                    .id(look)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .coordinateSpace(.named(settingsPane))
            .background { MacTokens.surface.id(look) }
        }
        .background { MacTokens.surfaceApp.id(look) }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.16), lineWidth: 1))
        // The shadow comes from a plain shape behind the card, never from the
        // card itself: a shadow of the card is redrawn from its content, so
        // every scrolled frame of the page blurred a 28 pt shadow anew.
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(MacTokens.surfaceApp)
                .shadow(color: .black.opacity(0.18), radius: 28, y: 12)
        }
    }

    /// The page's reading column, centred in the pane (Tauri's mx-auto
    /// max-w-3xl px-12).
    private struct PageColumn: ViewModifier {
        func body(content: Content) -> some View {
            content
                .frame(maxWidth: MacTokens.readingWidth, alignment: .leading)
                .padding(.horizontal, MacTokens.pageGutter + MacTokens.space4)
                .frame(maxWidth: .infinity)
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
        .frame(width: 224)
        .background(MacTokens.surfaceApp)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .sync: SyncSettings()
        case .ai: AISettings()
        case .agents: OtherAIsSettings()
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

/// Where the Settings button is, for the card that grows out of it.
private struct SettingsOrigin: ViewModifier {
    let sidebarOpen: Bool
    @Environment(MacSession.self) private var session

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGPoint.self) { proxy in
            let frame = proxy.frame(in: .global)
            return CGPoint(x: frame.midX, y: frame.midY)
        } action: { session.settingsOrigins[sidebarOpen] = $0 }
    }
}

extension View {
    func settingsOrigin(sidebarOpen: Bool) -> some View { modifier(SettingsOrigin(sidebarOpen: sidebarOpen)) }
}

// MARK: Building blocks (Tauri's settings/section.tsx, field.tsx, switch-field.tsx)

extension EnvironmentValues {
    /// The open Settings page's title: a section of the same name drops its
    /// header, so a one-section page never says its name twice.
    @Entry var settingsPageTitle = ""
}

/// One section of a page: its folding header over a sunken card.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var open: Bool

    /// `collapsed` starts it folded, like Tauri's `defaultCollapsed` (Agents > Advanced).
    init(_ title: String, collapsed: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
        self._open = State(initialValue: !collapsed)
    }

    @Environment(\.settingsPageTitle) private var pageTitle

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            if title != pageTitle {
            Button { withAnimation(MacTokens.snappy) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(title).font(MacTokens.font(13, .semibold)).foregroundStyle(MacTokens.text)
                    KoreIcon(name: "ChevronDown", size: 12).foregroundStyle(MacTokens.textMuted)
                        .rotationEffect(.degrees(open ? 0 : -90))
                }
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.korePlain)
            }
            if open || title == pageTitle {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surfaceApp))
                    .transition(.opacity)
            }
        }
        .padding(.bottom, MacTokens.space8)
    }
}

/// A setting with its title and one line on what it does, the control under them.
struct SettingsField<Control: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder let control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            SettingsLabel(title: title, detail: detail)
            control
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A setting with its control on the right.
struct LabeledRow<Control: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder let control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: MacTokens.space4) {
            SettingsLabel(title: title, detail: detail)
            Spacer(minLength: MacTokens.space4)
            control
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 14)
    }
}

struct SettingsLabel: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
            if let detail {
                Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// An on/off setting (Tauri's SettingsSwitchField), the accent switch on the right.
struct SettingsSwitch: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, _ detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        LabeledRow(title, detail) {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small).tint(MacTokens.accentFill)
                .onChange(of: isOn) { MacAppearance.knock() }
        }
    }
}

/// Muted text inside a card, padded like a field.
struct SettingsNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MacTokens.space4)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tauri's buttons in settings: a quiet bordered one, the accent one, the red one.
struct SettingsButton: View {
    enum Kind { case plain, primary, danger, link }
    let title: String
    var icon: String? = nil
    var kind: Kind = .plain
    var disabled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { KoreIcon(name: icon, size: 13) }
                Text(title).font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .link ? 0 : 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(kind == .plain ? MacTokens.textMuted.opacity(0.22) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .plain: MacTokens.text
        case .primary: MacTokens.textOnAccent
        case .danger: MacTokens.destructive
        case .link: MacTokens.accent
        }
    }

    private var fill: Color {
        switch kind {
        case .plain: hovering ? MacTokens.surfaceHover : MacTokens.surface
        case .primary: hovering ? MacTokens.accentFill.opacity(0.88) : MacTokens.accentFill
        case .danger: MacTokens.destructive.opacity(hovering ? 0.16 : 0.1)
        case .link: .clear
        }
    }
}

/// Tauri's option cards: one bordered card per choice, the chosen one lit in
/// the accent. With `icon`, a glyph sits over the centred name.
struct OptionCards<Option: Identifiable & RawRepresentable>: View where Option.RawValue == String {
    let options: [Option]
    @Binding var selected: String
    let label: (Option) -> String
    let detail: (Option) -> String?
    var icon: ((Option) -> String?)?
    var columns: Int?

    init(_ options: [Option], selected: Binding<String>, columns: Int? = nil,
         label: @escaping (Option) -> String, detail: @escaping (Option) -> String? = { _ in nil },
         icon: ((Option) -> String?)? = nil) {
        self.options = options
        self._selected = selected
        self.columns = columns
        self.label = label
        self.detail = detail
        self.icon = icon
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MacTokens.space2), count: columns ?? options.count), spacing: MacTokens.space2) {
            ForEach(options) { option in
                Card(label: label(option), detail: detail(option), icon: icon?(option), lit: option.rawValue == selected) { selected = option.rawValue }
            }
        }
    }

    private struct Card: View {
        let label: String
        let detail: String?
        let icon: String?
        let lit: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Group {
                    if let icon {
                        VStack(spacing: 6) {
                            KoreIcon(name: icon, size: 16)
                            Text(label).font(MacTokens.font(MacTokens.textXs, lit ? .medium : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    } else if let detail {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(label).font(MacTokens.font(MacTokens.textSm, .medium))
                                Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            Circle().strokeBorder(lit ? MacTokens.accent : MacTokens.textMuted.opacity(0.5), lineWidth: lit ? 4 : 1)
                                .frame(width: 13, height: 13).padding(.top, 2)
                        }
                        .padding(.horizontal, MacTokens.space3)
                        .padding(.vertical, 10)
                    } else {
                        Text(label).font(MacTokens.font(MacTokens.textXs, lit ? .medium : .regular))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                    }
                }
                .foregroundStyle(lit ? MacTokens.text : MacTokens.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovering && !lit ? MacTokens.surfaceHover : MacTokens.surface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(lit ? MacTokens.accent : MacTokens.text.opacity(0.08), lineWidth: lit ? 1.5 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.korePlain)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(lit ? .isSelected : [])
            .animation(MacTokens.snappy, value: lit)
        }
    }
}

/// A round 32 pt icon tile, the way Tauri's settings rows lead.
struct SettingsTile: View {
    let icon: String?
    var image: String? = nil
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface)
            if let image { Image(image).resizable().scaledToFit().frame(width: 16, height: 16) }
            else if let icon { KoreIcon(name: icon, size: 16).foregroundStyle(MacTokens.textSecondary) }
        }
        .frame(width: 32, height: 32)
    }
}

/// A status pill (Tauri's "Always on", "Connected").
struct SettingsPill: View {
    let text: String
    var icon: String? = "Check"
    var tone: Color = MacTokens.success
    var body: some View {
        HStack(spacing: 4) {
            if let icon { KoreIcon(name: icon, size: 12) }
            Text(text).font(MacTokens.font(MacTokens.textXs, .medium))
        }
        .foregroundStyle(tone)
        .padding(.horizontal, 8).frame(height: 24)
        .background(Capsule().fill(tone.opacity(0.12)))
    }
}
