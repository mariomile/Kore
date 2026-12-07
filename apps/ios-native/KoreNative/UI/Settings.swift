import EventKit
import SwiftUI

/// The Settings pages, in the Mac sidebar's order and clusters
/// (mobile/settings-home.tsx). Vault has no row: the card above the list is
/// its way in.
enum SettingsPage: Hashable, Identifiable {
    case vault, sync, agents, connected, ai, appearance, writing, about

    var id: Self { self }

    static let clusters: [[SettingsPage]] = [
        [.sync, .agents, .connected],
        [.ai, .appearance, .writing],
        [.about],
    ]

    var title: String {
        switch self {
        case .vault: "Vault"
        case .sync: "Sync"
        case .agents: "Agents"
        case .connected: "Connected apps"
        case .ai: "AI"
        case .appearance: "Appearance"
        case .writing: "Writing"
        case .about: "About"
        }
    }

    var icon: String {
        switch self {
        case .vault: "Folder"
        case .sync: "Cloud"
        case .agents: "Bot"
        case .connected: "Plug"
        case .ai: "Sparkles"
        case .appearance: "Sun"
        case .writing: "Pencil"
        case .about: "Info"
        }
    }
}

/// What the search field looks through (mobile/settings-search.ts): each
/// section's words, and the page it lives on. Only the sections this app has.
enum SettingsSection: CaseIterable {
    case status, graph, agents, appearance, calendar, editor, ai, connectors, about

    var title: String {
        switch self {
        case .status: "Sync status"
        case .graph: "Vault"
        case .agents: "Add Kore to"
        case .appearance: "Appearance"
        case .calendar: "Calendar"
        case .editor: "Editor"
        case .ai: "AI"
        case .connectors: "Connectors"
        case .about: "About"
        }
    }

    var page: SettingsPage {
        switch self {
        case .status: .sync
        case .graph: .vault
        case .agents: .agents
        case .appearance: .appearance
        case .calendar, .connectors: .connected
        case .editor: .writing
        case .ai: .ai
        case .about: .about
        }
    }

    var terms: String {
        switch self {
        case .status: "sync status devices iphone space storage kore cloud github icloud"
        case .graph: "vault graph storage device icloud this device switch"
        case .agents: "agents claude chatgpt grok connect connector mcp"
        case .appearance: "appearance theme system light ash paper dark graphite ink space midnight accent color red orange yellow green teal blue purple pink text size small medium large font sans serif mono spacing compact relaxed corners default round haptic feedback haptics vibration"
        case .calendar: "calendar events access open settings"
        case .editor: "editor smooth caret animation start bullet bullet after heading typography writing autocorrect spelling folders"
        case .ai: "ai provider model system prompt api key"
        case .connectors: "integrations connectors readwise granola highlights meetings import sync daily"
        case .about: "about notes version privacy policy"
        }
    }

    static func matching(_ query: String) -> [SettingsSection] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.filter { $0.terms.contains(needle) }
    }
}

/// Settings: a list of pages with a vault card and a search field, as the
/// Kore iPhone app has it (mobile/settings-home.tsx), each page its own screen.
struct SettingsSheet: View {
    /// A page to open straight away (the sync pill opens Sync).
    var start: SettingsPage?

    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var signal = AppearanceSignal.shared
    @State private var path: [SettingsPage] = []
    @State private var query = ""

    private var results: [SettingsSection] { SettingsSection.matching(query) }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var cloudValue: String {
        guard cloud.connected else { return "Off" }
        return SyncStatusLine(cloud.status, step: cloud.step, connected: true)?.label ?? "On"
    }

