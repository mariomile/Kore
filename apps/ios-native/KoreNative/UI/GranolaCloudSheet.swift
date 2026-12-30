import SwiftUI

/// Granola in Connected apps. Once Kore Cloud answers for Granola, Kore
/// Cloud brings the meetings in (`GranolaCloud`) and the row opens its sheet;
/// without one (too old for Granola, or not answering) the row is this
/// iPhone's own connector, as before (`ConnectorSheet`).
struct GranolaRow: View {
    @State private var model = GranolaCloudModel()
    private let sync = ConnectorSync.shared

    var body: some View {
        SheetRow {
            KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoGranola", size: KoreLayout.glyphSlot)), title: "Granola",
                    accessory: .valueChevron(model.answered ? model.phase.label { $0.rowValue } : deviceValue))
                .padding(.horizontal, Tokens.rowPadding)
                .accessibilityElement(children: .combine)
        } sheet: {
            if model.answered { GranolaCloudSheet(model: model) } else { ConnectorSheet(id: .granola) }
        }
        .buttonStyle(KorePressStyle())
        .accessibilityIdentifier("connector-granola")
        .task { await model.refresh() }
    }

    private var deviceValue: String {
        guard sync.connected.contains(.granola) else { return "Not connected" }
        let s = sync.current(.granola)
        return s.enabled ? s.syncEvery.label : "Off"
    }
}

/// Hand the Granola key to Kore Cloud (the one this iPhone already holds, in
/// one tap, or a pasted one); once Kore Cloud has it, the meetings so far,
/// the last run, Sync now, the settings block and Disconnect.
struct GranolaCloudSheet: View {
    let model: GranolaCloudModel
    @Environment(VaultStore.self) private var store
    private let sync = ConnectorSync.shared
    /// The key this iPhone's own connector holds, read once from the keychain.
    @State private var deviceKey = ConnectorSettingsStore.token(.granola)

    var body: some View {
        CloudSourceSheet(title: "Granola", model: model, reads: "your meetings are read there", feature: "Granola sync") {
            let status = model.status ?? .off
            CloudSyncControls(model: model, source: "Granola", id: "granola", runLine: status.runLine,
                              disconnectMessage: "Kore Cloud forgets the API key and stops reading Granola. Meeting notes already in your vault stay.",
                              disconnectFooter: "Kore only adds. Meeting notes you edit stay as you left them.") {
                KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoGranola", size: KoreLayout.glyphSlot)),
                        title: status.scheduleLine,
                        subtitle: status.meetingsLine(in: store))
            } settings: {
                ConnectorShapeSections(model: model, id: "granola")
            }
        } connect: {
            if let deviceKey { move(deviceKey) } else { paste }
        }
    }

    /// This iPhone already syncs Granola: Kore Cloud takes over with the same
    /// key and the vault's layout, and this iPhone stops.
    @ViewBuilder private func move(_ token: String) -> some View {
        Section {
            if let problem = model.problem { ProblemLine(text: problem) }
            SheetPrimaryButton(title: model.busy ? "Moving…" : "Move Granola to Kore Cloud", working: model.busy, disabled: model.busy) {
                Task { if await model.connect(token: token, device: sync.current(.granola)) { deviceKey = nil } }
            }
            .accessibilityIdentifier("granola-move")
        } footer: {
            Text("Kore Cloud reads Granola every 15 minutes, also while your devices sleep, into the same folder with the same names and sections. Past meetings this vault doesn’t have come in too. This iPhone then stops syncing Granola, so no meeting lands twice.")
                .font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }

    private var paste: some View {
        TokenConnectForm(source: "Granola", tokenLabel: ConnectorDef.granola.tokenLabel, tokenNoun: ConnectorDef.granola.tokenNoun,
                         tokenURL: ConnectorDef.granola.tokenURL,
                         footer: "Kore Cloud reads Granola every 15 minutes, also while your devices sleep, and writes one note per meeting.",
                         busy: model.busy, problem: model.problem) { await model.connect(token: $0, device: sync.current(.granola)) }
    }
}
