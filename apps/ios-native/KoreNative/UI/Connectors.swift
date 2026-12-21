import Contacts
import EventKit
import SwiftUI

/// Settings, Connected apps (mobile/settings-connected-group.tsx and
/// mobile/connector-drawer.tsx): the calendar on the daily note, and the
/// sources that bring meetings and highlights into the vault as notes.
struct ConnectedAppsPage: View {
    var body: some View {
        KorePage(intro: SettingsPage.connected.summary) {
            CalendarGroup()
            ContactsGroup()
            ConnectorsGroup()
            XBookmarksGroup()
        }
        .koreCollectionTitle("Connected apps")
    }
}

/// People from Contacts in the `[[` suggestions (Tauri's contactsEnabled).
struct ContactsGroup: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ContactSuggestions.key) private var contactsOn = false
    @State private var access = CNContactStore.authorizationStatus(for: .contacts)

    var body: some View {
        KoreSection(label: "Contacts", footer: "Typing [[ offers people from Contacts; picking one makes their note with their email and phone. Access stays on this device.") {
            KoreToggleRow(title: "Suggest contacts", isOn: $contactsOn)
                .onChange(of: contactsOn) { _, on in if on { ask() } }
            if contactsOn, access == .denied || access == .restricted {
                openSettingsRow
            }
        }
        .onChange(of: scenePhase) { _, _ in access = CNContactStore.authorizationStatus(for: .contacts) }
    }

    private var openSettingsRow: some View {
        KoreButtonRow(row: KoreRow(title: "Open Settings", trailingView: AnyView(
            KoreIcon(name: "ExternalLink", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
        ))) {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }

    private func ask() {
        guard access == .notDetermined else { return }
        Task {
            _ = try? await CNContactStore().requestAccess(for: .contacts)
            access = CNContactStore.authorizationStatus(for: .contacts)
        }
    }
}

/// Today's meetings from the calendar (the `calendar` search section).
struct CalendarGroup: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(CalendarPrefs.key) private var calendarOn = true
    @State private var access = EKEventStore.authorizationStatus(for: .event)

    var body: some View {
        KoreSection(label: "Calendar", footer: "Today's meetings appear on the daily note. One tap creates a meeting note. Access stays on this device.") {
            KoreToggleRow(title: "Show today's meetings", isOn: $calendarOn)
                .onChange(of: calendarOn) { _, on in if on { askForCalendar() } }
            if calendarOn, access != .fullAccess, access != .notDetermined {
                KoreButtonRow(row: KoreRow(title: "Open Settings", trailingView: AnyView(
                    KoreIcon(name: "ExternalLink", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                ))) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
        .onChange(of: scenePhase) { _, _ in access = EKEventStore.authorizationStatus(for: .event) }
    }

    private func askForCalendar() {
        guard access == .notDetermined else { return }
        Task {
            _ = try? await EKEventStore().requestFullAccessToEvents()
            access = EKEventStore.authorizationStatus(for: .event)
        }
    }
}

/// Readwise, Granola and the other sources (the `connectors` search section).
struct ConnectorsGroup: View {
    private let sync = ConnectorSync.shared

    var body: some View {
        KoreSection(label: "Meetings and highlights", footer: "Meetings and highlights arrive as plain notes in your vault.") {
            ForEach(ConnectorDef.all, id: \.id) { def in
                SheetRow { row(def) } sheet: { ConnectorSheet(id: def.id) }
                    .buttonStyle(KorePressStyle())
                    .accessibilityIdentifier("connector-\(def.id.rawValue)")
            }
        }
    }

    private func row(_ def: ConnectorDef) -> some View {
        KoreRow(leading: AnyView(ConnectorLogo(id: def.id, size: KoreLayout.glyphSlot)), title: def.label, accessory: .valueChevron(value(def.id)))
            .padding(.horizontal, Tokens.rowPadding)
            .accessibilityElement(children: .combine)
    }

    private func value(_ id: ConnectorID) -> String {
        guard sync.connected.contains(id) else { return "Not connected" }
        let s = sync.current(id)
        return s.enabled ? s.syncEvery.label : "Off"
    }
}

/// X bookmarks, which Kore Cloud brings in (`XBookmarks`): one row, its sheet.
struct XBookmarksGroup: View {
    @State private var model = XBookmarksModel()

    var body: some View {
        KoreSection(label: "Bookmarks", footer: "Each post you bookmark on X becomes a note in Input/X, the X type's table, within 15 minutes.") {
            SheetRow { row } sheet: { XBookmarksSheet(model: model) }
                .buttonStyle(KorePressStyle())
                .accessibilityIdentifier("connector-x")
        }
        .task { await model.refresh() }
    }

    private var row: some View {
        KoreRow(leading: AnyView(XLogo(size: KoreLayout.glyphSlot)), title: "X", accessory: .valueChevron(value))
            .padding(.horizontal, Tokens.rowPadding)
            .accessibilityElement(children: .combine)
    }

    private var value: String {
        guard model.access != nil else { return "Needs Kore Cloud" }
        guard let status = model.status, status.connected else { return "Not connected" }
        return status.username.map { "@" + $0 } ?? "Connected"
    }
}

/// X's own mark, the black tile with the white X.
struct XLogo: View {
    var size: CGFloat = 32

    var body: some View {
        Image("LogoX")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The X sheet: connect with the X developer app's Client ID (X then asks in
/// the browser and comes back to Kore Cloud), or, once connected, who, how
/// many posts, the last run, Sync now and Disconnect.
struct XBookmarksSheet: View {
    let model: XBookmarksModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var clientId = ""
    @State private var confirmDisconnect = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                if model.access == nil {
                    note("Connect Kore Cloud first, in Settings, Sync: the bookmarks are read there, also while your iPhone sleeps.")
                } else if model.unsupported {
                    note("Your Kore Cloud is older than X bookmarks. Update it from your Mac, in Settings, Sync.")
                } else if model.status?.connected == true {
                    connected
                } else {
                    connect
                }
            }
            .font(.kore(.row))
            .koreList()
            .navigationTitle("X")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large])
        .task { await model.refresh() }
        // Back from X's page in the browser: the sign-in may be done.
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.refresh() } } }
    }

    private func note(_ text: String) -> some View {
        Section { Text(text).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)) }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    @ViewBuilder private var connect: some View {
        Section {
            HStack(spacing: Tokens.space3) {
                Text("Client ID")
                TextField("Paste here", text: $clientId)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(start)
                    .accessibilityIdentifier("x-client-id")
            }
            .frame(minHeight: KoreLayout.rowSingle)
            if let callback = model.callbackURL {
                Button {
                    UIPasteboard.general.string = callback
                    copied = true
                } label: {
                    KoreRow(title: "Callback URL", subtitle: callback, trailingView: AnyView(
                        KoreIcon(name: copied ? "Check" : "Copy", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    ))
                }
                .accessibilityIdentifier("x-callback")
            }
        } footer: {
            Text("Make an app on X’s developer portal, add the callback URL to it, then paste its Client ID here. X asks you once to allow Kore.")
                .font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
        Section {
            problemLine
            let ready = !model.busy && !clientId.trimmingCharacters(in: .whitespaces).isEmpty
            Button(action: start) {
                Text(model.busy ? "Opening X…" : "Connect X")
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                    .background(Capsule().fill(Color(token: Tokens.accentFill)).opacity(ready ? 1 : 0.4))
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!ready)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Tokens.space2, leading: 0, bottom: Tokens.space2, trailing: 0))
            .accessibilityIdentifier("x-connect")
            Button { openURL(XBookmarks.developerPortal) } label: {
                Text("Open X’s developer portal")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .listRowBackground(Color.clear)
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private var connected: some View {
        let status = model.status ?? .off
        Section {
            KoreRow(leading: AnyView(XLogo(size: KoreLayout.glyphSlot)), title: status.username.map { "@" + $0 } ?? "X account",
                    subtitle: status.savedLine ?? "No posts saved yet")
            Button { Task { await model.syncNow() } } label: {
                HStack(spacing: Tokens.space3) {
                    Text(model.busy ? "Syncing…" : "Sync now").foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                    if model.busy { ProgressView() }
                }
                .frame(minHeight: KoreLayout.rowSingle)
                .contentShape(Rectangle())
            }
            .disabled(model.busy)
            .accessibilityIdentifier("x-sync-now")
        } footer: {
            Text(runLine(status)).font(.kore(.secondary)).accessibilityIdentifier("x-status")
        }
        .listRowSeparator(.hidden)
        if let error = status.lastError, !error.isEmpty {
            Section { Text(error).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive)) }
                .listRowBackground(Color.clear)
        }
        Section { problemLine }
            .listRowBackground(Color.clear)
        Section {
            Button(role: .destructive) { confirmDisconnect = true } label: {
                Text("Disconnect")
                    .foregroundStyle(Color(token: Tokens.destructive))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("x-disconnect")
            .confirmationDialog("Disconnect X?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
            } message: {
                Text("Kore Cloud forgets your X account and stops reading bookmarks. Notes already in Input/X stay.")
            }
        } footer: {
            Text("Removing a bookmark on X leaves its note as it is.").font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private var problemLine: some View {
        if let problem = model.problem {
            Text(problem).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive))
                .listRowBackground(Color.clear)
        }
    }

    /// "Every 15 minutes · last run 6 min ago".
    private func runLine(_ status: XBookmarks.Status) -> String {
        guard let last = status.lastRun else { return "Kore Cloud checks every 15 minutes." }
        return "Kore Cloud checks every 15 minutes. Last run \(DatePrefs.dateTime(last))."
    }

    private func start() {
        Task { if let page = await model.connect(clientId: clientId, clientSecret: "") { openURL(page) } }
    }
}

/// The real logo of a source, in a round tile.
struct ConnectorLogo: View {
    let id: ConnectorID
    var size: CGFloat = 32

    var body: some View {
        Image(id == .granola ? "LogoGranola" : "LogoReadwise")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Whether today's meetings show on the daily note, a device setting.
enum CalendarPrefs {
    static let key = "kore.calendar.enabled"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

// MARK: - One source

/// The sheet for one source: connect with a key, then sync, destination,
/// content, the daily-note link and disconnect.
struct ConnectorSheet: View {
    let id: ConnectorID
    @Environment(\.dismiss) private var dismiss
    private let sync = ConnectorSync.shared
    private var def: ConnectorDef { ConnectorDef.of(id) }

    var body: some View {
        NavigationStack {
            List {
                if sync.connected.contains(id) { ConnectedGroups(id: id) } else { ConnectForm(id: id) }
            }
            .font(.kore(.row))
            .koreList()
            .navigationTitle(def.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.large])
    }
}

private struct ConnectForm: View {
    let id: ConnectorID
    @State private var token = ""
    @State private var importPast = false
    @State private var busy = false
    @State private var error: String?
    @Environment(\.openURL) private var openURL
    private var def: ConnectorDef { ConnectorDef.of(id) }

    var body: some View {
        Section {
            HStack(spacing: Tokens.space3) {
                Text(def.tokenLabel)
                SecureField("Paste here", text: $token)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .accessibilityIdentifier("connector-token")
                    .accessibilityLabel("\(def.label) \(def.tokenLabel)")
            }
            .frame(minHeight: KoreLayout.rowSingle)
        } footer: {
            Text(def.tokenHint ?? def.detail).font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
        Section {
            Toggle("Import past items", isOn: $importPast)
                .tint(Color(token: Tokens.accent))
                .frame(minHeight: KoreLayout.rowSingle)
                .accessibilityIdentifier("connector-import")
        } footer: {
            Text("Leave off if another app already wrote them into this vault.").font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
        Section {
            if let error {
                Text(error).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive))
                    .listRowBackground(Color.clear)
            }
            let ready = !busy && !token.trimmingCharacters(in: .whitespaces).isEmpty
            Button(action: connect) {
                Text(busy ? "Checking…" : "Connect")
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                    .background(Capsule().fill(Color(token: Tokens.accentFill)).opacity(ready ? 1 : 0.4))
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!ready)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Tokens.space2, leading: 0, bottom: Tokens.space2, trailing: 0))
            .accessibilityIdentifier("connector-connect")
            Button { openURL(def.tokenURL) } label: {
                Text("Get \(def.tokenNoun)")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .listRowBackground(Color.clear)
        }
        .listRowSeparator(.hidden)
    }

    private func connect() {
        guard !busy, !token.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        error = nil
        Task {
            do {
                try await ConnectorSync.shared.connect(id, token: token, importPast: importPast)
                token = ""
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

private struct ConnectedGroups: View {
    let id: ConnectorID
    @State private var confirmDisconnect = false
    @State private var folderDraft: String?
    @State private var patternDraft: String?
    @State private var problem: String?
    private let sync = ConnectorSync.shared
    private var def: ConnectorDef { ConnectorDef.of(id) }
    private var s: ConnectorSettings { sync.current(id) }

    private var folder: String { s.folder ?? def.defaultFolder }
    private var pattern: String { s.pattern ?? def.defaultPattern }
    private var heading: String { s.dailyHeading ?? def.dailyHeading }

    var body: some View {
        Section {
            Toggle("Sync", isOn: Binding(get: { s.enabled }, set: { on in
                sync.update(id) { $0.enabled = on }
                if on { sync.syncNow(id) }
            }))
            .tint(Color(token: Tokens.accent))
            .frame(minHeight: KoreLayout.rowSingle)
            .accessibilityIdentifier("connector-sync")
            Picker("Frequency", selection: Binding(get: { s.syncEvery }, set: { every in sync.update(id) { $0.syncEvery = every } })) {
                ForEach(SyncEvery.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .frame(minHeight: KoreLayout.rowSingle)
            .accessibilityIdentifier("connector-frequency")
            Button { sync.syncNow(id) } label: {
                HStack(spacing: Tokens.space3) {
                    Text(sync.running.contains(id) ? "Syncing…" : "Sync now").foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                    if sync.running.contains(id) { ProgressView() }
                }
                .frame(minHeight: KoreLayout.rowSingle)
                .contentShape(Rectangle())
            }
            .disabled(!s.enabled || sync.running.contains(id))
            .accessibilityIdentifier("connector-sync-now")
        } footer: {
            Text(statusText).font(.kore(.secondary)).accessibilityIdentifier("connector-status")
        }
        .listRowSeparator(.hidden)

        Section {
            CommitField(label: "Folder", value: folder, placeholder: "Vault root", draft: $folderDraft) { text in
                do {
                    let normalized = try ConnectorPlacement.normalizeFolder(text)
                    sync.update(id) { $0.folder = normalized == def.defaultFolder ? nil : normalized }
                    problem = nil
                } catch { problem = error.localizedDescription }
            }
            CommitField(label: "File name", value: pattern, placeholder: def.defaultPattern, draft: $patternDraft, plain: true) { text in
                do {
                    let normalized = try ConnectorPlacement.normalizePattern(text, for: def)
                    sync.update(id) { $0.pattern = normalized == def.defaultPattern ? nil : normalized }
                    problem = nil
                } catch { problem = error.localizedDescription }
            }
            CommitField(label: "Tags", value: (s.tags ?? def.defaultTags).joined(separator: ", "), placeholder: def.defaultTags.joined(separator: ", "), draft: .constant(nil), plain: true) { text in
                let parsed = ConnectorPlacement.parseTags(text)
                sync.update(id) { $0.tags = parsed.isEmpty ? nil : parsed }
            }
        } header: { SectionTitle(text: "Destination") } footer: {
            Text(ConnectorPlacement.preview(def, folder: folderDraft ?? folder, pattern: patternDraft ?? pattern))
                .font(.kore(.secondary))
                .accessibilityIdentifier("connector-preview")
        }
        .listRowSeparator(.hidden)

        if !def.options.isEmpty {
            Section {
                ForEach(def.options, id: \.key) { option in
                    Toggle(option.label, isOn: Binding(get: { s.options[option.key] == true }, set: { on in
                        sync.update(id) { $0.options[option.key] = on }
                    }))
                    .tint(Color(token: Tokens.accent))
                    .frame(minHeight: KoreLayout.rowSingle)
                }
            } header: { SectionTitle(text: "Content") } footer: {
                Text(def.options.map { "\($0.label): \($0.detail)" }.joined(separator: " ")).font(.kore(.secondary))
            }
            .listRowSeparator(.hidden)
        }

        Section {
            Toggle("Link in daily note", isOn: Binding(get: { s.dailyLink }, set: { on in sync.update(id) { $0.dailyLink = on } }))
                .tint(Color(token: Tokens.accent))
                .frame(minHeight: KoreLayout.rowSingle)
            if s.dailyLink {
                CommitField(label: "Heading", value: heading, placeholder: def.dailyHeading, draft: .constant(nil), plain: true) { text in
                    let stored = ConnectorPlacement.normalizeDailyHeading(text, for: def)
                    sync.update(id) { $0.dailyHeading = stored }
                }
            }
        } header: { SectionTitle(text: "Daily note") } footer: {
            Text("Each new note gets a line under “\(heading)” in that day’s note.").font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)

        if let problem {
            Section { Text(problem).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive)) }
                .listRowBackground(Color.clear)
        }

        Section {
            Button(role: .destructive) { confirmDisconnect = true } label: {
                Text("Disconnect")
                    .foregroundStyle(Color(token: Tokens.destructive))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("connector-disconnect")
            .confirmationDialog("Disconnect \(def.label)?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { sync.disconnect(id) }
            } message: {
                Text("Kore forgets the \(def.tokenNoun) and stops syncing. Notes already in your vault stay.")
            }
        } footer: {
            Text("Kore only adds. Notes you edit are never overwritten.").font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }

    /// `connectorStatusText`: what the last run did, else when it last ran.
    private var statusText: String {
        if sync.running.contains(id) { return "Syncing…" }
        switch sync.outcome[id] {
        case let .failed(message)?: return message
        case let .synced(created, updated)?:
            if created == 0, updated == 0 { return "Up to date" }
            return [created > 0 ? "\(created) new \(created == 1 ? "note" : "notes")" : nil, updated > 0 ? "\(updated) updated" : nil]
                .compactMap { $0 }.joined(separator: ", ")
        case nil: break
        }
        if let last = s.lastSyncedAt { return "Last synced \(DatePrefs.dateTime(last))" }
        return s.enabled ? "Waiting for the first sync" : "Off"
    }
}

/// A labelled text field in a settings list that saves when the user is done
/// (return, or leaving the field), not on every key, so a half-typed folder
/// is never saved. `draft` follows the typing, for a live preview.
private struct CommitField: View {
    let label: String
    let value: String
    let placeholder: String
    @Binding var draft: String?
    var plain = false
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Tokens.space3) {
            Text(label)
            TextField(placeholder, text: $text)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .textInputAutocapitalization(plain ? .never : .sentences)
                .autocorrectionDisabled(plain)
                .submitLabel(.done)
                .focused($focused)
                .onSubmit { done() }
                .accessibilityIdentifier("field-\(label)")
        }
        .frame(minHeight: KoreLayout.rowSingle)
        .onAppear { text = value }
        .onChange(of: value) { _, new in if !focused { text = new } }
        .onChange(of: text) { _, new in if focused { draft = new } }
        .onChange(of: focused) { _, isFocused in if !isFocused { done() } }
    }

    private func done() {
        commit(text)
        draft = nil
        if !focused { text = value }
    }
}
