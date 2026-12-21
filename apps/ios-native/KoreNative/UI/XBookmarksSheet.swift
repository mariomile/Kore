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
        if model.asksForClientId {
            ownApp
        } else {
            note("Each post you bookmark on X becomes a note in Input/X. X asks you once, in Safari, to allow Kore.")
        }
        Section {
            problemLine
            let ready = !model.busy && (!model.asksForClientId || !clientId.trimmingCharacters(in: .whitespaces).isEmpty)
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
            if model.asksForClientId {
                Button { openURL(XBookmarks.developerPortal) } label: {
                    Text("Open X’s developer portal")
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.accent))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listRowSeparator(.hidden)
    }

    /// The user's own X app: its Client ID, and the callback URL to give it.
    @ViewBuilder private var ownApp: some View {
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
