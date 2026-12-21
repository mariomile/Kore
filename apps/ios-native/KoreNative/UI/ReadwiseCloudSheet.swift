import SwiftUI

/// Readwise in Connected apps: Kore Cloud brings the highlights in
/// (`ReadwiseCloud`), so the row and its sheet only hand over the token and
/// say how the sync is doing.
struct ReadwiseCloudRow: View {
    @State private var model = ReadwiseCloudModel()

    var body: some View {
        SheetRow {
            KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoReadwise", size: KoreLayout.glyphSlot)), title: "Readwise",
                    accessory: .valueChevron(ReadwiseCloud.rowValue(access: model.access, status: model.status)))
                .padding(.horizontal, Tokens.rowPadding)
                .accessibilityElement(children: .combine)
        } sheet: {
            ReadwiseCloudSheet(model: model)
        }
        .buttonStyle(KorePressStyle())
        .accessibilityIdentifier("connector-readwise")
        .task { await model.refresh() }
    }
}

/// Paste the Readwise access token; once Kore Cloud has it, what came in,
/// the last run, Sync now and Disconnect.
struct ReadwiseCloudSheet: View {
    let model: ReadwiseCloudModel

    var body: some View {
        CloudSourceSheet(title: "Readwise", model: model, reads: "your highlights are read there", feature: "Readwise sync") {
            let status = model.status ?? .off
            CloudSyncControls(model: model, source: "Readwise", id: "readwise", runLine: status.runLine,
                              disconnectMessage: "Kore Cloud forgets the access token and stops reading Readwise. Notes already in \(ReadwiseCloud.folder) stay.",
                              disconnectFooter: "Kore only adds. Highlights you edit or delete in a note stay as you left them.") {
                KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoReadwise", size: KoreLayout.glyphSlot)), title: status.scheduleLine,
                        subtitle: status.notesLine ?? "No highlights yet")
            } settings: {
                ConnectorShapeSections(model: model, id: "readwise")
            }
        } connect: {
            TokenConnectForm(source: "Readwise", tokenLabel: "Access token", tokenNoun: "access token", tokenURL: ReadwiseCloud.tokenPage,
                             footer: "Kore Cloud reads your Readwise library every 15 minutes, also while your devices sleep, and writes one note per book or article in \(ReadwiseCloud.folder).",
                             busy: model.busy, problem: model.problem) { await model.connect(token: $0) }
        }
    }
}
