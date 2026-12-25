import SwiftUI

/// A scrolling page on the app background (spec 7): sections of a label and a
/// card, the 16 system margin, and clearance for the floating tab bar.
struct KorePage<Content: View>: View {
    /// The one-sentence summary under the header, in the secondary role.
    var intro: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: Tokens.space6) {
                if let intro {
                    Text(intro)
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, KoreLayout.cardContent)
                }
                content()
            }
            .padding(.horizontal, KoreLayout.margin)
            .padding(.top, Tokens.space2)
            .padding(.bottom, KoreTabBar.clearance)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
    }
}
