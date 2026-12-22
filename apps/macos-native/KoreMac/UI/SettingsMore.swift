import AppKit
import Contacts
import EventKit
import SwiftUI

// MARK: Connected apps

/// Settings > Connected apps (Tauri's integrations section): one card per
/// source, two to a row, each with its logo, what it brings and whether it
/// is on. A card opens its own settings in place, with a way back.
struct ConnectedAppsSettings: View {
    enum Card: Hashable { case connector(ConnectorID), readwise, x, calendar }

    @Environment(MacSession.self) private var session
    @State private var open: Card?
    private let sync = ConnectorSync.shared
    private let calendar = MacDayEvents.shared
    @AppStorage(ContactSuggestions.key) private var contactsOn = false
    @State private var x = XBookmarksModel()
    @State private var readwise = ReadwiseCloudModel()
    @State private var granola = GranolaCloudModel()

    /// A device connector whose source Kore Cloud answers for (Granola):
    /// its card and detail are Kore Cloud's.
    private func onCloud(_ id: ConnectorID) -> Bool { id == .granola && granola.answered }

    var body: some View {
        if let open {
            VStack(alignment: .leading, spacing: MacTokens.space4) {
                SettingsButton(title: "Connected apps", icon: "ChevronLeft", kind: .link) {
                    withAnimation(MacTokens.smooth) { self.open = nil }
                }
                switch open {
                case .connector(let id):
                    if onCloud(id) { GranolaCloudDetail(model: granola) } else { ConnectorDetail(id: id) }
                case .readwise: ReadwiseCloudDetail(model: readwise)
                case .x: XBookmarksDetail(model: x)
                case .calendar: CalendarDetail()
                }
            }
            .transition(.opacity)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: MacTokens.space3), GridItem(.flexible(), spacing: MacTokens.space3)],
                      alignment: .leading, spacing: MacTokens.space3) {
                ForEach(ConnectorDef.all, id: \.id) { def in
                    AppCard(logo: Image(def.logo), title: def.label, detail: def.detail,
                            status: onCloud(def.id) ? cloudCardStatus(granola) : status(def.id)) { show(.connector(def.id)) }
                        .accessibilityIdentifier("settings.app.\(def.id.rawValue)")
                }
                AppCard(logo: Image("LogoReadwise"), title: "Readwise", detail: "Highlights from books, articles and podcasts, one note per source.",
                        status: cloudCardStatus(readwise)) { show(.readwise) }
                    .accessibilityIdentifier("settings.app.readwise")
                AppCard(logo: Image("LogoX"), title: "X", detail: "Every post you bookmark on X, as a note in Input/X.",
                        status: cloudCardStatus(x, connected: x.status?.username.map { "@" + $0 } ?? "Connected")) { show(.x) }
                    .accessibilityIdentifier("settings.app.x")
                AppCard(logo: nil, title: "Calendar & contacts", detail: "Your Mac’s contacts and calendars, read where they live.",
                        status: calendar.status == .fullAccess || contactsOn ? "On" : "Off") { show(.calendar) }
            }
            .transition(.opacity)
            // Each on its own, so one that is slow to answer never holds the others.
            .task { await readwise.refresh() }
            .task { await x.refresh() }
            .task { await granola.refresh() }
        }
    }

    private func show(_ card: Card) { withAnimation(MacTokens.smooth) { open = card } }

    private func status(_ id: ConnectorID) -> String {
        guard sync.connected.contains(id) else { return "Not connected" }
        if sync.running.contains(id) { return "Syncing…" }
        if !sync.current(id).enabled { return "Paused" }
        if let at = sync.current(id).lastSyncedAt { return "Synced \(RelativeDay.recency(at))" }
        return "Connected"
    }

    private struct AppCard: View {
        let logo: Image?
        let title: String
        let detail: String
        let status: String
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if let logo { logo.resizable().scaledToFit() } else {
                            KoreIcon(name: "CalendarDays", size: 20).foregroundStyle(MacTokens.text)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MacTokens.surfaceApp))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.bottom, MacTokens.space3)
                    Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text(detail).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                        .lineLimit(2, reservesSpace: true)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    HStack {
                        Text(status).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                        Spacer()
                        KoreIcon(name: "ChevronRight", size: 14).foregroundStyle(MacTokens.textMuted)
                            .offset(x: hovering ? 2 : 0)
                    }
                    .padding(.top, MacTokens.space4)
                }
                .padding(MacTokens.space4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovering ? MacTokens.surfaceHover : MacTokens.surface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.2), lineWidth: 1).allowsHitTesting(false))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.korePlain)
            .onPointer { on in withAnimation(MacTokens.fade) { hovering = on } }
        }
    }
}

