import SwiftUI

/// First run, and the way back in when the last vault's folder is gone: open
/// a folder of Markdown notes (an Obsidian vault opens as it is), make a new
/// one, bring one kept on GitHub, or go back to a vault this Mac knows.
struct VaultChooser: View {
    @Environment(MacSession.self) private var session
    @State private var recent: [URL] = []

    var body: some View {
        // The form from GitHub and the vaults below it are taller than a low window.
        PageScroll {
            VStack(spacing: MacTokens.space6) {
                Image("KoreLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 72)
                VStack(spacing: MacTokens.space2) {
                    Text(session.lostVault.map { "“\($0)” isn’t where it was" } ?? "Welcome to Kore")
                        .font(MacTokens.font(MacTokens.textXl, .semibold))
                        .foregroundStyle(MacTokens.text)
                    Text(session.lostVault == nil
                         ? "A vault is a folder of plain text notes that you own. Pick one you have, Obsidian vaults included, or make a new folder."
                         : "Its folder was moved, renamed or deleted. If you still have it, open it from its new place.")
                        .font(MacTokens.font(MacTokens.textSm))
                        .foregroundStyle(MacTokens.textSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                Button { session.chooseVault() } label: {
                    HStack(spacing: MacTokens.space2) {
                        KoreIcon(name: "FolderOpen")
                        Text(session.lostVault == nil ? "Open a folder…" : "Find the folder…").font(MacTokens.font(MacTokens.textSm, .medium))
                    }
                    .foregroundStyle(MacTokens.textOnAccent)
                    .padding(.horizontal, MacTokens.space5)
                    .frame(height: 36)
                    .background(Capsule().fill(MacTokens.accentFill))
                    .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
                .keyboardShortcut(session.opensFromGitHub ? nil : .defaultAction)
                .accessibilityIdentifier("vault.open")
                if session.opensFromGitHub {
                    OpenFromGitHubForm { session.opensFromGitHub = false }
                } else {
                    SettingsButton(title: "Open from GitHub…", icon: "GithubMark", kind: .quiet) { session.opensFromGitHub = true }
                        .accessibilityIdentifier("vault.fromGitHub")
                }
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.lostVault == nil ? "Recent" : "Other vaults")
                            .font(MacTokens.meta)
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(.leading, MacTokens.space3)
                            .padding(.bottom, MacTokens.space1)
                        ForEach(recent.prefix(5), id: \.self) { root in
                            RecentVaultRow(root: root) { session.open(root) }
                        }
                    }
                    .padding(.top, MacTokens.space2)
                }
            }
            .panelWidth(upTo: 400)
            .padding(MacTokens.space6)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .background(MacTokens.surfaceApp)
        .onAppear { recent = RecentVaults.all }
    }
}

/// A vault this Mac opened before: its colour, its name, where it is.
private struct RecentVaultRow: View {
    let root: URL
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: MacTokens.space3) {
                VaultSwatch(color: .of(root.standardizedFileURL.path), size: 12)
                Text(root.lastPathComponent)
                    .font(MacTokens.font(MacTokens.textXs, .medium))
                    .foregroundStyle(MacTokens.text)
                    .layoutPriority(1)
                Spacer(minLength: MacTokens.space2)
                Text((root.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}
