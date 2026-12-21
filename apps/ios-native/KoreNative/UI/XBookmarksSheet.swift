import SwiftUI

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
        KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoX", size: KoreLayout.glyphSlot)), title: "X", accessory: .valueChevron(model.phase.label { $0.username.map { "@" + $0 } ?? "Connected" }))
            .padding(.horizontal, Tokens.rowPadding)
            .accessibilityElement(children: .combine)
    }
}

/// The X sheet: connect with the X developer app's Client ID (X then asks in
/// the browser and comes back to Kore Cloud), or, once connected, who, how
/// many posts, the last run, Sync now and Disconnect.
struct XBookmarksSheet: View {
    let model: XBookmarksModel
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var clientId = ""
    @State private var copied = false

    var body: some View {
        CloudSourceSheet(title: "X", model: model, reads: "the bookmarks are read there", feature: "X bookmarks") {
            connected
        } connect: {
            connect
        }
        // Back from X's page in the browser: the sign-in may be done.
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.refresh() } } }
    }

    /// X lends its API only to an app of the user's own: four steps, once,
    /// each with what it needs right under it.
    @ViewBuilder private var connect: some View {
        Section {
            Button { openURL(XBookmarks.developerPortal) } label: {
                XStep(number: 1, title: "Create an app on X’s developer portal", detail: "developer.x.com, signed in with your X account.", link: true)
            }
            .accessibilityIdentifier("x-step-portal")
            XStep(number: 2, title: "Make it a Native App and add this callback URL",
                  detail: "User authentication settings: type Native App (a public client), read permission, and the address below.")
            if let callback = model.callbackURL {
                Button {
                    UIPasteboard.general.string = callback
                    copied = true
                } label: {
                    KoreRow(title: "Callback URL", subtitle: callback, trailingView: AnyView(
                        KoreIcon(name: copied ? "Check" : "Copy", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    ))
                }
                .padding(.leading, XStep.indent)
                .accessibilityIdentifier("x-callback")
            }
            XStep(number: 3, title: "Add credits and set a spending cap", detail: "X charges for each post it reads. A cap keeps the bill where you want it.")
            XStep(number: 4, title: "Paste the app’s Client ID", detail: "Keys and tokens, OAuth 2.0 Client ID.")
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
            .padding(.leading, XStep.indent)
        } header: {
            Text("Four steps, once").font(.kore(.secondary))
        } footer: {
            Text("Then X asks you once, in Safari, to allow Kore. Kore Cloud reads your bookmarks every 15 minutes.")
                .font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
        Section {
            if let problem = model.problem { ProblemLine(text: problem) }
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
        }
        .listRowSeparator(.hidden)
    }

    @ViewBuilder private var connected: some View {
        let status = model.status ?? .off
        CloudSyncControls(model: model, source: "X", id: "x", runLine: status.runLine,
                          disconnectMessage: "Kore Cloud forgets your X account and stops reading bookmarks. Notes already in Input/X stay.",
                          disconnectFooter: "Removing a bookmark on X leaves its note as it is.") {
            KoreRow(leading: AnyView(ConnectorLogo(asset: "LogoX", size: KoreLayout.glyphSlot)), title: status.username.map { "@" + $0 } ?? "X account",
                    subtitle: status.savedLine ?? "No posts saved yet")
        } settings: {
            ConnectorShapeSections(model: model, id: "x")
        }
    }

    private func start() {
        Task { if let page = await model.connect(clientId: clientId, clientSecret: "") { openURL(page) } }
    }
}

/// One step of connecting X: its number in a round tile, what to do, and where.
private struct XStep: View {
    let number: Int
    let title: String
    let detail: String
    var link = false
    /// Where a step's text starts: what a step asks for lines up under it.
    static let indent = KoreLayout.glyphSlot + KoreLayout.glyphGap

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.space3) {
            Text("\(number)")
                .font(.kore(.secondary, .semibold))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(width: KoreLayout.glyphSlot, height: KoreLayout.glyphSlot)
                .background(Circle().fill(Color(token: Tokens.surfaceHover)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color(token: link ? Tokens.accent : Tokens.text))
                Text(detail).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Tokens.space2)
        .frame(minHeight: KoreLayout.rowSingle)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