/// One source: its key while it is not connected; once it is, the switch,
/// where its notes go, when it last ran, Sync now and Disconnect.
private struct ConnectorDetail: View {
    let id: ConnectorID
    @Environment(MacSession.self) private var session
    @State private var token = ""
    @State private var importPast = false
    @State private var busy = false
    @State private var problem: String?
    private let sync = ConnectorSync.shared

    private var def: ConnectorDef { ConnectorDef.of(id) }

    var body: some View {
        SettingsSection(def.label) {
            if sync.connected.contains(id) { connected } else { connect }
        }
    }

    @ViewBuilder private var connect: some View {
        SettingsField(def.tokenLabel, def.tokenHint ?? def.detail) {
            HStack(spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Paste your \(def.tokenNoun)", text: $token, mono: true, width: 300, secure: true)
                SettingsButton(title: "Get \(def.tokenNoun)", icon: "ExternalLink", kind: .link) { NSWorkspace.shared.open(def.tokenURL) }
            }
        }
        SettingsSwitch("Import past items", "Off brings in only what is new from now, so notes another app already wrote stay single.", isOn: $importPast)
        HStack(spacing: MacTokens.space2) {
            SettingsButton(title: busy ? "Connecting…" : "Connect", kind: .primary,
                           disabled: busy || token.trimmingCharacters(in: .whitespaces).isEmpty || session.store == nil) { join() }
            if let problem {
                Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
            }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var connected: some View {
        SettingsSwitch("Sync", "Checks for new items every few minutes while Kore Native is open.", isOn: Binding(
            get: { sync.current(id).enabled },
            set: { on in sync.update(id) { $0.enabled = on } }))
        LabeledRow("Folder", "Where its notes land, one Markdown file per item.") {
            Text(sync.current(id).folder ?? def.defaultFolder).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.textSecondary)
        }
        LabeledRow("Last run", outcome) {
            HStack(spacing: MacTokens.space2) {
                SettingsButton(title: sync.running.contains(id) ? "Syncing…" : "Sync now", icon: "Refresh",
                               disabled: sync.running.contains(id) || session.koreAppRunning) { sync.syncNow(id) }
                SettingsButton(title: "Disconnect", kind: .danger) { sync.disconnect(id) }
            }
        }
        if session.koreAppRunning {
            SettingsNote("Kore is open and brings \(def.label) in itself, so this app waits.")
        }
    }

    private var outcome: String {
        switch sync.outcome[id] {
        case .failed(let why): return "Failed: \(why)"
        case .synced(let created, let updated):
            let at = sync.current(id).lastSyncedAt.map { " · \(RelativeDay.recency($0))" } ?? ""
            return created + updated == 0 ? "Up to date\(at)" : "\(created) new, \(updated) updated\(at)"
        case nil:
            return sync.current(id).lastSyncedAt.map { "Synced \(RelativeDay.recency($0))" } ?? "Not run yet"
        }
    }

    private func join() {
        if let store = session.store, sync.connected.isEmpty { sync.attach(store) }
        busy = true
        problem = nil
        Task {
            do {
                try await sync.connect(id, token: token, importPast: importPast)
                token = ""
            } catch {
                problem = error.localizedDescription
            }
            busy = false
        }
    }
}

/// X bookmarks, which Kore Cloud brings in every 15 minutes: the Client ID
/// of the user's X developer app and the callback URL to give it, then, once
/// X said yes in the browser, who, how many posts, the last run, Sync now
/// and Disconnect.
private struct XBookmarksDetail: View {
    let model: XBookmarksModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var clientId = ""
    @State private var copied = false

