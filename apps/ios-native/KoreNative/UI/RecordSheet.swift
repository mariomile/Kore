import SwiftUI

/// A voice memo for today's daily, recording as it opens: from the round mic
/// in Daily, its menu, Siri, the widget or a quick action. Only its own
/// buttons end it, so a stray tap outside never loses a memo.
struct RecordSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AudioMemoPanel(vault: store.vault) { dismiss() }
            .padding(.horizontal, Tokens.space5)
            .padding(.top, Tokens.space6)
            .frame(maxHeight: .infinity, alignment: .top)
            .interactiveDismissDisabled()
            .koreFittedDetent(224)
            .presentationBackground(Color(token: Tokens.surfaceApp))
            .presentationCornerRadius(28)
    }
}
