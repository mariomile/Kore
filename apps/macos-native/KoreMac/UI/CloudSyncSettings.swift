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
    /// The source's own settings, under the last run.
    @ViewBuilder var settings: () -> Settings

    var body: some View {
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
        .task { await model.refresh() }
        .task(id: model.status?.isImporting) { await model.followImport() }
    }

    @ViewBuilder private var connected: some View {
        summary()
        LabeledRow("Last run", model.status?.lastRun.map { "Kore Cloud checks every 15 minutes · \(RelativeDay.recency($0))" } ?? "Kore Cloud checks every 15 minutes.") {
            HStack(spacing: MacTokens.space2) {
                SettingsButton(title: model.busy ? "Syncing…" : "Sync now", icon: "Refresh", disabled: model.busy) { Task { await model.syncNow() } }
                SettingsButton(title: "Disconnect", kind: .danger, disabled: model.busy) { Task { await model.disconnect() } }
            }
        }
        if let error = model.status?.lastError, !error.isEmpty {
            Text(error).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                .padding(.horizontal, MacTokens.space4)
        }
        CloudProblemLine(model: model).padding(.horizontal, MacTokens.space4)
        settings()
        SettingsNote(footer)
    }
}

extension CloudSyncDetail where Settings == EmptyView {
    init(title: String, model: CloudSyncModel<Status>, reads: String, feature: String, footer: String,
         @ViewBuilder connect: @escaping () -> Connect, @ViewBuilder summary: @escaping () -> Summary) {
        self.init(title: title, model: model, reads: reads, feature: feature, footer: footer, connect: connect, summary: summary) { EmptyView() }
    }
}

/// A text setting saved when the user is done (return, or leaving the
/// page), not on every key, so a half-typed folder never goes out.
struct SettingsCommitField: View {
    let value: String
    let placeholder: String
    var mono = false
    let commit: (String) -> Void
    @State private var text = ""

    var body: some View {
        SettingsTextField(placeholder: placeholder, text: $text, mono: mono, width: 240)
            .onSubmit { commit(text) }
            .onAppear { text = value }
            .onDisappear { if text != value { commit(text) } }
            .onChange(of: value) { _, new in text = new }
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
/// whether it is still importing, and when it last ran. `connected` names the account when there is one.
@MainActor func cloudCardStatus<Status: CloudSyncStatus>(_ model: CloudSyncModel<Status>, connected: String = "Connected") -> String {
    model.phase.label { status in
        if status.isImporting { return "Importing…" }
        return status.lastRun.map { "Synced \(RelativeDay.recency($0))" } ?? connected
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
                SettingsPill(text: status.isImporting ? "Importing" : "Connected", icon: status.isImporting ? nil : "Check")
            }
        } settings: {
            // A Worker before the settings sends none: nothing to set yet.
            if let settings = model.status?.settings { newNotes(settings) }
        }
    }

    /// Folder, file name, type and tags of the notes Kore Cloud writes from now on.
    @ViewBuilder private func newNotes(_ settings: ReadwiseCloud.Settings) -> some View {
        LabeledRow("Folder", "Where new notes land.") {
            SettingsCommitField(value: settings.folder, placeholder: "Vault root", mono: true) { text in Task { await model.save(.init(folder: text)) } }
        }
        LabeledRow("File name", "{title}, {category} and {author}; a / makes a subfolder. \(ReadwiseCloud.preview(settings))") {
            SettingsCommitField(value: settings.pattern, placeholder: ReadwiseCloud.Settings.defaults.pattern, mono: true) { text in Task { await model.save(.init(pattern: text)) } }
        }
        LabeledRow("Type", "The notes’ type, and their first tag.") {
            SettingsCommitField(value: settings.type, placeholder: ReadwiseCloud.Settings.defaults.type) { text in Task { await model.save(.init(type: text)) } }
        }
        LabeledRow("Tags", "More tags, comma separated.") {
            SettingsCommitField(value: settings.tags.joined(separator: ", "), placeholder: "None") { text in
                Task { await model.save(.init(tags: ConnectorPlacement.parseTags(text))) }
            }
        }
        SettingsNote("Changes reach the notes written from now on; notes already in your vault stay where they are.")
    }
}
