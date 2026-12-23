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

extension View {
    /// The Collection page header (spec 7.2): the glass back stays, the one-line
    /// title sits on the left, not centred.
    /// `withBack`: the page hides the system back, and Kore's history back
    /// goes first, in the same toolbar, so the title always follows it.
    func koreCollectionTitle(_ title: String, withBack: Bool = false) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(withBack)
            .toolbar {
                if withBack {
                    ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
                }
                // Left, beside the glass back (spec 7.2), not the system's centred title.
                ToolbarItem(placement: .topBarLeading) {
                    Text(title)
                        .font(.kore(.headline))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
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
                    .font(.kore(.secondary))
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
    case status, backup, graph, convert, search, agents, memory, appearance, calendar, editor, dateTime, dailyNotes, templates, tasks, links, ai, prompts, automations, audio, connectors, about

    var title: String {
        switch self {
        case .status: "Sync status"
        case .backup: "GitHub"
        case .graph: "Vault"
        case .convert: "Convert to Kore layout"
        case .search: "Search"
        case .agents: "Add Kore to"
        case .memory: "What they know about you"
        case .appearance: "Appearance"
        case .calendar: "Calendar"
        case .editor: "Editor"
        case .dateTime: "Date & time"
        case .dailyNotes: "Daily notes"
        case .templates: "Note templates"
        case .tasks: "Tasks"
        case .links: "Links"
        case .ai: "AI in Kore"
        case .prompts: "Prompts"
        case .automations: "Automations"
        case .audio: "Voice memos"
        case .connectors: "Connectors"
        case .about: "About Kore"
        }
    }

    var page: SettingsPage {
        switch self {
        case .status, .backup: .sync
        case .graph, .convert, .search: .vault
        case .agents, .memory: .agents
        case .appearance: .appearance
        case .calendar, .connectors: .connected
        case .editor, .dateTime, .dailyNotes, .templates, .tasks, .links: .writing
        case .ai, .prompts, .automations, .audio: .ai
        case .about: .about
        }
    }

    /// The words of `SETTINGS_SEARCH_TERMS` (mobile/settings-search.ts).
    var terms: String {
        switch self {
        case .status: "sync status devices iphone mac space storage nearly full kore cloud pair pairing code scan qr link disconnect github icloud"
        case .backup: "sync backup github repository connect disconnect sign in token delete files anyway"
        case .graph: "vault graph storage device icloud drive this device switch new vault open github delete danger zone trash reload index obsidian compatibility"
        case .convert: "convert kore layout obsidian import preview daily notes attachments templates folders move copy dry run"
        case .search: "search semantic meaning model embeddings reload notes index"
        case .agents: "connect agents other ais claude chatgpt grok instinct cursor codex connect connector mcp add kore link"
        case .memory: "what they know about you memory remember episodes overview sessions loops decisions agents learn profile about you"
        case .appearance: "appearance theme system light ash paper dark graphite ink space midnight codex accent color red orange yellow green teal blue purple pink text size small medium large font sans serif mono spacing compact relaxed corners default round haptic feedback haptics vibration"
        case .calendar: "calendar events access open settings contacts people suggest"
        case .editor: "editor smooth caret animation start bullet bullet after heading typography writing autocorrect spelling folders"
        case .dateTime: "date time format date format start week on monday sunday saturday first day of the week calendar time format 12-hour 24-hour"
        case .dailyNotes: "daily notes daily folder file name format today note"
        case .templates: "note templates template insert new template rename delete templates folder markdown"
        case .tasks: "tasks due task reminders notification notifications daily summary overdue timed"
        case .links: "links pasted paste youtube videos x posts twitter other links mention card preview plain look"
        case .ai: "ai in kore default model effort shown in the chat menu who answers provider how it works instructions system prompt changes notes edit undo api key"
        case .prompts: "prompts ai prompts custom prompt add prompt"
        case .automations: "automations scheduled runs agent routines schedule daily weekly memory curator weekly review gate script"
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
    /// An update whose notes aren't read: its row leads the list.
    @State private var unread = UnreadUpdate.shared
    @State private var path: [SettingsPage] = []
    @State private var query = ""
    @State private var searchShown = false

    /// Convert to Kore layout only exists for a vault with Obsidian settings
    /// (use-visible-settings-sections.ts).
    private var results: [SettingsSection] {
        SettingsSection.matching(query, labels: labels).filter { $0 != .convert || store.vault.isObsidian }
    }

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
        case .ai: ChatSettings.model.short
        case .about: AboutPage.version
        default: nil
        }
    }

    private var list: some View {
        Group {
            if searching { List { found } } else { cards }
        }
        .id(signal.sheetRevision)
        .font(.kore(.row))
        .koreList()
        .environment(\.defaultMinListRowHeight, KoreLayout.rowSingle)
        .contentMargins(.top, Tokens.space2, for: .scrollContent)
        .koreCollectionTitle("Settings")
        // Search is a header button (spec 7.2); it opens the system field.
        .searchable(text: $query, isPresented: $searchShown, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search settings")
        .navigationDestination(for: SettingsPage.self) { page in
            destination(page).id(signal.sheetRevision).pageSurface()
        }
    }

    private var searchButton: some View {
        Button { searchShown = true } label: { Label("Search settings", image: "Search") }
            .accessibilityIdentifier("settings-search")
    }

    var body: some View {
        if let pushed {
            // On the Daily stack, as Tauri. The pages under it follow a theme
            // change once it is popped (TodayScreen).
            // The note's own Back (Tauri #976: one back button everywhere).
            list
                .toolbar(.visible, for: .navigationBar)
                .navigationBarBackButtonHidden(true)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { BackHistoryButton() }
                    ToolbarItem(placement: .topBarTrailing) { searchButton }
                }
                .environment(\.closeSettings, pushed)
        } else {
            NavigationStack(path: $path) {
                list.toolbar {
                    ToolbarItem(placement: .topBarTrailing) { searchButton }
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
        PageScroll {
            VStack(spacing: Tokens.space4) {
                if let since = unread.since {
                    // The update not read yet comes first, where the dot led.
                    KoreCard {
                        SheetRow {
                            KoreRow(glyph: "Sparkles", title: "Kore updated to \(WhatsNew.version)", subtitle: "See what's new",
                                    glyphTint: Tokens.accent, trailingView: AnyView(UnreadDot()))
                                .padding(.horizontal, Tokens.rowPadding)
                        } sheet: { WhatsNewView(since: since) }
                        .buttonStyle(KorePressStyle())
                        .accessibilityIdentifier("settings-unread-update")
                    }
                    .padding(.horizontal, KoreLayout.margin)
                    .transition(.opacity)
                }
                KoreCard {
                    NavigationLink(value: SettingsPage.vault) {
                        KoreRow(glyph: "Folder", title: store.vault.root.lastPathComponent, subtitle: vaultDetail, accessory: .chevron)
                            .padding(.horizontal, Tokens.rowPadding)
                    }
                    .buttonStyle(KorePressStyle())
                    .accessibilityIdentifier("vault-card")
                }
                .padding(.horizontal, KoreLayout.margin)
                ForEach(SettingsPage.clusters, id: \.first) { cluster in
                    KoreCard {
                        ForEach(cluster) { page in
                            NavigationLink(value: page) {
                                KoreRow(glyph: page.icon, title: page.title, accessory: value(page).map { .valueChevron($0) } ?? .chevron)
                                    .padding(.horizontal, Tokens.rowPadding)
                            }
                            .buttonStyle(KorePressStyle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(page.title)
                            .accessibilityValue(value(page) ?? "")
                            .accessibilityAddTraits(.isButton)
                        }
                    }
                    .padding(.horizontal, KoreLayout.margin)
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
                            .frame(minHeight: KoreLayout.rowSingle)
                        }
                    }
                }
                .listRowSeparator(.hidden)
            }
            ForEach(SettingsSection.inline(results), id: \.self) { section in
                switch section {
                case .status, .backup: hosted { SyncControls() }
                case .graph:
                    hosted {
                        VaultStoredGroup()
                        VaultManageGroup(withConvert: false)
                    }
                case .convert: hosted { ConvertControls() }
                case .search: hosted { VaultSearchGroup() }
                case .agents: hosted { AgentsGroup() }
                case .memory: hosted { MemoryGroup() }
                case .appearance: hosted { AppearanceControls() }
                case .calendar: hosted { CalendarGroup(); ContactsGroup() }
                case .editor: hosted { EditorControls() }
                case .dateTime: hosted { DateTimeControls() }
                case .dailyNotes: hosted { DailyNotesGroup() }
                case .templates: hosted { TemplatesControls() }
                case .tasks: hosted { TasksControls() }
                case .links: hosted { LinksControls() }
                // The AI groups keep their list sections (the personalities swipe).
                case .ai: AIGroup(part: .answers)
                case .prompts: AIGroup(part: .prompts)
                case .automations: AIGroup(part: .automations)
                case .audio: AIGroup(part: .audio)
                case .connectors: hosted { ConnectorsGroup() }
                case .about: hosted { AboutGroup() }
                }
            }
        }
    }

    /// A page group drawn in a search list: a clear row on the card margin, so
    /// the group looks as it does on its own page.
    private func hosted<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .padding(.bottom, Tokens.space6)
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
        KorePage(intro: SettingsPage.writing.summary) {
            EditorControls()
            DateTimeControls()
            DailyNotesGroup()
            TemplatesControls()
            TasksControls()
            LinksControls()
            KoreSection(label: "Notes", footer: "The second tab shows your folders first. Every note is one tap away.") {
                KoreToggleRow(title: "Open on folders", isOn: $openOnFolders)
            }
        }
        .koreCollectionTitle("Writing")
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
        KoreSection(label: "Editor", footer: "Notes you open next use these.") {
            KoreToggleRow(title: "Smooth caret animation", isOn: $smoothCaret)
                .onChange(of: smoothCaret) { _, on in EditorPrefs.smoothCaret = on }
            KoreToggleRow(title: "Start with a bullet", isOn: $startWithBullet)
                .onChange(of: startWithBullet) { _, on in EditorPrefs.startWithBullet = on }
            KoreToggleRow(title: "Bullet after a heading", isOn: $bulletAfterHeading)
                .onChange(of: bulletAfterHeading) { _, on in EditorPrefs.bulletAfterHeading = on }
            KoreToggleRow(title: "Autocorrect", isOn: $autocorrect)
                .onChange(of: autocorrect) { _, on in EditorPrefs.autocorrect = on }
            KoreToggleRow(title: "Check spelling", isOn: $spellCheck)
                .onChange(of: spellCheck) { _, on in EditorPrefs.spellCheck = on }
        }
    }
}

/// How a pasted link reads, on the Writing page and inline in Settings search.
private struct LinksControls: View {
    @AppStorage("links.youtube") private var youtubeLook = LinkLook.preview.rawValue
    @AppStorage("links.x") private var xLook = LinkLook.preview.rawValue
    @AppStorage("links.other") private var otherLook = LinkLook.card.rawValue

    private static let looks = LinkLook.allCases.map { (value: $0.rawValue, title: $0.title) }

    var body: some View {
        KoreSection(label: "Links", footer: "How a link you paste on its own line reads. Hold any link to change it.") {
            KoreMenuRow(title: "YouTube videos", options: Self.looks, selection: $youtubeLook)
            KoreMenuRow(title: "X posts", options: Self.looks, selection: $xLook)
            KoreMenuRow(title: "Other links", options: Self.looks, selection: $otherLook)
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
        KorePage(intro: SettingsPage.about.summary) {
            AboutGroup()
        }
        .koreCollectionTitle("About Kore")
    }
}

/// The notes, version, privacy policy and timings (the `about` search section).
struct AboutGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openURL) private var openURL

    /// `PRIVACY_POLICY_URL` (mobile/legal-urls.ts).
    private static let privacyPolicy = URL(string: "https://github.com/mariomile/Kore/blob/master/docs/privacy.md")!

    var body: some View {
        KoreSection(label: "About Kore Native", footer: "An experiment: a native iPhone Kore next to the main app.") {
            KoreValueRow(title: "Notes", value: "\(store.notes.count)")
            KoreValueRow(title: "Version", value: AboutPage.version)
            KoreButtonRow(row: KoreRow(title: "Privacy Policy", trailingView: AnyView(
                KoreIcon(name: "ExternalLink", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
            ))) { openURL(Self.privacyPolicy) }
            SheetRow {
                KoreRow(title: "What's new", accessory: .chevron).padding(.horizontal, Tokens.rowPadding)
            } sheet: { WhatsNewView() }
            .buttonStyle(KorePressStyle())
            .accessibilityIdentifier("settings-whats-new")
            KoreLinkRow(row: KoreRow(title: "Timings", accessory: .chevron)) { PerfSheet(count: store.notes.count) }
        }
    }
}

// MARK: - Appearance

/// Settings, Appearance (mobile/settings-appearance-group.tsx): theme, accent,
/// text size, font, line spacing, corners and the haptics switch. Theme and
/// accent repaint this sheet at once; the pages under it follow on close.
private struct AppearancePage: View {
    var body: some View {
        KorePage(intro: SettingsPage.appearance.summary) {
            AppearanceControls()
        }
        .koreCollectionTitle("Appearance")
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
            KoreSection(label: "Theme") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: KoreLayout.target * 2 + Tokens.space3), spacing: Tokens.space2)], spacing: Tokens.space2) {
                    ForEach(ThemeChoice.allCases) { choice in themeChip(choice) }
                }
                .padding(.horizontal, Tokens.rowPadding)
                .padding(.vertical, Tokens.space1)
            }
            KoreSection(label: "Accent color") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: KoreLayout.target), spacing: 0)], spacing: 0) {
                    ForEach(AccentChoice.allCases) { choice in swatch(choice) }
                }
                .padding(.horizontal, Tokens.rowPadding)
            }
            KoreSection(label: "Text and shape", footer: "Notes you open next use the text settings. Note text also follows the iPhone's text size (Settings, Display & Brightness). Corners reach every page when Settings closes.") {
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    Text("Text size").font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                    KoreSegmented(
                        options: EditorPrefs.choices.map { .init(value: $0.size, title: $0.title, label: $0.title) },
                        selection: $textSize, fullWidth: true
                    )
                    .onChange(of: textSize) { _, size in EditorPrefs.textSize = size; signal.apply() }
                }
                .padding(.horizontal, Tokens.rowPadding)
                .padding(.vertical, Tokens.space2)
                picker("Font", selection: $font, options: FontChoice.allCases) { Appearance.font = $0 }
                picker("Line spacing", selection: $spacing, options: SpacingChoice.allCases) { Appearance.spacing = $0 }
                picker("Corners", selection: $corners, options: CornerChoice.allCases) { Appearance.corners = $0 }
            }
            KoreSection {
                KoreToggleRow(title: "Haptic feedback", isOn: $haptics)
                    .onChange(of: haptics) { _, on in
                        Appearance.haptics = on
                        signal.apply()
                        Haptics.selection()
                    }
            }
        }
    }

    private func picker<T: AppearanceChoice>(_ title: String, selection: Binding<T>, options: [T], set: @escaping (T) -> Void) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
            KoreSegmented(
                options: options.map { .init(value: $0, title: $0.title, label: $0.title) },
                selection: selection, fullWidth: true
            )
            .onChange(of: selection.wrappedValue) { _, value in set(value); signal.apply() }
        }
        .padding(.horizontal, Tokens.rowPadding)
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
                    .font(.kore(.control, selected ? .medium : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            // An active chip (spec 4): accentSoft with its ink.
            .foregroundStyle(Color(token: selected ? Tokens.accentSoftText : Tokens.text))
            .padding(.horizontal, Tokens.space2)
            .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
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
    var body: some View {
        let layout = store.daily
        KoreSection(label: "Daily notes", footer: "\(layout.source.label). Today: \(layout.path(for: Date()))") {
            SheetRow { row("Folder", layout.folder.isEmpty ? "Vault root" : layout.folder) } sheet: { DailyNotesSheet() }
                .buttonStyle(KorePressStyle())
                .accessibilityIdentifier("daily-folder")
            SheetRow { row("File name", layout.format) } sheet: { DailyNotesSheet() }
                .buttonStyle(KorePressStyle())
                .accessibilityIdentifier("daily-format")
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        KoreRow(title: title, accessory: .valueChevron(value)).padding(.horizontal, Tokens.rowPadding)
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
                        .font(.system(.subheadline, design: .monospaced))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("daily-format-field")
                } header: { SectionTitle(text: "File name") } footer: {
                    Text("YYYY, MM, DD, MMMM, dddd and the rest of Obsidian’s date tokens. A / makes a subfolder.").font(.kore(.secondary))
                }
                if let message = problem ?? failure {
                    Section { Text(message).font(.kore(.control)).foregroundStyle(Color(token: Tokens.warning)) }
                }
                if store.daily.source == .custom {
                    Section {
                        Button("Use what Kore finds") { apply(nil) }
                    }
                }
            }
            .font(.kore(.row))
            .koreList()
            .navigationTitle("Daily notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { apply(folder) } label: { Label("Save", image: "Check") }
                        .tint(Color(token: Tokens.accent))
                        .disabled(problem != nil).accessibilityIdentifier("daily-save")
                }
            }
        }
        .presentationDragIndicator(.visible)
        .koreFittedDetent(460)
        .onAppear { folder = store.daily.folder; format = store.daily.format }
    }

    private func apply(_ chosen: String?) {
        do {
            try DailyLayout.save(folder: chosen, format: format, root: store.vault.root)
            store.reloadDaily()
            Task { [store] in await store.load() }
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: - Page parts

/// A KoreRow that runs an action: the row press, its content on the 32 column.
struct KoreButtonRow: View {
    let row: KoreRow
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) { row.padding(.horizontal, Tokens.rowPadding) }
            .buttonStyle(KorePressStyle())
    }
}