    private func value(_ page: SettingsPage) -> String? {
        switch page {
        case .sync: cloudValue
        case .appearance: Appearance.theme.title
        default: nil
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if searching { found } else { home }
            }
            .id(signal.sheetRevision)
            .font(.inter(15))
            .koreList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search settings")
            .navigationDestination(for: SettingsPage.self) { page in
                destination(page).id(signal.sheetRevision)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        // A theme or accent repaints Settings itself at once (the list and the
        // open page rebuild in place, so the page stays open); the pages under
        // it follow when it closes.
        .preferredColorScheme(signal.scheme)
        .onAppear { if let start, path.isEmpty { path = [start] } }
        .onDisappear { signal.commit() }
    }

    // MARK: Home

    @ViewBuilder private var home: some View {
        Section {
            NavigationLink(value: SettingsPage.vault) {
                HStack(spacing: Tokens.space3) {
                    ZStack {
                        Circle().fill(Color(token: Tokens.surfaceActive))
                        KoreIcon(name: "Folder", size: 22).foregroundStyle(Color(token: Tokens.textSecondary))
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.vault.root.lastPathComponent)
                            .font(.inter(17, .semibold))
                            .foregroundStyle(Color(token: Tokens.text))
                            .lineLimit(1)
                        Text(vaultDetail)
                            .font(.inter(14))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .lineLimit(1)
                    }
                }
                .frame(minHeight: 56)
            }
        }
        .listRowSeparator(.hidden)
        ForEach(SettingsPage.clusters, id: \.first) { cluster in
            Section {
                ForEach(cluster) { page in
                    NavigationLink(value: page) {
                        Label { Text(page.title) } icon: {
                            KoreIcon(name: page.icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        }
                        .badge(value(page).map { Text($0) })
                        .frame(minHeight: 44)
                    }
                }
            }
            .listRowSeparator(.hidden)
        }
    }

    private var vaultDetail: String {
        let notes = "\(store.notes.count) notes"
        return cloud.connected ? "\(notes) · Kore Cloud" : notes
    }

    @ViewBuilder private var found: some View {
        if results.isEmpty {
            Text("No settings found")
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(maxWidth: .infinity, minHeight: 120)
                .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(results, id: \.self) { section in
                    NavigationLink(value: section.page) {
                        Label { Text(section.title) } icon: {
                            KoreIcon(name: section.page.icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        }
                        .badge(Text(section.page.title))
                        .frame(minHeight: 44)
                    }
                }
            }
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private func destination(_ page: SettingsPage) -> some View {
        switch page {
        case .vault: VaultPage()
        case .sync: CloudSettingsView()
        case .agents: AgentsPage()
        case .connected: ConnectedAppsPage()
        case .ai: ChatSettingsView()
        case .appearance: AppearancePage()
        case .writing: WritingPage()
        case .about: AboutPage()
        }
    }
}

// MARK: - Pages

private struct VaultPage: View {
    @Environment(VaultStore.self) private var store

    var body: some View {
        List {
            Section {
                LabeledContent("Vault", value: store.vault.root.lastPathComponent)
                LabeledContent("Notes", value: "\(store.notes.count)")
                LabeledContent("List from", value: store.source == .index ? "Kore index" : "Folder walk")
            }
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Vault")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "Add Kore to" (mobile/settings-agents-group.tsx): the agents that reach the
/// vault through Kore Cloud, with the same words as the Mac's cards. They are
/// connected from the Mac, which holds Kore Cloud's owner key, so there is no
/// button here.
private struct AgentsPage: View {
    private static let agents: [(name: String, where: String)] = [
        ("Claude", "Web, desktop and iPhone"),
        ("ChatGPT", "On the web"),
        ("Grok", "On the web"),
    ]

    var body: some View {
        List {
            Section {
                ForEach(Self.agents, id: \.name) { agent in
                    HStack(spacing: Tokens.space3) {
                        ZStack {
                            Circle().fill(Color(token: Tokens.surfaceActive))
                            KoreIcon(name: "Bot", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        }
                        .frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(agent.name).font(.inter(15, .medium)).foregroundStyle(Color(token: Tokens.text))
                            Text(agent.where).font(.inter(13)).foregroundStyle(Color(token: Tokens.textSecondary))
                        }
                    }
                    .frame(minHeight: 52)
                    .accessibilityElement(children: .combine)
                }
            } header: { SectionTitle(text: "Add Kore to") } footer: {
                Text("Connect them from Kore on your Mac. Claude on your iPhone then has your notes too.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Agents")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Connected apps: what the iPhone lets Kore read. Granola and Readwise
/// connect from the Mac for now.
private struct ConnectedAppsPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var access = EKEventStore.authorizationStatus(for: .event)

    private var allowed: Bool { access == .fullAccess }

    var body: some View {
        List {
            Section {
                LabeledContent("Today's events", value: allowed ? "On" : "Off")
                    .frame(minHeight: 44)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    HStack(spacing: Tokens.space3) {
                        KoreIcon(name: "ExternalLink", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                        Text("Open Settings").foregroundStyle(Color(token: Tokens.text))
                        Spacer()
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            } header: { SectionTitle(text: "Calendar") } footer: {
                Text("Calendar events show under the day's title in Daily. Change the access in the iPhone's Settings.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Connected apps")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, _ in access = EKEventStore.authorizationStatus(for: .event) }
    }
}

/// Writing: how the note text behaves, and how Notes opens.
private struct WritingPage: View {
    @State private var smoothCaret = EditorPrefs.smoothCaret
    @State private var startWithBullet = EditorPrefs.startWithBullet
    @State private var bulletAfterHeading = EditorPrefs.bulletAfterHeading
    @State private var autocorrect = EditorPrefs.autocorrect
    @State private var spellCheck = EditorPrefs.spellCheck
    @AppStorage(AppTab.foldersKey) private var openOnFolders = false

    var body: some View {
        List {
            Section {
                Toggle("Smooth caret animation", isOn: $smoothCaret)
                    .onChange(of: smoothCaret) { _, on in EditorPrefs.smoothCaret = on }
                    .frame(minHeight: 44)
                Toggle("Start with a bullet", isOn: $startWithBullet)
                    .onChange(of: startWithBullet) { _, on in EditorPrefs.startWithBullet = on }
                    .frame(minHeight: 44)
                Toggle("Bullet after a heading", isOn: $bulletAfterHeading)
                    .onChange(of: bulletAfterHeading) { _, on in EditorPrefs.bulletAfterHeading = on }
                    .frame(minHeight: 44)
                Toggle("Autocorrect", isOn: $autocorrect)
                    .onChange(of: autocorrect) { _, on in EditorPrefs.autocorrect = on }
                    .frame(minHeight: 44)
                Toggle("Check spelling", isOn: $spellCheck)
                    .onChange(of: spellCheck) { _, on in EditorPrefs.spellCheck = on }
                    .frame(minHeight: 44)
            } header: { SectionTitle(text: "Editor") } footer: {
                Text("Notes you open next use these.").font(.inter(13))
            }
            .tint(Color(token: Tokens.accent))
            .listRowSeparator(.hidden)
            Section {
                Toggle("Open on folders", isOn: $openOnFolders)
                    .frame(minHeight: 44)
            } header: { SectionTitle(text: "Notes") } footer: {
                Text("The second tab shows your folders first. Every note is one tap away.").font(.inter(13))
            }
            .tint(Color(token: Tokens.accent))
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Writing")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// About (mobile/screens/settings.tsx): the notes, the version, the privacy
/// policy, and this prototype's timings.
private struct AboutPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openURL) private var openURL

    /// `PRIVACY_POLICY_URL` (mobile/legal-urls.ts).
    private static let privacyPolicy = URL(string: "https://github.com/mariomile/Kore/blob/master/docs/privacy.md")!

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Notes", value: "\(store.notes.count)")
                LabeledContent("Version", value: Self.version)
                Button { openURL(Self.privacyPolicy) } label: {
                    HStack(spacing: Tokens.space3) {
                        Text("Privacy Policy").foregroundStyle(Color(token: Tokens.text))
                        Spacer()
                        KoreIcon(name: "ExternalLink", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                NavigationLink("Timings") { PerfSheet(source: store.source, count: store.notes.count) }
            } header: { SectionTitle(text: "About Kore Native") } footer: {
                Text("An experiment: a native iPhone Kore next to the main app.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Appearance

/// Settings, Appearance (mobile/settings-appearance-group.tsx): theme, accent,
/// text size, font, line spacing, corners and the haptics switch. Theme and
/// accent repaint this sheet at once; the pages under it follow on close.
private struct AppearancePage: View {
    @State private var theme = Appearance.theme
    @State private var accent = Appearance.accent
    @State private var textSize = EditorPrefs.textSize
    @State private var font = Appearance.font
    @State private var spacing = Appearance.spacing
    @State private var corners = Appearance.corners
    @State private var haptics = Appearance.haptics
    private let signal = AppearanceSignal.shared

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: Tokens.space2)], spacing: Tokens.space2) {
                    ForEach(ThemeChoice.allCases) { choice in themeChip(choice) }
                }
                .padding(.vertical, Tokens.space1)
            } header: { SectionTitle(text: "Theme") }
            .listRowSeparator(.hidden)
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 0)], spacing: 0) {
                    ForEach(AccentChoice.allCases) { choice in swatch(choice) }
                }
            } header: { SectionTitle(text: "Accent color") }
            .listRowSeparator(.hidden)
            Section {
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    Text("Text size")
                    Picker("Text size", selection: $textSize) {
                        ForEach(EditorPrefs.sizes, id: \.self) { size in
                            Text("Aa").font(.inter(size - 2, .medium)).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: textSize) { _, size in EditorPrefs.textSize = size; signal.apply() }
                }
                .padding(.vertical, Tokens.space2)
                picker("Font", selection: $font, options: FontChoice.allCases) { Appearance.font = $0 }
                picker("Line spacing", selection: $spacing, options: SpacingChoice.allCases) { Appearance.spacing = $0 }
                picker("Corners", selection: $corners, options: CornerChoice.allCases) { Appearance.corners = $0 }
            } header: { SectionTitle(text: "Text and shape") } footer: {
                Text("Notes you open next use the text settings. Corners reach every page when Settings closes.").font(.inter(13))
            }
            .listRowSeparator(.hidden)
            Section {
                Toggle("Haptic feedback", isOn: $haptics)
                    .onChange(of: haptics) { _, on in
                        Appearance.haptics = on
                        signal.apply()
                        Haptics.selection()
                    }
                    .frame(minHeight: 44)
            }
            .tint(Color(token: Tokens.accent))
            .listRowSeparator(.hidden)
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func picker<T: AppearanceChoice>(_ title: String, selection: Binding<T>, options: [T], set: @escaping (T) -> Void) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            Text(title)
            Picker(title, selection: selection) {
                ForEach(options) { option in Text(option.title).tag(option) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: selection.wrappedValue) { _, value in set(value); signal.apply() }
        }
        .padding(.vertical, Tokens.space2)
    }

    private func themeChip(_ choice: ThemeChoice) -> some View {
        let selected = theme == choice
        return Button {
            theme = choice
            Appearance.theme = choice
            signal.apply(repaintSheet: true)
            Haptics.selection()
        } label: {
            HStack(spacing: Tokens.space2) {
                ThemeDot(theme: choice)
                Text(choice.title)
                    .font(.inter(14, selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(Color(token: selected ? Tokens.accentSoftText : Tokens.text))
            .padding(.horizontal, Tokens.space3)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(Capsule().fill(Color(token: selected ? Tokens.accentSoft : Tokens.surfaceHover)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func swatch(_ choice: AccentChoice) -> some View {
        let selected = accent == choice
        return Button {
            accent = choice
            Appearance.accent = choice
            signal.apply(repaintSheet: true)
            Haptics.selection()
        } label: {
            ZStack {
                Circle().fill(Color(uiColor: Palette.swatch(choice)))
                if selected { KoreIcon(name: "Check", size: 18).foregroundStyle(.white) }
            }
            .frame(width: 32, height: 32)
            .overlay(Circle().strokeBorder(Color(token: Tokens.text), lineWidth: selected ? 2 : 0).padding(-4))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A theme's page and ink in a small round chip.
private struct ThemeDot: View {
    let theme: ThemeChoice
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let colors = Palette.preview(theme, traits)
        Circle()
            .fill(Color(uiColor: colors.page))
            .frame(width: 20, height: 20)
            .overlay(Circle().fill(Color(uiColor: colors.ink)).frame(width: 8, height: 8))
            .overlay(Circle().strokeBorder(Color(token: Tokens.textMuted).opacity(0.5), lineWidth: 1))
    }
}
