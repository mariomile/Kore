import EventKit
import SwiftUI

/// The Settings pages, in the Mac sidebar's order and clusters
/// (mobile/settings-home.tsx). Vault has no row: the card above the list is
/// its way in.
enum SettingsPage: Hashable, Identifiable {
    case vault, sync, ai, agents, connected, appearance, writing, about

    var id: Self { self }

    static let clusters: [[SettingsPage]] = [
        [.sync, .ai, .agents, .connected],
        [.appearance, .writing],
        [.about],
    ]

    var title: String {
        switch self {
        case .vault: "Vault"
        case .sync: "Sync"
        case .ai: "AI in Kore"
        case .agents: "Connect Agents"
        case .connected: "Connected apps"
        case .appearance: "Appearance"
        case .writing: "Writing"
        case .about: "About Kore"
        }
    }

    var icon: String {
        switch self {
        case .vault: "Folder"
        case .sync: "Refresh"
        case .ai: "Sparkles"
        case .agents: "Bot"
        case .connected: "Plug"
        case .appearance: "SunDim"
        case .writing: "Pencil"
        case .about: "Info"
        }
    }

    /// One plain sentence under the page title (`SETTINGS_GROUPS`, sections.ts).
    var summary: String {
        switch self {
        case .vault: "The folder your notes live in, and how Kore reads it."
        case .sync: "Keep your notes the same on every device, and get them back if something goes wrong."
        case .ai: "The AI that answers you inside Kore. It changes your notes for you, always one Undo away."
        case .agents: "Give your agents your Kore memory. Notes marked private never leave your devices."
        case .connected: "Bring meetings, highlights and your calendar into your notes."
        case .appearance: "Theme, color, font and how dense Kore feels."
        case .writing: "How the editor behaves, and what Kore does with what you paste and plan."
        case .about: "Version, updates and privacy."
        }
    }
}

/// The top of a Settings page: its one-sentence summary, and on the two AI
/// pages the picture that tells them apart (`settingsGroupHero`).
struct PageIntro: View {
    let page: SettingsPage

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Tokens.space3) {
                Text(page.summary)
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                if page == .ai { AIDirectionHero(intoKore: true) }
                if page == .agents { AIDirectionHero(intoKore: false) }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardPadding, bottom: 0, trailing: Tokens.cardPadding))
        }
        .listRowSeparator(.hidden)
    }
}

/// On AI in Kore the models flow into Kore; on Other AIs Kore flows out to
/// them (`AiDirectionHero`, ai-direction-hero.tsx).
struct AIDirectionHero: View {
    let intoKore: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: Tokens.space3) {
            if intoKore { models; arrow; kore } else { kore; arrow; models }
        }
        .accessibilityHidden(true)
    }

    private func disc(_ content: some View) -> some View {
        ZStack {
            Circle().fill(Color(token: Tokens.surfaceActive))
            content
        }
        .frame(width: 36, height: 36)
        .overlay(Circle().strokeBorder(Color(token: Tokens.surface), lineWidth: 2))
    }

    private var models: some View {
        HStack(spacing: -8) {
            ForEach(["MarkClaude", "MarkOpenAI", "MarkGrok"], id: \.self) { mark in
                disc(Image(mark).resizable().scaledToFit().frame(width: 18, height: 18).foregroundStyle(Color(token: Tokens.text)))
            }
        }
    }

    private var kore: some View {
        disc(Image("MarkKore").resizable().scaledToFit().frame(width: 16, height: 16).colorInvert(if: scheme == .light))
    }

    private var arrow: some View {
        KoreIcon(name: "ArrowRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
    }
}

extension View {
    /// The Kore mark is light on dark: it inverts on a light page.
    @ViewBuilder func colorInvert(if on: Bool) -> some View {
        if on { colorInvert() } else { self }
    }
}

/// What the search field looks through (mobile/settings-search.ts): each
/// section's words, and the page it lives on. Only the sections this app has.
enum SettingsSection: CaseIterable {
    case status, backup, graph, search, agents, memory, appearance, calendar, editor, links, ai, prompts, audio, connectors, about

