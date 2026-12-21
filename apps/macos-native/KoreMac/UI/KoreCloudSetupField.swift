import AppKit
import SwiftUI

/// Kore Cloud set up from this Mac, as Kore's agents-kore-cloud-field.tsx:
/// Set up Kore Cloud opens Cloudflare's token page, the token goes in, the
/// steps run with a line of progress, and this Mac joins the new Kore Cloud
/// at the end. Also asks for the token again when the Worker needs updating.
struct KoreCloudSetupField: View {
    let cloud: KoreCloudSync
    /// Updating the Worker of the owner entry, not setting one up.
    var updating: KoreAppCloud.Owner? = nil
    var onDone: () -> Void = {}
    var onCancel: (() -> Void)? = nil
    @Environment(MacSession.self) private var session
    @State private var phase: Phase = .off
    @State private var token = ""
    @State private var problem: String?

    enum Phase: Equatable { case off, token, working(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            switch phase {
            case .off:
                CloudflareRow(note: "Needs a free account.") {
                    SettingsButton(title: updating == nil ? "Set up Kore Cloud" : "Update Kore Cloud", kind: .primary) { begin() }
                }
            case .token:
                CloudflareRow(note: "Your free account.")
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    Step(n: 1) {
                        (Text("On the Cloudflare page that opened, pick your account and press ")
                         + Text("Create Token").fontWeight(.medium).foregroundStyle(MacTokens.text)
                         + Text(". The permissions are already filled in."))
                        SettingsButton(title: "Open it again", kind: .link) { openTokenPage() }
                    }
                    Step(n: 2) {
                        Text("Copy the token and paste it here. Kore keeps it in this Mac’s keychain, only to keep Kore Cloud up to date.")
                    }
                }
                HStack(spacing: MacTokens.space2) {
                    SettingsTextField(placeholder: "Cloudflare API token", text: $token, mono: true, width: 300, secure: true)
                        .onSubmit { activate() }
                    SettingsButton(title: "Continue", kind: .primary, disabled: token.trimmingCharacters(in: .whitespaces).isEmpty) { activate() }
                    SettingsButton(title: "Cancel") {
                        token = ""
                        problem = nil
                        if let onCancel { onCancel() } else { phase = .off }
                    }
                }
            case .working(let line):
                CloudflareRow(note: "Your free account.")
                HStack(spacing: MacTokens.space2) {
                    ProgressView().controlSize(.small)
                    Text(line + "…").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let problem {
                Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .onAppear { if onCancel != nil { phase = .token } }
    }

    private func openTokenPage() { NSWorkspace.shared.open(KoreCloudSetup.tokenPage) }

    private func begin() {
        problem = nil
        token = ""
        phase = .token
        openTokenPage()
    }

    private func activate() {
        guard let vault = session.store?.vault, !token.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let id = session.store?.vaultID, KoreCloudSync.isICloud(id) {
            problem = "This vault is in iCloud Drive. Kore Cloud syncs a folder on this Mac only: open one first."
            return
        }
        problem = nil
        phase = .working(KoreCloudSetup.Step.connecting.line)
        let pasted = token
        Task {
            do {
                if let updating {
                    try await KoreCloudSetup.update(updating, token: pasted, vault: vault)
                } else {
                    _ = try await KoreCloudSetup.activate(token: pasted, vault: vault) { phase = .working($0.line) }
                    if !cloud.connected {
                        phase = .working("Connecting this Mac")
                        try await cloud.connect(link: KoreAppCloud.pairingLink(for: vault.root))
                        session.resumeCloud()
                    }
                }
                token = ""
                phase = .off
                onDone()
            } catch {
                problem = error.localizedDescription
                phase = .token
            }
        }
    }

    private struct Step<Content: View>: View {
        let n: Int
        @ViewBuilder let content: Content

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text("\(n).").monospacedDigit().foregroundStyle(MacTokens.textMuted)
                VStack(alignment: .leading, spacing: MacTokens.space1) { content }
            }
            .font(MacTokens.font(MacTokens.textXs))
            .foregroundStyle(MacTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The Kore Cloud this Mac set up, once it is on (the field's `on` phase):
/// the connector address, a newer Worker to install, the way to an agent,
/// and Update service / Forget on this Mac.
struct KoreCloudOwnerRows: View {
    let cloud: KoreCloudSync
    let owner: KoreAppCloud.Owner
    let onForget: () -> Void
    @Environment(MacSession.self) private var session
    @AppStorage(SettingsSheet.pageKey) private var page = SettingsSheet.Page.sync.rawValue
    @State private var outdated = false
    @State private var updating = false
    @State private var asking = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            CloudflareRow(note: KoreAppCloud.connectorURL(owner), mono: true) {
                HStack(spacing: MacTokens.space2) {
                    SettingsButton(title: copied ? "Copied" : "Copy", icon: copied ? "Check" : "Copy") { copy() }
                    OnBadge()
                }
            }
            if asking {
                KoreCloudSetupField(cloud: cloud, updating: owner, onDone: { asking = false; outdated = false }, onCancel: { asking = false })
            } else {
                if updating {
                    HStack(spacing: MacTokens.space2) {
                        ProgressView().controlSize(.small)
                        Text("Updating Kore Cloud…").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                    }
                } else if outdated {
                    HStack(spacing: MacTokens.space3) {
                        Text("A newer Kore Cloud is ready. Paste your Cloudflare token once more and Kore keeps it up to date by itself from then on.")
                            .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        SettingsButton(title: "Update Kore Cloud", kind: .primary) { asking = true }
                    }
                }
                HStack(spacing: MacTokens.space3) {
                    Text("Claude, ChatGPT and Grok connect to it from Connect Agents.")
                        .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    Spacer(minLength: 0)
                    SettingsButton(title: "Add Kore to an agent") { page = SettingsSheet.Page.agents.rawValue }
                }
                HStack(spacing: MacTokens.space4) {
                    SettingsButton(title: "Update service", kind: .link) { asking = true }
                    SettingsButton(title: "Forget on this Mac", kind: .link) {
                        KoreAppCloud.forget()
                        onForget()
                    }
                }
            }
        }
        .task(id: owner.url) { await refresh() }
    }

    /// Tauri's refreshKoreCloudWorker: install the latest Worker with
    /// the kept token, or ask for the token when none was kept or Cloudflare
    /// refused it. A passing failure asks nothing: the next visit tries again.
    private func refresh() async {
        guard let running = await KoreCloudSetup.running(owner.url),
              KoreCloudSetup.isOutdated(running.version, latest: await KoreCloudSetup.latest()?.version),
              let vault = session.store?.vault else { return }
        guard owner.token?.isEmpty == false else { outdated = true; return }
        updating = true
        do { try await KoreCloudSetup.update(owner, vault: vault) } catch { outdated = (error as? KoreCloudSetup.Failure)?.transient != true }
        updating = false
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(KoreAppCloud.connectorURL(owner), forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }

    private struct OnBadge: View {
        var body: some View {
            HStack(spacing: 4) {
                KoreIcon(name: "Check", size: 12)
                Text("On").font(MacTokens.font(MacTokens.text2xs, .medium))
            }
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(MacTokens.surfaceActive))
        }
    }
}

/// Where Kore Cloud runs: Cloudflare's mark in a tile, a one-line note (the
/// connector address once it is on), the state's control on the right.
struct CloudflareRow<Trailing: View>: View {
    let note: String
    var mono = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            Image("MarkCloudflare").resizable().renderingMode(.template).aspectRatio(contentMode: .fit)
                .frame(width: 18, height: 18)
                .foregroundStyle(MacTokens.text)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surfaceActive))
            VStack(alignment: .leading, spacing: 1) {
                Text("Cloudflare").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                Text(note).font(mono ? .system(size: 11, design: .monospaced) : MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textMuted)
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(note)
            }
            Spacer(minLength: MacTokens.space3)
            trailing
        }
    }
}

extension CloudflareRow where Trailing == EmptyView {
    init(note: String, mono: Bool = false) {
        self.init(note: note, mono: mono) { EmptyView() }
    }
}
