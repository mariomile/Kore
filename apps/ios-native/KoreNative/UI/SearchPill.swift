import SwiftUI

/// Kore's search field (mobile/search-input.tsx): a white pill with the
/// search glyph and a clear button once there is text.
struct SearchPill: View {
    /// Asks for every note, wherever the field stands.
    static let anything = "Search anything…"
    static let height = KoreLayout.target + Tokens.space1

    let placeholder: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding? = nil
    /// The glyph wears the accent: search is what the screen is about.
    var lit = false
    /// Floats on Liquid Glass at the foot of a list, beside round buttons.
    var glass = false
    @FocusState private var ownFocus: Bool
    private var tall: CGFloat { glass ? KoreLayout.target : Self.height }
    private var clear: CGFloat { glass ? KoreLayout.target : Tokens.space6 + Tokens.space2 }

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: "Search", size: 18)
                .foregroundStyle(Color(token: lit ? Tokens.accent : Tokens.textMuted))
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
                        .frame(width: clear, height: KoreLayout.target)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, glass ? 0 : Tokens.space2)
        .frame(height: tall)
        .background { if !glass { Capsule().fill(Color(token: Tokens.surface)) } }
        .glassEffect(glass ? .regular : .identity, in: .capsule)
        .contentShape(Capsule())
        .onTapGesture { if let focused { focused.wrappedValue = true } else { ownFocus = true } }
    }
}
