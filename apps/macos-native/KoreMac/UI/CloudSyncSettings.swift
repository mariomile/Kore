import AppKit
import SwiftUI

/// Settings > Connected apps, a source Kore Cloud syncs (X, Readwise): a note
/// while there is no Kore Cloud, one too old for it (`feature` words it) or
/// one that has not answered,
/// `connect` until Kore Cloud has the account, then `summary`, the last run
/// with Sync now and Disconnect, what went wrong and `footer`. The same model
/// as the iPhone's sheet.
struct CloudSyncDetail<Status: CloudSyncStatus, Connect: View, Summary: View, Settings: View>: View {
    let title: String
    let model: CloudSyncModel<Status>
    let reads: String
    let feature: String
    let footer: String
    @ViewBuilder var connect: () -> Connect
    @ViewBuilder var summary: () -> Summary
    /// The source's own settings, as cards under the source's.
    @ViewBuilder var settings: () -> Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title) {
                switch model.phase {
                case .noCloud:
                    SettingsNote("Connect Kore Cloud first, in Settings, Sync: \(reads), also while this Mac sleeps.")
                case .outdated:
                    SettingsNote("Your Kore Cloud is older than \(feature). Update it in Settings, Sync.")
                case .checking:
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(MacTokens.space4)
                case .unreachable:
                    CloudProblemLine(model: model).padding(.horizontal, MacTokens.space4)
                    SettingsButton(title: "Try again", icon: "Refresh") { Task { await model.refresh() } }
                        .padding(.horizontal, MacTokens.space4)
                        .padding(.bottom, 14)
                case .on:
                    connected
                case .off:
                    connect()
                    CloudProblemLine(model: model).padding(.horizontal, MacTokens.space4).padding(.bottom, 14)
                }
            }
            // The source's own cards, under its card, once it is connected.
            if case .on = model.phase { settings() }
        }
        .task { await model.refresh() }
        .task(id: model.status?.isImporting) { await model.followImport() }
    }

    @ViewBuilder private var connected: some View {
        summary()
        LabeledRow("Last run", model.status?.lastRun.map { "Kore Cloud checks every 15 minutes · \(RelativeDay.recency($0))" } ?? "Kore Cloud checks every 15 minutes.") {
            HStack(spacing: MacTokens.space2) {
                SettingsButton(title: model.syncing ? "Syncing…" : "Sync now", icon: "Refresh", disabled: model.syncing) { Task { await model.syncNow() } }
                SettingsButton(title: "Disconnect", kind: .removal, disabled: model.syncing) { Task { await model.disconnect() } }
            }
        }
        if let error = model.status?.lastError, !error.isEmpty {
            Text(error).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                .padding(.horizontal, MacTokens.space4)
        }
        CloudProblemLine(model: model).padding(.horizontal, MacTokens.space4)
        SettingsNote(footer)
    }
}

extension CloudSyncDetail where Settings == EmptyView {
    init(title: String, model: CloudSyncModel<Status>, reads: String, feature: String, footer: String,
         @ViewBuilder connect: @escaping () -> Connect, @ViewBuilder summary: @escaping () -> Summary) {
        self.init(title: title, model: model, reads: reads, feature: feature, footer: footer, connect: connect, summary: summary) { EmptyView() }
    }
}

/// A text setting saved when the user is done (return, the next field, or
/// leaving the page), not on every key, so a half-typed folder never goes out.
struct SettingsCommitField: View {
    let value: String
    let placeholder: String
    var mono = false
    var width: CGFloat = 240
    /// The text while it differs from `value`, for a live preview.
    var draft: Binding<String?>?
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        SettingsTextField(placeholder: placeholder, text: $text, mono: mono, width: width)
            .focused($focused)
            .onSubmit { commit(text) }
            .onAppear { text = value }
            // A field whose draft was dropped (its property turned off) has nothing to save.
            .onDisappear { if text != value, draft == nil || draft?.wrappedValue != nil { commit(text) } }
            .onChange(of: focused) { _, isFocused in if !isFocused, text != value { commit(text) } }
            .onChange(of: value) { _, new in text = new; draft?.wrappedValue = nil }
            .onChange(of: text) { _, new in draft?.wrappedValue = new == value ? nil : new }
    }
}

/// What the last call to Kore Cloud said went wrong, in the status ink.
struct CloudProblemLine<Status: CloudSyncStatus>: View {
    let model: CloudSyncModel<Status>

    var body: some View {
        if let problem = model.problem {
            Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
        }
    }
}

/// A Kore Cloud source's card line in Connected apps: whether it can run,
/// whether its first import still runs, and when it last ran. `connected` names the account when there is one.
@MainActor func cloudCardStatus<Status: CloudSyncStatus>(_ model: CloudSyncModel<Status>, connected: String = "Connected") -> String {
    model.phase.label { status in
        if status.isImporting { return "\(Status.firstPass)…" }
        return status.lastRun.map { "Synced \(RelativeDay.recency($0))" } ?? connected
    }
}

