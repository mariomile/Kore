import SwiftUI

/// Onboarding's "Open from GitHub" (mobile/open-from-github-drawer.tsx): a
/// repository and a token, one button. The token typed here is kept in the
/// Keychain, so the next vault from GitHub asks only for the repository.
struct OpenFromGitHubSheet: View {
    @Environment(VaultSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var repo = ""
    @State private var token = ""
    @State private var savedToken = Keychain.string(Self.tokenAccount)
    @State private var usingAnother = false
    @State private var pending = false
    @State private var error: String?
    @State private var publicRepo: String?

    static let tokenAccount = "github-vault-token"

    private var ref: GitHubRepoRef? { GitHubAPI.parseRepo(repo) }
    private var usingSaved: Bool { savedToken != nil && !usingAnother }
    private var canSubmit: Bool { ref != nil && (usingSaved || !token.trimmingCharacters(in: .whitespaces).isEmpty) && !pending }

    var body: some View {
        NavigationStack {
            PageScroll {
                VStack(alignment: .leading, spacing: Tokens.space5) {
                    Text("Bring a vault you keep in a GitHub repository onto this iPhone.")
                        .font(.inter(15))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                    VaultTextField(label: "Repository", text: $repo, prompt: "owner/repo", disabled: pending, autocapitalize: false, submit: { submit() })
                    tokenField
                    VaultPrimaryButton(title: pending ? "Downloading your vault…" : "Open", icon: "GithubMark", busy: pending, disabled: !canSubmit, action: { submit() })
                    if let publicRepo { publicNotice(publicRepo) }
                    if let error { VaultNotice(tone: .error, error) }
                    Text("This is a copy of the repository as it is now. The vault does not keep syncing with it.")
                        .font(.inter(13))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
                .padding(Tokens.space5)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
            .navigationTitle("Open from GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                        .disabled(pending)
                }
            }
        }
        .onChange(of: repo) { error = nil; publicRepo = nil }
        .onChange(of: token) { error = nil }
        .presentationDetents([.large])
        .interactiveDismissDisabled(pending)
    }

    @ViewBuilder private var tokenField: some View {
        if usingSaved {
            HStack {
                Text("Uses the GitHub token saved on this iPhone.")
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                Spacer(minLength: Tokens.space2)
                Button("Use another") { usingAnother = true }
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(minHeight: 44)
                    .disabled(pending)
            }
        } else {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                VaultTextField(label: "Token", text: $token, prompt: "github_pat_…", disabled: pending, autocapitalize: false, secure: true, submit: { submit() })
                HStack {
                    Text("Fine-grained, with Contents read and write.")
                        .font(.inter(13))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                    Spacer(minLength: Tokens.space2)
                    Button("Get a token") {
                        if let url = GitHubEndpoints.newTokenURL(owner: ref?.owner, name: ref?.name) { openURL(url) }
                    }
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(minHeight: 44)
                }
            }
        }
    }

    /// The repository is public: syncing there would publish every note.
    private func publicNotice(_ fullName: String) -> some View {
        VaultNotice(tone: .warning, text: Text("\(fullName) is public. Anyone can read the notes in it, including ones marked private.")) {
            Button { submit(allowPublic: true) } label: {
                Text("Open anyway")
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .padding(.horizontal, Tokens.space4)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
            }
            .buttonStyle(PressScaleStyle())
            .disabled(pending)
        }
    }

    private func submit(allowPublic: Bool = false) {
        guard !pending else { return }
        guard let ref else { error = "Type the repository as owner/name."; return }
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let secret = usingSaved ? savedToken : (typed.isEmpty ? nil : typed) else { error = "Paste a GitHub token first."; return }
        pending = true
        error = nil
        publicRepo = nil
        if SecretCure.mode == "blank" { token = "" }
        Task {
            do {
                try await session.openFromGitHub(ref, token: secret, allowPublic: allowPublic)
                if !usingSaved { Keychain.setString(secret, Self.tokenAccount) }
                dismiss()
            } catch let refused as GitHubVault.PublicRepo {
                publicRepo = refused.fullName
            } catch {
                self.error = error.localizedDescription
            }
            pending = false
        }
    }
}
