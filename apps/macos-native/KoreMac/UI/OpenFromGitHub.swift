import AppKit
import SwiftUI

/// Open from GitHub (open-from-github-card.tsx): a repository, a token (or
/// the sign-in this Mac has) and where to save it, on the first page and in
/// a dialog from the File menu.
struct OpenFromGitHubForm: View {
    let cancel: () -> Void
    @Environment(MacSession.self) private var session
    @AppStorage("kore.mac.vaultsFolder") private var pickedParent = ""
    @State private var repo = ""
    @State private var token = ""
    @State private var usesSaved = GitHubAuth.saved != nil
    @State private var pending = false
    @State private var error: String?
    /// The public repository that waits for a yes.
    @State private var publicRepo: String?

    private var ref: GitHubRepoRef? { GitHubAPI.parseRepo(repo) }
    private var typed: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canOpen: Bool { ref != nil && (usesSaved || !typed.isEmpty) && !pending }
    private var parent: URL {
        pickedParent.isEmpty ? .documentsDirectory : URL(fileURLWithPath: pickedParent, isDirectory: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            field("Repository") {
                SettingsTextField(placeholder: "owner/repo", text: $repo, width: nil)
                    .onSubmit { open() }
                    .accessibilityIdentifier("github.openRepo")
            }
            if usesSaved {
                HStack(spacing: MacTokens.space1) {
                    note("Uses the GitHub sign-in saved on this Mac.")
                    SettingsButton(title: "Use another", kind: .link) { usesSaved = false }
                }
            } else {
                field("Token", action: "Get a token", { NSWorkspace.shared.open(GitHubEndpoints.newTokenURL(owner: ref?.owner, name: ref?.name) ?? GitHubEndpoints.tokensURL) }) {
                    SettingsTextField(placeholder: "github_pat_…", text: $token, mono: true, width: nil, secure: true)
                        .onSubmit { open() }
                        .accessibilityIdentifier("github.openToken")
                    note("Fine-grained, with Contents read and write.")
                }
            }
            if let ref {
                HStack(spacing: MacTokens.space1) {
                    note("Saved to \((folder(ref).path as NSString).abbreviatingWithTildeInPath)").lineLimit(1).truncationMode(.middle)
                    SettingsButton(title: "Change", kind: .link, action: chooseParent)
                }
            }
            if let publicRepo {
                HStack(alignment: .firstTextBaseline, spacing: MacTokens.space3) {
                    Text("\(publicRepo) is public. Anyone can read the notes Kore syncs there, including ones marked private.")
                        .font(MacTokens.meta).foregroundStyle(MacTokens.destructive).fixedSize(horizontal: false, vertical: true)
                    SettingsButton(title: "Open anyway", kind: .danger) { open(allowPublic: true) }
                }
            }
            if let error {
                Text(error).font(MacTokens.meta).foregroundStyle(MacTokens.destructive).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel", action: cancel)
                SettingsButton(title: pending ? "Downloading…" : "Open", kind: .primary, working: pending, disabled: !canOpen) { open() }
                    .accessibilityIdentifier("github.open")
            }
        }
        .disabled(pending)
        .onChange(of: repo) { error = nil; publicRepo = nil }
        .onChange(of: token) { error = nil }
    }

    private func note(_ words: String) -> some View {
        Text(words).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
    }

    private func field(_ title: String, action: String? = nil, _ act: @escaping () -> Void = {}, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack {
                Text(title).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
                Spacer()
                if let action { SettingsButton(title: action, kind: .link, action: act) }
            }
            content()
        }
    }

    private func folder(_ ref: GitHubRepoRef) -> URL { parent.appending(path: ref.name, directoryHint: .isDirectory) }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = parent
        panel.message = "Choose where to save the vault"
        if panel.runModal() == .OK, let url = panel.url { pickedParent = url.path }
    }

    private func open(allowPublic: Bool = false) {
        guard canOpen, let ref else { return }
        let folder = folder(ref)
        guard session.acceptsICloud(folder) else { return }
        pending = true
        error = nil
        publicRepo = nil
        Task {
            defer { pending = false }
            do {
                try await VaultFromGitHub.clone(ref, token: usesSaved ? nil : typed, to: folder, allowPublic: allowPublic)
                session.open(folder)
            } catch let refused as VaultFromGitHub.PublicRepo {
                publicRepo = refused.fullName
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The same form, over the vault that is open.
struct OpenFromGitHubDialog: View {
    @Environment(\.koreDismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text("Open from GitHub").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text("Open a vault you keep in a GitHub repository. It stays in sync.")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
            }
            OpenFromGitHubForm { dismiss() }
        }
        .dialogCard(width: 420)
    }
}
