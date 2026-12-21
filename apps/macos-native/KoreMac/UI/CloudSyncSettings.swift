import AppKit
import SwiftUI

/// Settings > Connected apps, a source Kore Cloud syncs (X, Readwise): a note
/// while there is no Kore Cloud or one too old for it (`feature` words it),
/// `connect` until Kore Cloud has the account, then `summary`, the last run
/// with Sync now and Disconnect, what went wrong and `footer`. The same model
/// as the iPhone's sheet.
struct CloudSyncDetail<Status: CloudSyncStatus, Connect: View, Summary: View>: View {
    let title: String
    let model: CloudSyncModel<Status>
    let reads: String
    let feature: String
    let footer: String
    @ViewBuilder var connect: () -> Connect
    @ViewBuilder var summary: () -> Summary

    var body: some View {
        SettingsSection(title) {
            if model.access == nil {
                SettingsNote("Connect Kore Cloud first, in Settings, Sync: \(reads), also while this Mac sleeps.")
            } else if model.unsupported {
                SettingsNote("Your Kore Cloud is older than \(feature). Update it in Settings, Sync.")
            } else if model.status?.connected == true {
                connected
            } else {
                connect()
                CloudProblemLine(model: model).padding(.horizontal, MacTokens.space4).padding(.bottom, 14)
            }
        }
        .task { await model.refresh() }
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
        SettingsNote(footer)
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
/// and when it last did. `connected` names the account when there is one.
@MainActor func cloudCardStatus<Status: CloudSyncStatus>(_ model: CloudSyncModel<Status>, connected: String = "Connected") -> String {
    guard model.access != nil else { return "Needs Kore Cloud" }
    guard let status = model.status, status.connected else { return "Not connected" }
    if let last = status.lastRun { return "Synced \(RelativeDay.recency(last))" }
    return connected
}

/// Readwise highlights, which Kore Cloud brings in every 15 minutes: the
/// access token, then what came in, the last run, Sync now and Disconnect.
struct ReadwiseCloudDetail: View {
    let model: ReadwiseCloudModel
    @State private var token = ""

    var body: some View {
        CloudSyncDetail(title: "Readwise", model: model, reads: "your highlights are read there", feature: "Readwise sync",
                        footer: "Kore only adds. Highlights you edit or delete in a note stay as you left them; Disconnect keeps the notes in \(ReadwiseCloud.folder).") {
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
                SettingsPill(text: status.importing == true ? "Importing" : "Connected", icon: status.importing == true ? nil : "Check")
            }
        }
    }
}
