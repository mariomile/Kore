import SwiftUI

/// Settings (⌘,): the vault, and what this build is.
struct MacSettings: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        Form {
            LabeledContent("Vault") {
                VStack(alignment: .leading, spacing: MacTokens.space1) {
                    Text(session.store?.vault.root.path ?? "None open")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .textSelection(.enabled)
                    HStack {
                        Button("Open another vault…") { session.chooseVault() }
                        if session.store != nil { Button("Close vault") { session.closeVault() } }
                    }
                }
            }
            LabeledContent("Version") {
                Text("Kore Native for Mac \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(MacTokens.space4)
    }
}