    var title: String {
        switch self {
        case .status: "Sync status"
        case .backup: "GitHub"
        case .graph: "Vault"
        case .search: "Search"
        case .agents: "Add Kore to"
        case .memory: "What they know about you"
        case .appearance: "Appearance"
        case .calendar: "Calendar"
        case .editor: "Editor"
        case .links: "Links"
        case .ai: "AI in Kore"
        case .prompts: "Prompts"
        case .audio: "Voice memos"
        case .connectors: "Connectors"
        case .about: "About Kore"
        }
    }

    var page: SettingsPage {
        switch self {
        case .status, .backup: .sync
        case .graph, .search: .vault
        case .agents, .memory: .agents
        case .appearance: .appearance
        case .calendar, .connectors: .connected
        case .editor, .links: .writing
        case .ai, .prompts, .audio: .ai
        case .about: .about
        }
    }

    /// The words of `SETTINGS_SEARCH_TERMS` (mobile/settings-search.ts).
    var terms: String {
        switch self {
        case .status: "sync status devices iphone mac space storage nearly full kore cloud pair pairing code scan qr link disconnect github icloud"
        case .backup: "sync backup github repository connect disconnect sign in token delete files anyway"
        case .graph: "vault graph storage device icloud drive this device switch new vault open github delete danger zone trash reload index obsidian compatibility"
        case .search: "search semantic meaning model embeddings reload notes index"
        case .agents: "connect agents other ais claude chatgpt grok instinct cursor codex connect connector mcp add kore link"
        case .memory: "what they know about you memory remember episodes overview sessions loops decisions agents learn profile about you"
        case .appearance: "appearance theme system light ash paper dark graphite ink space midnight codex accent color red orange yellow green teal blue purple pink text size small medium large font sans serif mono spacing compact relaxed corners default round haptic feedback haptics vibration"
        case .calendar: "calendar events access open settings contacts people suggest"
        case .editor: "editor smooth caret animation start bullet bullet after heading typography writing autocorrect spelling folders daily notes folder file name format"
        case .links: "links pasted paste youtube videos x posts twitter other links mention card preview plain look"
        case .ai: "ai in kore who answers provider model how it works instructions system prompt changes notes edit undo api key"
        case .prompts: "prompts ai prompts custom prompt add prompt"
        case .audio: "voice memos audio memo transcription auto format model"
        case .connectors: "integrations connectors connected apps readwise granola highlights meetings import sync daily token key"
        case .about: "about kore notes version privacy policy"
        }
    }

    /// Its controls are shown inside the results, as Tauri's Settings does for
    /// every matching group, not only on its page.
    var showsInline: Bool { true }

    /// What Tauri adds to a section's words: the open vault's name, the
    /// providers, the prompts, the repository, the version (`dynamicLabels`).
    static func matching(_ query: String, labels: [SettingsSection: [String]] = [:]) -> [SettingsSection] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.filter { "\($0.terms) \((labels[$0] ?? []).joined(separator: " "))".lowercased().contains(needle) }
    }

    /// The sections drawn in place. Sync's page is one set of controls for both
    /// of its sections, so it shows once.
    static func inline(_ results: [SettingsSection]) -> [SettingsSection] {
        results.filter { $0.showsInline && !($0 == .backup && results.contains(.status)) }
    }
}

/// Settings: a list of pages with a vault card and a search field, as the
/// Kore iPhone app has it (mobile/settings-home.tsx), each page its own screen.
struct SettingsSheet: View {
    /// A page to open straight away (the sync pill opens Sync).
    var start: SettingsPage?
    /// Pushed onto the Daily stack with a back button, as Tauri's settings
    /// screen, instead of a sheet: `close` pops it.
    var pushed: (() -> Void)?

    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(VaultSession.self) private var session
    @Environment(GitHubSync.self) private var github
    @Environment(\.dismiss) private var dismiss
    @State private var signal = AppearanceSignal.shared
    @State private var path: [SettingsPage] = []
    @State private var query = ""

    private var results: [SettingsSection] { SettingsSection.matching(query, labels: labels) }