    var body: some View {
        CloudSyncDetail(title: "X", model: model, reads: "your bookmarks are read there", feature: "X bookmarks",
                        footer: "Removing a bookmark on X leaves its note as it is. Disconnect keeps the notes in Input/X.") {
            connect
        } summary: {
            let status = model.status ?? .off
            LabeledRow(status.username.map { "@" + $0 } ?? "X account", status.savedLine ?? "No posts saved yet") {
                SettingsPill(text: "Connected")
            }
        } settings: {
            ConnectorShapeSettings(model: model, id: "x")
        }
        // Back from X's page in the browser: the sign-in may be done.
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.refresh() } } }
    }

    /// X lends its API only to an app of the user's own: four steps, once.
    @ViewBuilder private var connect: some View {
        LabeledRow("1. Create an app on X’s developer portal", "developer.x.com, signed in with your X account.") {
            SettingsButton(title: "Developer portal", icon: "ExternalLink", kind: .link) { NSWorkspace.shared.open(XBookmarks.developerPortal) }
        }
        if let callback = model.callbackURL {
            LabeledRow("2. Make it a Native App and add this callback URL",
                       "User authentication settings: type Native App (a public client), read permission, and this address.") {
                HStack(spacing: MacTokens.space2) {
                    Text(callback).font(.system(size: 12, design: .monospaced)).foregroundStyle(MacTokens.textSecondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).frame(maxWidth: 220)
                    SettingsButton(title: copied ? "Copied" : "Copy", icon: copied ? "Check" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(callback, forType: .string)
                        copied = true
                    }
                }
            }
        }
        LabeledRow("3. Add credits and set a spending cap", "X charges for each post it reads. A cap keeps the bill where you want it.") { EmptyView() }
        SettingsField("4. Paste the app’s Client ID", "Keys and tokens, OAuth 2.0 Client ID. Then X asks you once, in your browser, to allow Kore.") {
            SettingsTextField(placeholder: "Paste the Client ID", text: $clientId, mono: true, width: 300)
        }
        SettingsButton(title: model.busy ? "Opening X…" : "Connect X", kind: .primary,
                       disabled: model.busy || clientId.trimmingCharacters(in: .whitespaces).isEmpty) {
            Task { if let page = await model.connect(clientId: clientId, clientSecret: "") { NSWorkspace.shared.open(page) } }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.bottom, MacTokens.space2)
    }
}

/// The calendar on the daily page: ask once, or the way to System Settings.
private struct CalendarDetail: View {
    private let calendar = MacDayEvents.shared

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) { sections }
    }

    @ViewBuilder private var sections: some View {
        SettingsSection("Calendar") {
            LabeledRow("Today’s meetings", detail) {
                switch calendar.status {
                case .fullAccess: SettingsPill(text: "On")
                case .notDetermined:
                    SettingsButton(title: "Allow access", kind: .primary) { Task { await calendar.requestAccess() } }
                default:
                    SettingsButton(title: "Open System Settings", icon: "ExternalLink") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            if calendar.status == .fullAccess { CalendarChoiceRow() }
            SettingsNote("One click on a meeting writes it into the daily note as plain Markdown. Calendar access stays on this Mac.")
        }
        ContactsSection()
    }

    private var detail: String {
        switch calendar.status {
        case .fullAccess: "They show under the date on the daily page."
        case .notDetermined: "Kore asks macOS once for your calendars."
        default: "macOS has calendar access off for Kore Native."
        }
    }
}

/// "N/M calendars selected" and the per-calendar chooser
/// (calendar-integration-field.tsx), grouped by account.
private struct CalendarChoiceRow: View {
    private let calendar = MacDayEvents.shared
    @State private var choosing = false

    var body: some View {
        let groups = calendar.calendarsBySource
        let all = groups.flatMap(\.calendars)
        if all.isEmpty {
            SettingsNote("No calendars found. Add accounts in System Settings → Internet Accounts.")
        } else {
            LabeledRow("Calendars", "\(all.filter(calendar.shows).count)/\(all.count) calendars selected") {
                SettingsButton(title: "Choose calendars…") { choosing = true }
                    .accessibilityIdentifier("calendar.choose")
            }
            .koreDialog(isPresented: $choosing) { CalendarChooser { choosing = false } }
        }
    }
}

private struct CalendarChooser: View {
    let close: () -> Void
    private let calendar = MacDayEvents.shared

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text("Choose calendars").font(MacTokens.headline).foregroundStyle(MacTokens.text)
                Text("Select the calendars Kore shows beside your daily note.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: MacTokens.space4) {
                    ForEach(calendar.calendarsBySource, id: \.source) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.source).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted).padding(.horizontal, MacTokens.space2)
                            ForEach(group.calendars, id: \.calendarIdentifier) { item in CalendarChoice(item: item) }
                        }
                    }
                }
            }
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                SettingsButton(title: "Done", kind: .primary, action: close)
            }
        }
        .padding(MacTokens.space6)
        .frame(width: 420)
        .accessibilityIdentifier("calendar.chooser")
    }
}

