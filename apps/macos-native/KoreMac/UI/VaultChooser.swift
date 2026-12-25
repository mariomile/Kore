import SwiftUI

/// First run: open a folder of Markdown notes (an Obsidian vault opens as
/// it is), or make a new one.
struct VaultChooser: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(spacing: MacTokens.space6) {
            Image("KoreLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 72, height: 72)
            VStack(spacing: MacTokens.space2) {
                Text("Welcome to Kore")
                    .font(MacTokens.font(MacTokens.textSubject, .semibold))
                    .foregroundStyle(MacTokens.text)
                Text("Your notes stay plain Markdown files in a folder you own.")
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(MacTokens.textSecondary)
            }
            Button { session.chooseVault() } label: {
                HStack(spacing: MacTokens.space2) {
                    KoreIcon(name: "FolderOpen")
                    Text("Open a vault").font(MacTokens.font(MacTokens.textSm, .medium))
                }
                .foregroundStyle(MacTokens.textOnAccent)
                .padding(.horizontal, MacTokens.space5)
                .frame(height: 36)
                .background(Capsule().fill(MacTokens.accentFill))
                .contentShape(Capsule())
            }
            .buttonStyle(.korePlain)
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MacTokens.surfaceApp)
    }
}