    /// The words that change with the vault and the setup (Tauri's `dynamicLabels`).
    private var labels: [SettingsSection: [String]] {
        let ai = AIStore.shared
        return [
            .graph: [store.vault.root.lastPathComponent],
            .ai: ai.providers.map(\.label),
            .prompts: ai.prompts.map(\.label),
            .audio: ai.configuredTranscriptionProviders.map { AICatalog.info($0).label },
            .backup: [github.linkedRepo?.fullName ?? ""],
            .about: [AboutPage.version],
        ]
    }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var cloudValue: String {
        let need = cloud.connected ? SyncRow.need(cloud.status) : github.connected ? SyncRow.need(github.status) : nil
        return SyncRow.value(koreCloud: cloud.connected, github: github.connected, icloud: session.icloud != nil, need: need)
    }

    private func value(_ page: SettingsPage) -> String? {
        switch page {
        case .sync: cloudValue
        case .appearance: Appearance.theme.title
        case .ai: AIStore.shared.defaultProvider?.label
        case .about: AboutPage.version
        default: nil
        }
    }

    private var list: some View {
        Group {
            if searching { List { found } } else { cards }
        }
        .id(signal.sheetRevision)
        .font(.inter(15))
        .koreList()
        // Tauri's rows: 44pt, the vault card close under the search field.
        .environment(\.defaultMinListRowHeight, 44)
        .contentMargins(.top, Tokens.space2, for: .scrollContent)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search settings")
        .navigationDestination(for: SettingsPage.self) { page in
            destination(page).id(signal.sheetRevision)
        }
    }