/// One calendar: its colour, its name, a check while it shows.
private struct CalendarChoice: View {
    let item: EKCalendar
    private let calendar = MacDayEvents.shared
    @State private var hovering = false

    var body: some View {
        let on = calendar.shows(item)
        Button { calendar.set(item, shown: !on) } label: {
            HStack(spacing: MacTokens.space2) {
                Circle().fill(Color(cgColor: item.cgColor)).frame(width: 8, height: 8)
                Text(item.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: MacTokens.space2)
                KoreIcon(name: "Check", size: 12).foregroundStyle(MacTokens.accent).opacity(on ? 1 : 0)
            }
            .padding(.horizontal, MacTokens.space2)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("calendar.option")
    }
}

/// Contacts in the `[[` menu (Tauri's contactsEnabled switch): off until
/// turned on; turning it on asks macOS once, a refusal points at System
/// Settings. Contacts are read where they live, never copied into the vault.
private struct ContactsSection: View {
    @AppStorage(ContactSuggestions.key) private var enabled = false
    @State private var status = CNContactStore.authorizationStatus(for: .contacts)

    var body: some View {
        SettingsSection("Contacts") {
            SettingsSwitch("Contacts in links", "Typing [[ offers people from your Mac’s contacts; picking one makes a person note with their email and phone.",
                           isOn: $enabled)
            if enabled, status == .denied || status == .restricted {
                LabeledRow("Access", "macOS has contacts access off for Kore Native.") {
                    SettingsButton(title: "Open System Settings", icon: "ExternalLink") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
        .onChange(of: enabled) { _, on in if on { ask() } }
    }

    private func ask() {
        guard status == .notDetermined else { return }
        Task {
            _ = try? await CNContactStore().requestAccess(for: .contacts)
            status = CNContactStore.authorizationStatus(for: .contacts)
        }
    }
}

// MARK: Vault

/// Settings > Vault > Search (search-section.tsx): search by meaning with
/// the folders it leaves out, and Rebuild index. ⌘K runs on Apple's own
/// language model; the agents on this Mac run on the one they share with
/// every Kore (`AgentModel`), downloaded once when it is turned on.
private struct SearchSettings: View {
    @Environment(MacSession.self) private var session
    @State private var rebuilding = false
    @State private var rebuilt: Int?
    @State private var semantic = SemanticPrefs.enabled
    @State private var semanticStatus: String?
    @State private var excluded: [String] = []
    @State private var folders: [String] = []
    @State private var ocrAuto = AssetOCR.automatic
    @State private var backfilling = false
    @State private var backfilled: AssetOCR.Outcome?

    var body: some View {
        SettingsSection("Search") {
            SettingsSwitch("Semantic search", "Find notes by meaning, not just keywords: smarter ⌘K results. Runs entirely on this Mac with Apple’s own language model, nothing to download.", isOn: $semantic)
                .onChange(of: semantic) { _, on in
                    SemanticPrefs.enabled = on
                    if on, let store = session.store { MacSemantic.update(store) }
                }
            if semantic {
                if let semanticStatus { LabeledRow("Status", semanticStatus) { EmptyView() } }
                excludedField
            }
            agentsField
            SettingsSwitch("OCR assets", "Make text in images and PDFs searchable, read on this Mac by Apple’s own text recognition. Private notes are skipped.", isOn: $ocrAuto)
                .onChange(of: ocrAuto) { _, on in AssetOCR.automatic = on }
            LabeledRow("Backfill assets", backfilled.map { "\($0.described) read, \($0.skipped) skipped: already read, private or not shown in any note." }
                       ?? "Read the assets already in the vault. Those already read are skipped.") {
                SettingsButton(title: backfilling ? "Backfilling…" : "Backfill assets", disabled: backfilling) {
                    guard let root = session.store?.vault.root else { return }
                    backfilling = true
                    Task {
                        backfilled = await AssetOCR.run(root: root)
                        backfilling = false
                    }
                }
            }
            LabeledRow("Rebuild index", "Kore keeps a list of your notes for search, links and Spotlight. If results ever look stale or incomplete, rebuild it. Your notes are never changed.") {
                SettingsButton(title: rebuilding ? "Rebuilding…" : rebuilt.map { "\($0) notes read" } ?? "Rebuild", disabled: rebuilding) {
                    guard !rebuilding else { return }
                    rebuilding = true
                    Task {
                        await session.rebuildIndex()
                        rebuilt = session.store?.notes.count
                        rebuilding = false
                    }
                }
            }
        }
        .task(id: semantic) { await load() }
    }

    @ViewBuilder private var agentsField: some View {
        let model = AgentModel.shared
        SettingsSwitch("Semantic search for agents", "Claude Code, Codex and your other agents find notes by meaning too. Downloads a 330 MB model once, then runs entirely on this Mac.",
                       isOn: Binding(get: { model.on }, set: { model.set($0) }))
        if model.on {
            switch model.state {
            case .downloading(let fraction):
                LabeledRow("Model", "Downloading… \(Int(fraction * 100))%") { EmptyView() }
            case .failed(let why):
                LabeledRow("Model", why) { SettingsButton(title: "Try again") { model.set(true) } }
            case .ready:
                LabeledRow("Model", "Ready on this Mac") { EmptyView() }
            case .unknown, .missing:
                EmptyView()
            }
        }
    }

    /// Tauri's Excluded folders: chips with a way back in, and a menu of the
    /// folders not already covered by an excluded parent.
    private var excludedField: some View {
        SettingsField("Excluded folders", "Notes in these folders are left out of search by meaning. Keyword search still finds them. Saved in the vault.") {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                ForEach(excluded, id: \.self) { folder in
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: "Folder", size: 14).foregroundStyle(MacTokens.textMuted)
                        Text(folder).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.text).lineLimit(1)
                        Spacer(minLength: 0)
                        Button { save(excluded.filter { $0 != folder }) } label: {
                            KoreIcon(name: "Close", size: 12).foregroundStyle(MacTokens.textMuted).frame(width: 24, height: 24).contentShape(Rectangle())
                        }
                        .buttonStyle(.korePlain).iconHelp("Include \(folder) again")
                    }
                    .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surfaceHover))
                }
                let offered = folders.filter { !SemanticExclusions.isExcluded($0 + "/", excluded) }
                if !offered.isEmpty {
                    Menu {
                        ForEach(offered, id: \.self) { folder in Button(folder) { save(excluded + [folder]) } }
                    } label: {
                        Text("Exclude a folder…").font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
                    }
                    .menuStyle(.button).buttonStyle(.korePlain).fixedSize()
                }
            }
        }
    }

    private func load() async {
        guard let store = session.store else { return }
        excluded = SemanticExclusions.excluded(root: store.vault.root)
        folders = await store.folders()
        guard semantic else { semanticStatus = nil; return }
        for _ in 0..<40 {
            let state = await SemanticIndex.shared.status()
            semanticStatus = state.building ? "Indexing… \(state.notes) notes" : "Ready, \(state.notes) notes"
            if !state.building { return }
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    private func save(_ next: [String]) {
        guard let store = session.store else { return }
        try? SemanticExclusions.setExcluded(next, root: store.vault.root)
        excluded = SemanticExclusions.excluded(root: store.vault.root)
        MacSemantic.update(store)
    }
}

/// Settings > Vault: the folder, another vault, and the danger zone.
struct VaultSettings: View {
    @Environment(MacSession.self) private var session
    @State private var confirmDelete = false

    var body: some View {
        SettingsSection("Folder") {
            if let root = session.store?.vault.root {
                LabeledRow(root.lastPathComponent, root.deletingLastPathComponent().path(percentEncoded: false)) {
                    HStack(spacing: MacTokens.space2) {
                        SettingsButton(title: "Show in Finder", icon: "Folder") { NSWorkspace.shared.activateFileViewerSelecting([root]) }
                        SettingsButton(title: "Open another…") { session.chooseVault() }
                    }
                }
                SettingsNote("Plain Markdown files. The folder opens in Obsidian and any editor as it is.")
            } else {
                LabeledRow("No vault open", "Pick a folder of Markdown notes.") {
                    SettingsButton(title: "Open a vault…", kind: .primary) { session.chooseVault() }
                }
            }
        }
        if session.store != nil { SearchSettings() }
        if let store = session.store, FileManager.default.fileExists(atPath: store.vault.root.appending(path: ".obsidian").path(percentEncoded: false)) {
            ConvertSettings(store: store)
        }
        if let root = session.store?.vault.root {
            SettingsSection("Danger zone") {
                LabeledRow("Forget vault", "Kore Native stops opening this folder. Your notes stay where they are.") {
                    SettingsButton(title: "Forget", kind: .danger) { close() }
                }
                LabeledRow("Delete vault", "Moves the whole folder to the Trash. You can put it back from there.") {
                    SettingsButton(title: "Delete…", kind: .danger) { confirmDelete = true }
                }
            }
            .alert("Move “\(root.lastPathComponent)” to the Trash?", isPresented: $confirmDelete) {
                Button("Move to Trash", role: .destructive) {
                    NSWorkspace.shared.recycle([root]) { _, _ in }
                    close()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every note in it goes with it. Notes already synced stay in Kore Cloud’s Recently deleted.")
            }
        }
    }

    private func close() {
        session.showsSettings = false
        session.closeVault()
    }
}

// MARK: About

/// Settings > About Kore: the version and what's new, updates, and the
/// memory this app holds (Tauri's About and Updates).
struct AboutSettings: View {
    @Environment(MacSession.self) private var session
    @State private var autoUpdate = Updates.shared.installsAutomatically
    @State private var memory = MemoryUse.now()

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        SettingsSection("About") {
            LabeledRow("Kore Native for Mac") {
                HStack(spacing: MacTokens.space3) {
                    Text("v\(version)").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    SettingsButton(title: "What’s new", icon: "Sparkles") {
                        session.showsSettings = false
                        session.showsWhatsNew = true
                    }
                }
            }
            if let file = SpeedRecorder.shared.file {
                LabeledRow("Speed data", "How long opening, typing, searching and saving took on this Mac. Only numbers: no titles, no text, nothing you searched for. It stays here until you share it.") {
                    SettingsButton(title: "Show in Finder", icon: "Folder") {
                        SpeedRecorder.shared.flush()
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                }
            }
            SettingsField("Memory", "What this app holds right now. Web pages in notes run apart and are not counted.") {
                VStack(spacing: 6) {
                    row("Footprint", memory.footprint)
                    row("Peak", memory.peak)
                    row("Resident (RSS)", memory.resident)
                    HStack {
                        SettingsButton(title: "Refresh") { memory = MemoryUse.now() }
                        Spacer()
                    }
                    .padding(.top, 6)
                }
            }
        }
        SettingsSection("Updates") {
            SettingsSwitch("Install updates automatically",
                           Updates.shared.available
                           ? "Kore downloads new versions in the background and opens the new one the next time you start it."
                           : "This build doesn’t update itself. Install the signed DMG from the Kore releases page.",
                           isOn: $autoUpdate)
                .disabled(!Updates.shared.available)
                .onChange(of: autoUpdate) { _, on in Updates.shared.installsAutomatically = on }
            LabeledRow("New version", updateStatus) {
                if case .ready = Updates.shared.phase {
                    SettingsButton(title: "Restart now", icon: "Refresh") { Updates.shared.restart() }
                } else {
                    SettingsButton(title: Updates.shared.phase == .checking ? "Checking…" : "Check now",
                                   disabled: !Updates.shared.available || Updates.shared.phase == .checking) { Updates.shared.check() }
                }
            }
        }
        SettingsSection("Privacy") {
            SettingsNote("Your notes stay plain Markdown files in your folder. Notes marked private never leave this Mac.")
        }
    }

    /// What the updater is doing, in the row's detail line.
    private var updateStatus: String {
        switch Updates.shared.phase {
        case .idle, .checking: "Kore checks once a day on its own."
        case .upToDate: "You have the latest version."
        case .downloading(let version, let progress):
            progress.map { "Downloading \(version) · \(Int($0 * 100))%" } ?? "Downloading \(version)…"
        case .ready(let version): "\(version) is downloaded. It installs when you quit, or restart now."
        case .installing: "Installing…"
        case .failed(let message): "Couldn’t check: \(message)"
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
            Spacer()
            Text(value).font(MacTokens.font(MacTokens.textSm)).monospacedDigit().foregroundStyle(MacTokens.text)
        }
    }
}

/// This process's memory, as Activity Monitor counts it (task_vm_info).
private struct MemoryUse {
    let footprint: String
    let peak: String
    let resident: String

    static func now() -> MemoryUse {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return MemoryUse(footprint: "Unavailable", peak: "Unavailable", resident: "Unavailable") }
        func bytes(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory) }
        return MemoryUse(footprint: bytes(info.phys_footprint), peak: bytes(UInt64(max(0, info.ledger_phys_footprint_peak))), resident: bytes(info.resident_size))
    }
}
