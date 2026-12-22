import SwiftUI

/// Kore's search field (mobile/search-input.tsx): a white pill with the
/// search glyph and a clear button once there is text.
struct SearchPill: View {
    static let height = KoreLayout.target + Tokens.space1

    let placeholder: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding? = nil
    @FocusState private var ownFocus: Bool

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: "Search", size: 18)
                .foregroundStyle(Color(token: Tokens.textMuted))
            TextField(placeholder, text: $text)
                .font(.kore(.row))
                .foregroundStyle(Color(token: Tokens.text))
                .focused(focused ?? $ownFocus)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    KoreIcon(name: "Close", size: 16)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .frame(width: Tokens.space6 + Tokens.space2, height: KoreLayout.target)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, Tokens.space2)
        .frame(height: Self.height)
        .background(Capsule().fill(Color(token: Tokens.surface)))
        .contentShape(Capsule())
        .onTapGesture { if let focused { focused.wrappedValue = true } else { ownFocus = true } }
    }
}
