import SwiftUI

/// The button of Kore's own cards and dialogs: a 28 pt capsule with its
/// words alone. `quiet` is only its words until the pointer is on it,
/// `filled` is the one to look at first on a card, `accent` a dialog's yes.
struct PillAction: View {
    enum Kind { case quiet, filled, accent }
    let title: String
    let kind: Kind
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    init(_ title: String, _ kind: Kind = .quiet, action: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(MacTokens.control)
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.rowSingle)
                .background(Capsule().fill(fill).toneFade(hovering))
                .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .opacity(enabled ? 1 : 0.5)
        .onPointer { hovering = $0 }
    }

    private var ink: Color {
        switch kind {
        case .quiet: hovering ? MacTokens.text : MacTokens.textSecondary
        case .filled: MacTokens.text
        case .accent: MacTokens.textOnAccent
        }
    }

    /// Dark steps a filled pill up the ramp; light lifts it to the surface.
    private var fill: Color {
        switch kind {
        case .quiet: hovering ? MacTokens.surfaceHover : .clear
        case .filled: scheme == .dark || hovering ? MacTokens.surfaceActive : MacTokens.surface
        case .accent: hovering ? MacTokens.accentFill.opacity(0.88) : MacTokens.accentFill
        }
    }
}
