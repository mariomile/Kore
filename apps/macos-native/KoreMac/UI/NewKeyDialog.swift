import AppKit
import SwiftUI

/// "Make a new key?", on the Mac that made this Kore Cloud: the old key stops
/// working, and the apps already let in leave only if asked to.
struct NewKeyDialog: View {
    let owner: KoreAppCloud.Owner
    let cloud: KoreCloudSync
    let done: () -> Void
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @Environment(\.koreDialogGuard) private var guardian
    @State private var disconnects = false
    @State private var token = ""
    /// Cloudflare's token isn't kept here, or it was refused.
    @State private var asksToken: Bool
    @State private var working = false
    @State private var problem: String?

    init(owner: KoreAppCloud.Owner, cloud: KoreCloudSync, done: @escaping () -> Void) {
        self.owner = owner
        self.cloud = cloud
        self.done = done
        _asksToken = State(initialValue: owner.token?.isEmpty != false)
    }

    private var apps: [ConnectedAgent] { ConnectedAgent.rows(cloud.agents) }
    private var usableToken: String { asksToken ? token.trimmingCharacters(in: .whitespacesAndNewlines) : owner.token ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space5) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Make a new key?").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text("The old key stops working right away. Your devices stay connected. Lost one? Remove it in Sync.")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !apps.isEmpty {
                AgentDialogCard {
                    HStack(spacing: MacTokens.space3) {
                        SettingsLabel(title: "Disconnect cloud apps too", detail: "\(apps.map(\.name).formatted(.list(type: .and))) will have to ask again")
                        Spacer(minLength: 0)
                        SettingsKnob("Disconnect cloud apps too", isOn: $disconnects)
                    }
                    .padding(.horizontal, MacTokens.space3).padding(.vertical, MacTokens.space2)
                }
            }
            if asksToken { tokenField }
            if let problem { AgentDialogProblem(text: problem) }
            HStack(spacing: MacTokens.space2) {
                AgentDialogButton(title: "Cancel", kind: .plain) { dismiss() }
                    .disabled(working)
                AgentDialogButton(title: working ? "Making it…" : disconnects ? "New key and disconnect" : "New key", kind: .danger, working: working, action: run)
                    .disabled(usableToken.isEmpty)
                    .opacity(usableToken.isEmpty ? 0.5 : 1)
                    .accessibilityIdentifier("new-key-confirm")
            }
        }
        .padding(MacTokens.space6)
        .frame(width: 400)
        // Half-way through, the dialog is what says how it ended.
        .onAppear { guardian.shouldClose = { !working } }
        .onDisappear { guardian.shouldClose = nil }
    }

    private var tokenField: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack {
                Text("Cloudflare makes the change: paste your token.").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                Spacer()
                SettingsButton(title: "Get one", kind: .link) { NSWorkspace.shared.open(KoreCloudSetup.tokenPage) }
            }
            SettingsTextField(placeholder: "Cloudflare API token", text: $token, mono: true, width: 352, secure: true)
        }
    }

    private func run() {
        let disconnects = disconnects, token = usableToken
        Task {
            working = true
            problem = nil
            do {
                _ = try await KoreCloudSetup.replaceKey(owner, token: token)
                if disconnects { try await disconnectAll() }
                session.notify("New key made. The old one no longer works.", seconds: 5)
                working = false
                done()
            } catch {
                problem = error.localizedDescription
                asksToken = asksToken || (error as? KoreCloudSetup.Failure)?.transient == false
            }
            working = false
        }
    }

    /// Asked again: an app may have come in since the page read them.
    private func disconnectAll() async throws {
        guard let client = cloud.client else { return }
        for grant in try await client.agents() { try await client.disconnect(grant) }
    }
}
