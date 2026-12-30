import SwiftUI

// Kore's own floating menus, for the ones a system Menu can't be: a block's
// hold menu (BlockHoldMenu) and a held tab's recents (TabHold). One card,
// one row, so the two read as the same object.

extension View {
    /// The menu's card: the surface, a hairline and a soft shadow.
    func floatingMenuCard(width: CGFloat) -> some View {
        padding(Tokens.space1 + 2)
            .frame(width: width, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(token: Tokens.surface))
                .shadow(color: Color(token: Tokens.scrim).opacity(0.2), radius: 20, y: 12))
            .decoration(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(token: Tokens.border), lineWidth: 1))
            .accessibilityElement(children: .contain)
    }
}

/// A menu row: icon and title, 44 pt tall; `lit` (pressed, or under a
/// sliding finger) is one step up the surface ramp, never a colour.
struct FloatingMenuRow: View {
    let title: String
    let icon: String
    var iconSize: CGFloat = 18
    var danger = false
    var dimmed = false
    var lit = false

    var body: some View {
        HStack(spacing: Tokens.space3) {
            KoreIcon(name: icon, size: iconSize)
                .foregroundStyle(Color(token: danger ? Tokens.destructive : Tokens.textSecondary))
            Text(title)
                .font(.kore(.control))
                .foregroundStyle(Color(token: danger ? Tokens.destructive : dimmed ? Tokens.textMuted : Tokens.text))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: KoreLayout.target)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(token: lit ? Tokens.surfaceHover : .clear)))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// A row button that lights while pressed.
struct FloatingMenuRowStyle: ButtonStyle {
    let title: String
    let icon: String
    var danger = false

    func makeBody(configuration: Configuration) -> some View {
        FloatingMenuRow(title: title, icon: icon, danger: danger, lit: configuration.isPressed)
    }
}