/// A connected source's pill: its first import while it runs, then Connected.
struct CloudSyncPill<Status: CloudSyncStatus>: View {
    let status: Status

    var body: some View {
        SettingsPill(text: status.isImporting ? Status.firstPass : "Connected", icon: status.isImporting ? nil : "Check")
    }
}

/// Readwise highlights, which Kore Cloud brings in every 15 minutes: the
/// access token, then what came in, the last run, Sync now and Disconnect.
struct ReadwiseCloudDetail: View {
    let model: ReadwiseCloudModel
    @State private var token = ""

    var body: some View {
        CloudSyncDetail(title: "Readwise", model: model, reads: "your highlights are read there", feature: "Readwise sync",
                        footer: "Kore only adds. Highlights you edit or delete in a note stay as you left them; Disconnect keeps the notes in your vault.") {
            SettingsField("Access token", "Kore Cloud reads your Readwise library every 15 minutes and writes one note per book or article in \(ReadwiseCloud.folder).") {
                HStack(spacing: MacTokens.space2) {
                    SettingsTextField(placeholder: "Paste your access token", text: $token, mono: true, width: 300, secure: true)
                    SettingsButton(title: "Get access token", icon: "ExternalLink", kind: .link) { NSWorkspace.shared.open(ReadwiseCloud.tokenPage) }
                }
            }
            SettingsButton(title: model.busy ? "Checking…" : "Connect", kind: .primary,
                           disabled: model.busy || token.trimmingCharacters(in: .whitespaces).isEmpty) {
                Task { if await model.connect(token: token) { token = "" } }
            }
            .padding(.horizontal, MacTokens.space4)
            .padding(.bottom, MacTokens.space2)
        } summary: {
            let status = model.status ?? .off
            LabeledRow(status.scheduleLine, status.notesLine ?? "No highlights yet") {
                CloudSyncPill(status: status)
            }
        } settings: {
            ConnectorShapeSettings(model: model, id: "readwise")
        }
    }
}

/// Granola meetings, which Kore Cloud brings in every 15 minutes once it has
/// the API key: this Mac's own key moves over in one click (its folder and
/// names with it, and this Mac stops syncing Granola), or a pasted one.
struct GranolaCloudDetail: View {
    let model: GranolaCloudModel
    @Environment(VaultStore.self) private var store
    @State private var token = ""
    /// The key this Mac's own connector holds, read once from the keychain.
    @State private var deviceKey = ConnectorSettingsStore.token(.granola)
    private let sync = ConnectorSync.shared

    var body: some View {
        CloudSyncDetail(title: "Granola", model: model, reads: "your meetings are read there", feature: "Granola sync",
                        footer: "Kore only adds. Meeting notes you edit stay as you left them; Disconnect keeps them in your vault.") {
            if let deviceKey {
                SettingsNote("This Mac syncs Granola now. Kore Cloud can take over with the same key, folder, names and sections, also while this Mac sleeps, and past meetings this vault doesn’t have come in too; this Mac then stops, so no meeting lands twice.")
                SettingsButton(title: model.busy ? "Moving…" : "Move Granola to Kore Cloud", kind: .primary, disabled: model.busy) {
                    Task { if await model.connect(token: deviceKey, device: sync.current(.granola)) { self.deviceKey = nil } }
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.bottom, MacTokens.space2)
                .accessibilityIdentifier("granola-move")
            } else {
                SettingsField(ConnectorDef.granola.tokenLabel, "Kore Cloud reads Granola every 15 minutes and writes one note per meeting.") {
                    HStack(spacing: MacTokens.space2) {
                        SettingsTextField(placeholder: "Paste your \(ConnectorDef.granola.tokenNoun)", text: $token, mono: true, width: 300, secure: true)
                        SettingsButton(title: "Get \(ConnectorDef.granola.tokenNoun)", icon: "ExternalLink", kind: .link) {
                            NSWorkspace.shared.open(ConnectorDef.granola.tokenURL)
                        }
                    }
                }
                SettingsButton(title: model.busy ? "Checking…" : "Connect", kind: .primary,
                               disabled: model.busy || token.trimmingCharacters(in: .whitespaces).isEmpty) {
                    Task { if await model.connect(token: token, device: sync.current(.granola)) { token = "" } }
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.bottom, MacTokens.space2)
            }
        } summary: {
            let status = model.status ?? .off
            LabeledRow(status.scheduleLine, status.meetingsLine(in: store)) {
                CloudSyncPill(status: status)
            }
        } settings: {
            ConnectorShapeSettings(model: model, id: "granola")
        }
    }
}
