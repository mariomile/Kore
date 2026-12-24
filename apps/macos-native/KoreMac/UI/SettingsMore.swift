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
            .onHover { on in withAnimation(MacTokens.fade) { hovering = on } }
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
        SettingsSwitch("Sync", "Checks for new items every few minutes while Kore is open.", isOn: Binding(
            get: { sync.current(id).enabled },
            set: { on in sync.update(id) { $0.enabled = on } }))
        LabeledRow("Folder", "Where its notes land, one Markdown file per item.") {
            Text(sync.current(id).folder ?? def.defaultFolder).font(Font(MacTokens.mono(12))).foregroundStyle(MacTokens.textSecondary)
        }
        LabeledRow("Last run", outcome) {
            HStack(spacing: MacTokens.space2) {
                SettingsButton(title: sync.running.contains(id) ? "Syncing…" : "Sync now", icon: "Refresh",
                               disabled: sync.running.contains(id) || session.koreAppRunning) { sync.syncNow(id) }
                SettingsButton(title: "Disconnect", kind: .removal) { sync.disconnect(id) }
            }
        }
        if session.koreAppRunning {
            SettingsNote("Kore T, the older app, is open and brings \(def.label) in itself, so Kore waits.")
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
                SettingsCopyPill(callback)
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
        default: "macOS has calendar access off for Kore."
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
            PageScroll {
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
        .dialogCard(width: 420)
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
        .onHover { hovering = $0 }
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
                LabeledRow("Access", "macOS has contacts access off for Kore.") {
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
