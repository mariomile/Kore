import SwiftUI

/// Granola in Connected apps. With Kore Cloud, Kore Cloud brings the
/// meetings in (`GranolaCloud`) and the row opens its sheet; without one (or
/// with one too old for Granola) the row is this iPhone's own connector, as
/// before (`ConnectorSheet`).
struct GranolaRow: View {
    @State private var model = GranolaCloudModel()
    private let sync = ConnectorSync.shared

    var body: some View {
        SheetRow {
            KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoGranola", size: KoreLayout.glyphSlot)), title: "Granola",
                    accessory: .valueChevron(onCloud ? GranolaCloud.rowValue(status: model.status) : deviceValue))
                .padding(.horizontal, Tokens.rowPadding)
                .accessibilityElement(children: .combine)
        } sheet: {
            if onCloud { GranolaCloudSheet(model: model) } else { ConnectorSheet(id: .granola) }
        }
        .buttonStyle(KorePressStyle())
        .accessibilityIdentifier("connector-granola")
        .task { await model.refresh() }
    }

    private var onCloud: Bool { model.access != nil && !model.unsupported }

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
    private let sync = ConnectorSync.shared

    var body: some View {
        CloudSourceSheet(title: "Granola", model: model, reads: "your meetings are read there", feature: "Granola sync") {
            let status = model.status ?? .off
            CloudSyncControls(model: model, source: "Granola", id: "granola", runLine: status.runLine,
                              disconnectMessage: "Kore Cloud forgets the API key and stops reading Granola. Meeting notes already in your vault stay.",
                              disconnectFooter: "Kore only adds. Meeting notes you edit stay as you left them.") {
                KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoGranola", size: KoreLayout.glyphSlot)),
                        title: "Every 15 minutes · \(status.settings?.folder ?? ConnectorDef.granola.defaultFolder)",
                        subtitle: status.notesLine ?? "No meetings yet")
            } settings: {
                ConnectorShapeSections(model: model, id: "granola")
            }
        } connect: {
            if let token = ConnectorSettingsStore.token(.granola) { move(token) } else { paste }
        }
    }

    /// This iPhone already syncs Granola: Kore Cloud takes over with the same
    /// key and the vault's layout, and this iPhone stops.
    @ViewBuilder private func move(_ token: String) -> some View {
        Section {
            if let problem = model.problem { ProblemLine(text: problem) }
            Button { Task { _ = await model.connect(token: token, device: sync.current(.granola)) } } label: {
                Text(model.busy ? "Moving…" : "Move Granola to Kore Cloud")
                    .font(.kore(.control, .medium))
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                    .background(Capsule().fill(Color(token: Tokens.accentFill)).opacity(model.busy ? 0.4 : 1))
            }
            .buttonStyle(PressScaleStyle())
            .disabled(model.busy)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Tokens.space2, leading: 0, bottom: Tokens.space2, trailing: 0))
            .accessibilityIdentifier("granola-move")
        } footer: {
            Text("Kore Cloud reads Granola every 15 minutes, also while your devices sleep, into the same folder with the same names. This iPhone then stops syncing Granola, so no meeting lands twice.")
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
