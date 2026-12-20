import AppKit
import SwiftUI

/// The Mac's side of the connect wizard: GitHub's API for the sign-in and the
/// repository, then the vault's git remote, which GitBackup pushes to.
@MainActor
final class GitBackupConnector: GitHubConnecting {
    private func api() async throws -> GitHubAPI {
        guard let token = try await GitHubAuth.shared.token() else { throw GitHubError.auth("Connect GitHub first.") }
        return GitHubAPI(token: token)
    }

    func signedInUser() async throws -> GitHubUser? {
        guard let token = try await GitHubAuth.shared.token() else { return nil }
        do { return try await GitHubAPI(token: token).user() } catch GitHubError.auth {
            GitHubAuth.saved = nil
            return nil
        }
    }

    func didSignIn(_ credential: GitHubCredential) { GitHubAuth.saved = credential }
    func forgetSignIn() { GitHubAuth.saved = nil }

    func connectNew(_ name: String) async throws -> GitHubSync.ConnectNew {
        guard let repo = try await api().createRepo(name) else { return .manualCreateNeeded }
        let parts = repo.fullName.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw GitHubError.other("GitHub named the repository \(repo.fullName).") }
        try await GitBackup.shared.connect(GitHubRepoRef(owner: parts[0], name: parts[1]), branch: repo.defaultBranch)
        return .connected
    }

    func connectExisting(_ ref: GitHubRepoRef, allowPublic: Bool) async throws -> GitHubSync.ConnectExisting {
        guard let repo = try await api().repo(ref) else { return .notFound }
        if !repo.isPrivate && !allowPublic { return .needsPublicConfirm }
        try await GitBackup.shared.connect(ref, branch: repo.defaultBranch)
        return .connected
    }
}

/// Connect GitHub (Tauri's connect-github-dialog.tsx and its steps, the
/// iPhone's ConnectGitHubSheet over the same GitHubConnectWizard): the
/// repository to back up to, the sign-in (GitHub's device code, or a
/// fine-grained token), then the connection, waiting on GitHub when the
/// repository or its access still has to be made there.
struct ConnectGitHubSheet: View {
    @State private var wizard: GitHubConnectWizard
    @State private var usePat = false
    @State private var copied = false
    @Environment(\.koreDismiss) private var dismiss