/// A read-only row: a title and its value on the trailing edge.
struct KoreValueRow: View {
    let title: String
    let value: String

    var body: some View {
        KoreRow(title: title, accessory: .value(value))
            .padding(.horizontal, Tokens.rowPadding)
            .accessibilityElement(children: .combine)
    }
}

/// A choice from a few: a row with the chosen value and a chevron down, the
/// options in a system menu.
struct KoreMenuRow<Value: Hashable>: View {
    var glyph: String? = nil
    let title: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    private var current: String { options.first { $0.value == selection }?.title ?? "" }

    var body: some View {
        KoreRow(glyph: glyph, title: title, trailingView: AnyView(
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
                }
            } label: {
                HStack(spacing: Tokens.space1) {
                    Text(current).font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
                    KoreIcon(name: "ChevronDown", size: 14).foregroundStyle(Color(token: Tokens.textMuted))
                }
                .frame(minHeight: KoreLayout.target)
                .contentShape(Rectangle())
            }
        ))
        .padding(.horizontal, Tokens.rowPadding)
    }
}

/// A KoreSection whose footer is a view (a second line, an error, something a
/// test reads by identifier), and which can go without the card (a row of tiles).
struct KoreFootedSection<Content: View, Footer: View>: View {
    var label: String? = nil
    var card = true
    @ViewBuilder var content: () -> Content
    private let footer: Footer?

    init(label: String? = nil, card: Bool = true, @ViewBuilder content: @escaping () -> Content, @ViewBuilder footer: () -> Footer) {
        self.label = label
        self.card = card
        self.content = content
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if card {
                KoreSection(label: label, content: content)
            } else {
                if let label { SectionLabel(text: label).padding(.horizontal, KoreLayout.cardContent) }
                content()
            }
            if let footer {
                footer
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .padding(.horizontal, KoreLayout.cardContent)
            }
        }
    }
}

extension KoreFootedSection where Footer == EmptyView {
    init(label: String? = nil, card: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.card = card
        self.content = content
        self.footer = nil
    }
}
