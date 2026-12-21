import SwiftUI

// The pieces every source sheet of Connected apps shares: the access-token
// form (Granola on this device, Readwise on Kore Cloud) and the connected
// half of a source that Kore Cloud syncs (X, Readwise).

/// The sheet of a source Kore Cloud syncs: a note while there is no Kore
/// Cloud (or one too old for it, which answers 404), what it is waiting for
/// while Kore Cloud has not answered, else `connected` or
/// `connect` as Kore Cloud says. `reads` and `feature` word the notes.
struct CloudSourceSheet<Status: CloudSyncStatus, Connected: View, Connect: View>: View {
    let title: String
    let model: CloudSyncModel<Status>
    let reads: String
    let feature: String
    @ViewBuilder var connected: () -> Connected
    @ViewBuilder var connect: () -> Connect
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                switch model.phase {
                case .noCloud:
                    SheetNote(text: "Connect Kore Cloud first, in Settings, Sync: \(reads), also while your iPhone sleeps.")
                case .outdated:
                    SheetNote(text: "Your Kore Cloud is older than \(feature). Update it from your Mac, in Settings, Sync.")
                case .checking:
                    ProgressView().frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                case .unreachable(let problem):
                    Section {
                        ProblemLine(text: problem)
                        Button { Task { await model.refresh() } } label: {
                            Text("Try again")
                                .font(.kore(.control))
                                .foregroundStyle(Color(token: Tokens.accent))
                                .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
                        }
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("cloud-source-retry")
                    }
                    .listRowSeparator(.hidden)
                case .on:
                    connected()
                case .off:
                    connect()
                }
            }
            .font(.kore(.row))
            .koreList()
            // A scroll puts the keyboard away, so the rows under it can be reached.
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(title)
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
        .task(id: model.status?.isImporting) { await model.followImport() }
    }
}

/// Paste a token, Connect, and a way to get one. `extra` sits between the
/// field and the button (Granola's "Import past items"). `connect` answers
/// whether it worked; the field empties when it did.
struct TokenConnectForm<Extra: View>: View {
    let source: String
    let tokenLabel: String
    let tokenNoun: String
    let tokenURL: URL
    let footer: String
    let busy: Bool
    let problem: String?
    let connect: (String) async -> Bool
    @ViewBuilder var extra: () -> Extra
    @State private var token = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            HStack(spacing: Tokens.space3) {
                Text(tokenLabel)
                SecureField("Paste here", text: $token)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(start)
                    .accessibilityIdentifier("connector-token")
                    .accessibilityLabel("\(source) \(tokenLabel)")
            }
            .frame(minHeight: KoreLayout.rowSingle)
        } footer: {
            Text(footer).font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
        extra()
        Section {
            if let problem { ProblemLine(text: problem) }
            SheetPrimaryButton(title: busy ? "Checking…" : "Connect",
                               disabled: busy || token.trimmingCharacters(in: .whitespaces).isEmpty, action: start)
                .accessibilityIdentifier("connector-connect")
            Button { openURL(tokenURL) } label: {
                Text("Get \(tokenNoun)")
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .listRowBackground(Color.clear)
        }
        .listRowSeparator(.hidden)
    }

    private func start() {
        guard !busy, !token.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { if await connect(token) { token = "" } }
    }
}

extension TokenConnectForm where Extra == EmptyView {
    init(source: String, tokenLabel: String, tokenNoun: String, tokenURL: URL, footer: String, busy: Bool, problem: String?,
         connect: @escaping (String) async -> Bool) {
        self.init(source: source, tokenLabel: tokenLabel, tokenNoun: tokenNoun, tokenURL: tokenURL, footer: footer,
                  busy: busy, problem: problem, connect: connect) { EmptyView() }
    }
}

/// A source Kore Cloud syncs, once connected: `summary` (the account, what
/// came in), Sync now with how the last run went, the run's error, the
/// source's own `settings`, and Disconnect with its confirmation. `id`
/// prefixes the elements' identifiers.
struct CloudSyncControls<Status: CloudSyncStatus, Summary: View, Settings: View>: View {
    let model: CloudSyncModel<Status>
    let source: String
    let id: String
    let runLine: String
    let disconnectMessage: String
    let disconnectFooter: String
    @ViewBuilder var summary: () -> Summary
    @ViewBuilder var settings: () -> Settings
    @State private var confirmDisconnect = false

    var body: some View {
        Section {
            summary()
            Button { Task { await model.syncNow() } } label: {
                HStack(spacing: Tokens.space3) {
                    Text(model.syncing ? "Syncing…" : "Sync now").foregroundStyle(Color(token: Tokens.accent))
                    Spacer()
                    if model.syncing { ProgressView() }
                }
                .frame(minHeight: KoreLayout.rowSingle)
                .contentShape(Rectangle())
            }
            .disabled(model.syncing)
            .accessibilityIdentifier("\(id)-sync-now")
        } footer: {
            Text(runLine).font(.kore(.secondary)).accessibilityIdentifier("\(id)-status")
        }
        .listRowSeparator(.hidden)
        if let error = model.status?.lastError, !error.isEmpty {
            Section { ProblemLine(text: error) }
        }
        if let problem = model.problem {
            Section { ProblemLine(text: problem) }
        }
        settings()
        Section {
            Button(role: .destructive) { confirmDisconnect = true } label: {
                Text("Disconnect")
                    .foregroundStyle(Color(token: Tokens.destructive))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("\(id)-disconnect")
            .confirmationDialog("Disconnect \(source)?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
            } message: {
                Text(disconnectMessage)
            }
        } footer: {
            Text(disconnectFooter).font(.kore(.secondary))
        }
        .listRowSeparator(.hidden)
    }
}

extension CloudSyncControls where Settings == EmptyView {
    init(model: CloudSyncModel<Status>, source: String, id: String, runLine: String, disconnectMessage: String, disconnectFooter: String,
         @ViewBuilder summary: @escaping () -> Summary) {
        self.init(model: model, source: source, id: id, runLine: runLine, disconnectMessage: disconnectMessage,
                  disconnectFooter: disconnectFooter, summary: summary) { EmptyView() }
    }
}

/// What went wrong, in the status ink, on the list's own background.
struct ProblemLine: View {
    let text: String

    var body: some View {
        Text(text).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive))
            .listRowBackground(Color.clear)
    }
}

/// A sheet's line when its source can't be reached yet (no Kore Cloud, an old one).
struct SheetNote: View {
    let text: String

    var body: some View {
        Section { Text(text).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)) }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// A source's real logo, in a round tile.
struct ConnectorLogo: View {
    let asset: String
    var size: CGFloat = 32

    var body: some View {
        Image(asset)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A sheet's one accent pill on a clear row, full width: Connect, Move to
/// Kore Cloud, Apply. A spinner leads the title while `working`.
struct SheetPrimaryButton: View {
    let title: String
    var working = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space2) {
                if working { ProgressView().tint(Color(token: Tokens.textOnAccent)) }
                Text(title)
            }
            .font(.kore(.control, .medium))
            .foregroundStyle(Color(token: Tokens.textOnAccent))
            .frame(maxWidth: .infinity, minHeight: KoreLayout.target)
            .background(Capsule().fill(Color(token: Tokens.accentFill)).opacity(disabled ? 0.4 : 1))
        }
        .buttonStyle(PressScaleStyle())
        .disabled(disabled)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: Tokens.space2, leading: 0, bottom: Tokens.space2, trailing: 0))
    }
}