    init(onDone: @escaping () -> Void) {
        _wizard = State(initialValue: GitHubConnectWizard(github: GitBackupConnector(), resume: nil, onDone: onDone))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space4) {
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text("Connect GitHub").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                Text(description).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch wizard.step {
            case .repo: repoStep
            case .auth: authStep
            case .finish: finishStep
            }
            if wizard.step != .finish || wizard.finish == .idle, !wizard.pending, let error = wizard.error {
                Text(error).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("github.error")
            }
            HStack {
                Spacer()
                SettingsButton(title: "Cancel") { wizard.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(MacTokens.space6)
        .frame(width: 480)
        .task(id: wizard.step) {
            if wizard.step == .auth { usePat = usePat || wizard.startWithToken; await wizard.probeSignIn() }
        }
        .onDisappear { wizard.cancel() }
    }

    private var description: String {
        switch wizard.step {
        case .repo: "Back up this vault to a private GitHub repository. Kore commits a minute after you stop typing and pushes."
        case .auth: "Sign in so Kore can push your changes."
        case .finish: "Connecting your repository…"
        }
    }

    // MARK: Repository

    private var repoStep: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            choice("Create a new private repository", selected: wizard.mode == .create) { wizard.mode = .create }
            if wizard.mode == .create {
                SettingsTextField(placeholder: "New repository name", text: $wizard.repoName, width: 432)
                    .onSubmit { wizard.continueFromRepo() }
                    .accessibilityIdentifier("github.repoName")
            }
            choice("Use an existing repository", selected: wizard.mode == .existing) { wizard.mode = .existing }
            if wizard.mode == .existing {
                SettingsTextField(placeholder: "owner/name", text: $wizard.existingRepo, width: 432)
                    .onSubmit { wizard.continueFromRepo() }
                    .accessibilityIdentifier("github.existing")
            }
            HStack {
                Spacer()
                SettingsButton(title: "Continue", kind: .primary) { wizard.continueFromRepo() }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, MacTokens.space2)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: MacTokens.space3) {
            Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
            Spacer()
            if selected { KoreIcon(name: "Check", size: 14).foregroundStyle(MacTokens.accent) }
        }
        .padding(.horizontal, MacTokens.space3).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? MacTokens.surfaceActive : MacTokens.surface))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(title)
        .accessibilityAction(.default, action)
    }

    // MARK: Sign in

    @ViewBuilder private var authStep: some View {
        if let code = wizard.code {
            VStack(spacing: MacTokens.space3) {
                Text(copied ? "Code copied. Paste it on the GitHub page:" : "GitHub will ask for this one-time code:")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                Text(code.userCode)
                    .font(.system(size: 26, weight: .medium, design: .monospaced)).tracking(4)
                    .foregroundStyle(MacTokens.text).textSelection(.enabled)
                    .accessibilityIdentifier("github.deviceCode")
                HStack(spacing: MacTokens.space2) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for GitHub…").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, MacTokens.space4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MacTokens.surface))
            HStack(spacing: MacTokens.space2) {
                Spacer()
                SettingsButton(title: "Cancel sign-in") { wizard.cancelDeviceFlow() }
                // The code goes to the clipboard before the browser opens: GitHub asks for it at once.
                SettingsButton(title: "Copy code and open GitHub", icon: "ExternalLink", kind: .primary) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code.userCode, forType: .string)
                    copied = true
                    if let url = URL(string: code.verificationURI) { NSWorkspace.shared.open(url) }
                }
            }
        } else if !usePat && !wizard.startWithToken {
            HStack(spacing: MacTokens.space3) {
                SettingsButton(title: "Sign in with GitHub", icon: "GithubMark", kind: .primary) { wizard.startDeviceFlow() }
                SettingsButton(title: "Use a personal access token instead", kind: .link) { usePat = true }
                Spacer()
            }
        } else {
            tokenSteps
        }
    }

    @ViewBuilder private var tokenSteps: some View {
        let target = wizard.tokenTarget
        let first = target.createFirst && target.name != nil
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if first, let name = target.name {
                tokenStep(1, "Create \(name) on GitHub", "Do this first: a token can only include repositories that already exist.", button: "Create repository") {
                    if let url = GitHubEndpoints.newRepoURL(name) { NSWorkspace.shared.open(url) }
                }
            }
            tokenStep(first ? 2 : 1, "Create a token",
                      "On GitHub, under Repository access, choose Only select repositories, then \(target.name ?? "your backup repository"). Everything else is already filled in. It lasts a year.",
                      button: "Create a token") {
                if let url = GitHubEndpoints.newTokenURL(owner: target.owner, name: target.name) { NSWorkspace.shared.open(url) }
            }
            HStack(alignment: .top, spacing: MacTokens.space3) {
                badge(first ? 3 : 2)
                VStack(alignment: .leading, spacing: MacTokens.space2) {
                    Text("Personal access token").font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text("It stays in this Mac's Keychain, never in your vault.").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
                    SettingsTextField(placeholder: "github_pat_…", text: $wizard.token, mono: true, width: 400, secure: true)
                        .onSubmit { Task { await wizard.saveToken() } }
                        .accessibilityIdentifier("github.token")
                }
            }
            HStack(spacing: MacTokens.space3) {
                SettingsButton(title: "Sign in with GitHub instead", kind: .link) { usePat = false; wizard.startWithToken = false }
                Spacer()
                SettingsButton(title: wizard.pending ? "Checking…" : "Save token", kind: .primary, disabled: wizard.pending) { Task { await wizard.saveToken() } }
            }
        }
    }

    private func tokenStep(_ n: Int, _ title: String, _ hint: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: MacTokens.space3) {
            badge(n)
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(hint).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary).fixedSize(horizontal: false, vertical: true)
                SettingsButton(title: button, icon: "ExternalLink", kind: .link, action: action)
            }
        }
    }

    private func badge(_ n: Int) -> some View {
        Text("\(n)").font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.textSecondary)
            .frame(width: 22, height: 22).background(Circle().fill(MacTokens.surfaceActive))
    }

    // MARK: Connect

    @ViewBuilder private var finishStep: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if let user = wizard.user {
                Text("Signed in as \(Text(user.login).fontWeight(.semibold).foregroundStyle(MacTokens.text))")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
            }
            switch wizard.finish {
            case .publicConfirm(let repo):
                Text("\(repo.fullName) is public. Anyone on the internet can read everything in this vault, including notes marked private.")
                    .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.destructive).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: MacTokens.space2) {
                    Spacer()
                    SettingsButton(title: "Choose another repo") { wizard.backToRepo() }
                    SettingsButton(title: "Sync to a public repo", kind: .danger, disabled: wizard.pending) { Task { await wizard.confirmPublic() } }
                }
            case .createGuide(let repo):
                waiting("Create \(repo.fullName) on GitHub. Kore will connect it as soon as it exists.", "Waiting for the repository…",
                        wizard.isAppSignIn ? "If it doesn't connect, grant the Kore app access to just this repository." : "If it doesn't connect, add it to your token's repository access.")
                HStack(spacing: MacTokens.space2) {
                    SettingsButton(title: "Change repository") { wizard.backToRepo() }
                    Spacer()
                    if wizard.isAppSignIn {
                        SettingsButton(title: "Grant access on GitHub…") { NSWorkspace.shared.open(GitHubEndpoints.installURL) }
                    } else {
                        SettingsButton(title: "Edit token on GitHub…") { NSWorkspace.shared.open(GitHubEndpoints.tokensURL) }
                    }
                    SettingsButton(title: "Create on GitHub…", kind: .primary) { if let url = GitHubEndpoints.newRepoURL(repo.name) { NSWorkspace.shared.open(url) } }
                }
            case .grantAccess(let repo):
                if wizard.isAppSignIn {
                    waiting("Give Kore access to \(repo.fullName) so it can back up here.", "Waiting for access…", "On GitHub, choose Only select repositories. Kore only needs this one.")
                } else {
                    waiting("Your saved token can't see \(repo.fullName).", "Waiting for access…", "Add the repository to the token on GitHub (open the token, then Repository access), or use a different token. Check the name too.")
                }
                HStack(spacing: MacTokens.space2) {
                    SettingsButton(title: "Change repository") { wizard.backToRepo() }
                    Spacer()
                    if wizard.isAppSignIn {
                        SettingsButton(title: "Grant access on GitHub…", kind: .primary) { NSWorkspace.shared.open(GitHubEndpoints.installURL) }
                    } else {
                        SettingsButton(title: "Use a different token") { usePat = true; wizard.switchToken() }
                        SettingsButton(title: "Edit token on GitHub…", kind: .primary) { NSWorkspace.shared.open(GitHubEndpoints.tokensURL) }
                    }
                }
            case .connecting:
                HStack(spacing: MacTokens.space2) {
                    ProgressView().controlSize(.small)
                    Text("Connecting…").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
                }
            case .idle:
                if wizard.error != nil {
                    HStack { Spacer(); SettingsButton(title: "Change repository") { wizard.backToRepo() } }
                }
            }
        }
    }

    private func waiting(_ title: String, _ status: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Text(title).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: MacTokens.space2) {
                ProgressView().controlSize(.mini)
                Text(status).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary)
            }
            Text(hint).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
