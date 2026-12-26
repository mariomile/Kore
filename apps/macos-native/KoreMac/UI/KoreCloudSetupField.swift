import AppKit
import SwiftUI

/// Kore Cloud set up from this Mac, on the Kore Cloud card: Cloudflare's
/// token page opens, the token goes in, the steps run with a line of
/// progress, and this Mac joins the new Kore Cloud at the end. Also asks for
/// the token again when the Worker needs updating.
struct KoreCloudSetupField: View {
    let cloud: KoreCloudSync
    /// Updating the Worker of the owner entry, not setting one up.
    var updating: KoreAppCloud.Owner? = nil
    let onDone: () -> Void
    let onCancel: () -> Void
    @Environment(MacSession.self) private var session
    @State private var token = ""
    /// The step under way, once the token is in.
    @State private var working: String?
    @State private var problem: String?

    var body: some View {
        SettingsForm {
            if let working {
                HStack(spacing: MacTokens.space2) {
                    ProgressView().controlSize(.small)
                    Text(working + "…").font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                }
                .frame(minHeight: MacTokens.rowSingle)
                .accessibilityElement(children: .combine)
            } else {
                Step(number: 1) {
                    (Text("On the Cloudflare page that opened, pick your account and press ")
                     + Text("Create Token").foregroundStyle(MacTokens.text)
                     + Text(". The permissions are already filled in."))
                    SettingsButton(title: "Open it again", kind: .link) { Self.openTokenPage() }
                }
                Step(number: 2) {
                    Text("Copy the token and paste it here. Kore keeps it in this Mac’s keychain, only to keep Kore Cloud up to date.")
                }
                HStack(spacing: MacTokens.space2) {
                    SettingsTextField(placeholder: "Cloudflare API token", text: $token, mono: true, width: 300, secure: true)
                        .onSubmit { activate() }
                    SettingsButton(title: "Continue", kind: .primary, disabled: token.trimmingCharacters(in: .whitespaces).isEmpty) { activate() }
                    SettingsButton(title: "Cancel", kind: .quiet, action: onCancel)
                }
            }
            if let problem {
                Text(problem).font(MacTokens.secondary).foregroundStyle(MacTokens.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    /// Cloudflare's page for a new token: whoever shows these steps opens it with the same click.
    static func openTokenPage() { NSWorkspace.shared.open(KoreCloudSetup.tokenPage) }

    private func activate() {
        guard let vault = session.store?.vault, !token.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let id = session.store?.vaultID, KoreCloudSync.isICloud(id) {
            problem = "This vault is in iCloud Drive. Kore Cloud syncs a folder on this Mac only: open one first."
            return
        }
        problem = nil
        working = KoreCloudSetup.Step.connecting.line
        let pasted = token
        Task {
            do {
                if let updating {
                    try await KoreCloudSetup.update(updating, token: pasted, vault: vault)
                } else {
                    _ = try await KoreCloudSetup.activate(token: pasted, vault: vault) { working = $0.line }
                    if !cloud.connected {
                        working = "Connecting this Mac"
                        try await cloud.connect(link: KoreAppCloud.pairingLink(for: vault.root))
                        session.resumeCloud()
                    }
                }
                token = ""
                working = nil
                onDone()
            } catch {
                problem = error.localizedDescription
                working = nil
            }
        }
    }

    private struct Step<Content: View>: View {
        let number: Int
        @ViewBuilder let content: Content

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text("\(number).").monospacedDigit().foregroundStyle(MacTokens.textMuted)
                VStack(alignment: .leading, spacing: 0) { content }
            }
            .font(MacTokens.secondary)
            .foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The Kore Cloud this Mac set up, once it is on:
/// the way to an agent, and the Worker in the user's own Cloudflare.
struct KoreCloudOwnerRows: View {
    let cloud: KoreCloudSync
    let owner: KoreAppCloud.Owner
    let onForget: () -> Void
    @Environment(MacSession.self) private var session
    @AppStorage(SettingsSheet.pageKey) private var page = SettingsSheet.Page.sync.rawValue
    @State private var outdated = false
    @State private var updating = false
    @State private var asking = false

    var body: some View {
        Group {
            LabeledRow("Claude, ChatGPT and Grok") {
                SettingsButton(title: "Add Kore to an agent") { page = SettingsSheet.Page.agents.rawValue }
            }
            LabeledRow("Cloudflare service", service) {
                HStack(spacing: MacTokens.space2) {
                    SettingsButton(title: updating ? "Updating…" : "Update", kind: outdated ? .primary : .soft, working: updating, disabled: asking) { asking = true; KoreCloudSetupField.openTokenPage() }
                    SettingsButton(title: "Forget on this Mac", kind: .soft) {
                        KoreAppCloud.forget()
                        onForget()
                    }
                }
            }
            if asking {
                KoreCloudSetupField(cloud: cloud, updating: owner, onDone: { asking = false; outdated = false }, onCancel: { asking = false })
            }
        }
        .task(id: owner.url) { await refresh() }
    }

    private var service: String {
        outdated ? "A newer one is ready. Paste your Cloudflare token once more, and Kore keeps it up to date from then on." : "Runs in your own account."
    }

    /// Installs the latest Worker with the kept token, or asks for the token
    /// when none was kept or Cloudflare refused it. A passing failure asks
    /// nothing: the next visit tries again.
    private func refresh() async {
        guard let running = await KoreCloudSetup.running(owner.url),
              KoreCloudSetup.isOutdated(running.version, latest: await KoreCloudSetup.latest()?.version),
              let vault = session.store?.vault else { return }
        guard owner.token?.isEmpty == false else { outdated = true; return }
        updating = true
        do { try await KoreCloudSetup.update(owner, vault: vault) } catch { outdated = (error as? KoreCloudSetup.Failure)?.transient != true }
        updating = false
    }
}
