import SwiftUI

/// One choice of where something goes: a round icon, its name and a line
/// under it. The chosen row takes a step up the surface ramp.
struct WhereRow: View {
    let icon: String
    let title: String
    let detail: String
    let selected: Bool
    let id: String
    /// Opens what is inside, on a round button of its own at the row's end.
    var open: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: icon, size: 22)
                    .foregroundStyle(Color(token: selected ? Tokens.textOnAccent : Tokens.textSecondary))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color(token: selected ? Tokens.accentFill : Tokens.surfaceActive)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Text(detail).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1)
                }
                Spacer(minLength: Tokens.space2)
                if selected { KoreIcon(name: "Check", size: 20).foregroundStyle(Color(token: Tokens.text)) }
            }
            .padding(.leading, Tokens.space3)
            .padding(.trailing, open == nil ? Tokens.space3 : KoreLayout.target + Tokens.space2)
            .frame(minHeight: KoreLayout.rowDouble)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(selected ? Color(token: Tokens.surfaceHover) : .clear))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(KorePressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
        .overlay(alignment: .trailing) {
            if let open {
                KoreIconButton(icon: "ChevronRight", label: "Open \(title)", kind: .content, tint: Tokens.textSecondary, action: open)
                    .padding(.trailing, Tokens.space1)
            }
        }
    }
}