    var body: some View {
        if let pushed {
            // On the Daily stack, as Tauri. The pages under it follow a theme
            // change once it is popped (TodayScreen).
            // The note's own Back (Tauri #976: one back button everywhere).
            list
                .toolbar(.visible, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
                .toolbar { ToolbarItem(placement: .topBarLeading) { BackHistoryButton() } }
                .environment(\.closeSettings, pushed)
        } else {
            NavigationStack(path: $path) {
                list.toolbar {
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
            .environment(\.closeSettings, { dismiss() })
            .onAppear { if let start, path.isEmpty { path = [start] } }
            .onDisappear { signal.commit() }
        }
    }

    // MARK: Home

    /// Tauri's settings home: the vault card, then the clusters, each a
    /// bordered card of 44pt rows (mobile/screens/settings.tsx).
    private var cards: some View {
        ScrollView {
            VStack(spacing: Tokens.space4) {
                Card {
                    NavigationLink(value: SettingsPage.vault) {
                        HStack(spacing: Tokens.iconGap) {
                            ZStack {
                                Circle().fill(Color(token: Tokens.surfaceActive))
                                KoreIcon(name: "Folder", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                            }
                            .frame(width: Tokens.iconColumn, height: Tokens.iconColumn)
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
                            Spacer(minLength: 0)
                            KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .padding(.horizontal, Tokens.rowPadding)
                        .padding(.vertical, Tokens.space2)
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("vault-card")
                }
                ForEach(SettingsPage.clusters, id: \.first) { cluster in
                    Card {
                        ForEach(cluster) { page in
                            NavigationLink(value: page) {
                                HStack(spacing: Tokens.iconGap) {
                                    KoreIcon(name: page.icon, size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                                        .frame(width: Tokens.iconColumn)
                                    Text(page.title)
                                        .font(.inter(16))
                                        .foregroundStyle(Color(token: Tokens.text))
                                        .lineLimit(1)
                                    Spacer(minLength: Tokens.space2)
                                    if let shown = value(page) {
                                        Text(shown)
                                            .font(.inter(15))
                                            .foregroundStyle(Color(token: Tokens.textMuted))
                                            .lineLimit(1)
                                    }
                                    KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                                }
                                .padding(.horizontal, Tokens.rowPadding)
                                .frame(minHeight: Tokens.rowMinHeight)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(RowPressStyle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(page.title)
                            .accessibilityValue(value(page) ?? "")
                            .accessibilityAddTraits(.isButton)
                        }
                    }
                }
            }
            .padding(.top, Tokens.space2)
        }
        .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
    }

    /// Notes, then where they live (mobile/screens/settings.tsx).
    private var vaultDetail: String {
        [noteCountLabel(store.notes.count), session.entry?.storageLabel].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var found: some View {
        if results.isEmpty {
            Text("No settings found")
                .foregroundStyle(Color(token: Tokens.textMuted))
                .frame(maxWidth: .infinity, minHeight: 120)
                .listRowBackground(Color.clear)
        } else {
            // Sections whose controls are here show them in place (Tauri
            // shows every matching group); the others open their page.
            let opening = results.filter { !$0.showsInline }
            if !opening.isEmpty {
                Section {
                    ForEach(opening, id: \.self) { section in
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
            ForEach(SettingsSection.inline(results), id: \.self) { section in
                switch section {
                case .status, .backup: SyncControls()
                case .graph:
                    VaultStoredGroup()
                    VaultManageGroup()
                case .search: VaultSearchGroup()
                case .agents: AgentsGroup()
                case .memory: MemoryGroup()
                case .appearance: AppearanceControls()
                case .calendar: CalendarGroup(); ContactsGroup()
                case .editor:
                    EditorControls()
                    DailyNotesGroup()
                case .links: LinksControls()
                case .ai: AIGroup(part: .answers)
                case .prompts: AIGroup(part: .prompts)
                case .audio: AIGroup(part: .audio)
                case .connectors: ConnectorsGroup()
                case .about: AboutGroup()
                }
            }
        }
    }

    @ViewBuilder private func destination(_ page: SettingsPage) -> some View {
        switch page {
        case .vault: VaultPage()
        case .sync: SyncPage()
        case .ai: AIPage()
        case .agents: AgentsPage()
        case .connected: ConnectedAppsPage()
        case .appearance: AppearancePage()
        case .writing: WritingPage()
        case .about: AboutPage()
        }
    }
}

// MARK: - Pages

/// Writing: how the note text behaves, and how Notes opens.
private struct WritingPage: View {
    @AppStorage(AppTab.foldersKey) private var openOnFolders = false

    var body: some View {
        List {
            PageIntro(page: .writing)
            EditorControls()
            LinksControls()
            DailyNotesGroup()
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

/// The Editor toggles, on the Writing page and inline in Settings search.
private struct EditorControls: View {
    @State private var smoothCaret = EditorPrefs.smoothCaret
    @State private var startWithBullet = EditorPrefs.startWithBullet
    @State private var bulletAfterHeading = EditorPrefs.bulletAfterHeading
    @State private var autocorrect = EditorPrefs.autocorrect
    @State private var spellCheck = EditorPrefs.spellCheck

    var body: some View {
        Group {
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
        }
    }
}

/// How a pasted link reads, on the Writing page and inline in Settings search.
private struct LinksControls: View {
    @AppStorage("links.youtube") private var youtubeLook = LinkLook.preview.rawValue
    @AppStorage("links.x") private var xLook = LinkLook.preview.rawValue
    @AppStorage("links.other") private var otherLook = LinkLook.card.rawValue

    var body: some View {
        Group {
            Section {
                linkPicker("YouTube videos", selection: $youtubeLook)
                linkPicker("X posts", selection: $xLook)
                linkPicker("Other links", selection: $otherLook)
            } header: { SectionTitle(text: "Links") } footer: {
                Text("How a link you paste on its own line reads. Hold any link to change it.").font(.inter(13))
            }
            .tint(Color(token: Tokens.accent))
            .listRowSeparator(.hidden)
        }
    }
}

/// About (mobile/screens/settings.tsx): the notes, the version, the privacy
/// policy, and this prototype's timings.
struct AboutPage: View {
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        List {
            PageIntro(page: .about)
            AboutGroup()
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("About Kore")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The notes, version, privacy policy and timings (the `about` search section).
struct AboutGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var showWhatsNew = false

    /// `PRIVACY_POLICY_URL` (mobile/legal-urls.ts).
    private static let privacyPolicy = URL(string: "https://github.com/mariomile/Kore/blob/master/docs/privacy.md")!

    var body: some View {
        Section {
            LabeledContent("Notes", value: "\(store.notes.count)")
            LabeledContent("Version", value: AboutPage.version)
            Button { openURL(Self.privacyPolicy) } label: {
                HStack(spacing: Tokens.space3) {
                    Text("Privacy Policy").foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                    KoreIcon(name: "ExternalLink", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            Button { showWhatsNew = true } label: {
                HStack(spacing: Tokens.space3) {
                    Text("What's new").foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                    KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings-whats-new")
            NavigationLink("Timings") { PerfSheet(source: store.source, count: store.notes.count) }
        } header: { SectionTitle(text: "About Kore Native") } footer: {
            Text("An experiment: a native iPhone Kore next to the main app.").font(.inter(13))
        }
        .listRowSeparator(.hidden)
        .sheet(isPresented: $showWhatsNew) { WhatsNewView() }
    }
}

// MARK: - Appearance

/// Settings, Appearance (mobile/settings-appearance-group.tsx): theme, accent,
/// text size, font, line spacing, corners and the haptics switch. Theme and
/// accent repaint this sheet at once; the pages under it follow on close.
private struct AppearancePage: View {
    var body: some View {
        List {
            PageIntro(page: .appearance)
            AppearanceControls()
        }
        .font(.inter(15))
        .koreList()
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Appearance's sections, on their page and inline in Settings search.
private struct AppearanceControls: View {
    @State private var theme = Appearance.theme
    @State private var accent = Appearance.accent
    @State private var textSize = EditorPrefs.textSize
    @State private var font = Appearance.font
    @State private var spacing = Appearance.spacing
    @State private var corners = Appearance.corners
    @State private var haptics = Appearance.haptics
    private let signal = AppearanceSignal.shared

    var body: some View {
        Group {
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
                        ForEach(EditorPrefs.choices, id: \.size) { choice in
                            Text(choice.title).tag(choice.size)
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
                Text("Notes you open next use the text settings. Note text also follows the iPhone's text size (Settings, Display & Brightness). Corners reach every page when Settings closes.").font(.inter(13))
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

// MARK: - Daily notes

/// Settings, Writing, Daily notes (mobile/settings-daily-notes-group.tsx): the
/// vault's daily folder and file name as Kore found them, and a sheet to
/// change both. The choice lives in the vault's `.kore.json`, so every device
/// and the Mac open the same note for today.
private struct DailyNotesGroup: View {
    @Environment(VaultStore.self) private var store
    @State private var editing = false

    var body: some View {
        let layout = store.daily
        Section {
            Button { editing = true } label: { row("Folder", layout.folder.isEmpty ? "Vault root" : layout.folder) }
                .accessibilityIdentifier("daily-folder")
            Button { editing = true } label: { row("File name", layout.format) }
                .accessibilityIdentifier("daily-format")
        } header: { SectionTitle(text: "Daily notes") } footer: {
            Text("\(layout.source.label). Today: \(layout.path(for: Date()))").font(.inter(13))
        }
        .listRowSeparator(.hidden)
        .sheet(isPresented: $editing) { DailyNotesSheet() }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(spacing: Tokens.space3) {
            Text(title).foregroundStyle(Color(token: Tokens.text))
            Spacer(minLength: Tokens.space3)
            Text(value).font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1).truncationMode(.middle)
            KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

private struct DailyNotesSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var format = ""
    @State private var failure: String?

    private var problem: String? { DailyLayout.problem(folder: folder, format: format) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Vault root", text: $folder)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("daily-folder-field")
                } header: { SectionTitle(text: "Folder") }
                Section {
                    TextField("YYYY-MM-DD", text: $format)
                        .font(.system(size: 15, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("daily-format-field")
                } header: { SectionTitle(text: "File name") } footer: {
                    Text("YYYY, MM, DD, MMMM, dddd and the rest of Obsidian’s date tokens. A / makes a subfolder.").font(.inter(13))
                }
                if let message = problem ?? failure {
                    Section { Text(message).font(.inter(14)).foregroundStyle(Color(token: Tokens.warning)) }
                }
                if store.daily.source == .custom {
                    Section {
                        Button("Use what Kore finds") { apply(nil) }
                    }
                }
            }
            .font(.inter(15))
            .koreList()
            .navigationTitle("Daily notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { apply(folder) }.disabled(problem != nil).accessibilityIdentifier("daily-save")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { folder = store.daily.folder; format = store.daily.format }
    }

    private func apply(_ chosen: String?) {
        do {
            try DailyLayout.save(folder: chosen, format: format, root: store.vault.root)
            store.reloadDaily()
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// One site's default look for a pasted link: a menu of the four looks.
private func linkPicker(_ title: String, selection: Binding<String>) -> some View {
    Picker(title, selection: selection) {
        ForEach(LinkLook.allCases, id: \.rawValue) { look in Text(look.title).tag(look.rawValue) }
    }
    .pickerStyle(.menu)
    .frame(minHeight: 44)
}
