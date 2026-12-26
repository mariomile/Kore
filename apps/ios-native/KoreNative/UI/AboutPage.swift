import SwiftUI

/// Settings, About Kore: what this app is, then what is new, the privacy
/// policy, and the build and its speed for whoever asks.
struct AboutPage: View {
    /// The upload this copy came from.
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "" }

    var body: some View {
        KorePage {
            VStack(spacing: Tokens.space1) {
                Image("KoreLogo").resizable().scaledToFit().frame(width: 80, height: 80)
                    .padding(.bottom, Tokens.space1)
                    .accessibilityHidden(true)
                Text("Kore").font(.kore(.title)).foregroundStyle(Color(token: Tokens.text))
                    .accessibilityAddTraits(.isHeader)
                Text("Version \(WhatsNew.version)").font(.kore(.control)).foregroundStyle(Color(token: Tokens.textSecondary))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Tokens.space3)
            AboutGroup()
        }
        .koreCollectionTitle("About Kore")
    }
}

/// The rows under Kore's name (the `about` search section).
struct AboutGroup: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openURL) private var openURL

    /// `PRIVACY_POLICY_URL` (mobile/legal-urls.ts).
    private static let privacyPolicy = URL(string: "https://github.com/mariomile/Kore/blob/master/docs/privacy.md")!

    var body: some View {
        Group {
            KoreSection(footer: "Your notes stay plain files. The text of private notes never goes to Kore Cloud or to an AI.") {
                SheetRow {
                    KoreRow(title: "What’s new", accessory: .chevron).padding(.horizontal, Tokens.rowPadding)
                } sheet: { WhatsNewView() }
                .buttonStyle(KorePressStyle())
                .accessibilityIdentifier("settings-whats-new")
                KoreButtonRow(row: KoreRow(title: "Privacy policy", trailingView: AnyView(
                    KoreIcon(name: "ExternalLink", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                ))) { openURL(Self.privacyPolicy) }
            }
            KoreSection(label: "Details") {
                KoreValueRow(title: "Build", value: AboutPage.build)
                KoreLinkRow(row: KoreRow(title: "Speed", accessory: .chevron)) { PerfSheet(count: store.notes.count) }
            }
        }
    }
}
