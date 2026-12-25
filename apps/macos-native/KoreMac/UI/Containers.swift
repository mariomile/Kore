import SwiftUI

/// Kore's containers on the Mac. Each owns its width, its inset and its
/// leading edge, so what a screen puts inside lines up and is never cut off;
/// a screen names the container and gives a width, nothing else. Fields inside
/// fill the room between the insets (`width: nil`).
extension View {
    /// A card in the middle of the window (`koreDialog`).
    func dialogCard(width: CGFloat) -> some View {
        padding(MacTokens.space6).panelWidth(width)
    }

    /// A popover with controls: a picker, a small form.
    func popoverCard(width: CGFloat) -> some View {
        padding(MacTokens.space3).panelWidth(width)
    }

    /// A popover that is a list of rows; each row brings its own inset.
    func menuCard(width: CGFloat) -> some View {
        padding(MacTokens.space2).panelWidth(width)
    }

    /// A row's keyboard ring, in the row's own round shape and inside its
    /// edges. Kore draws it: the system's ring around a plain button stays
    /// square whatever shape it is given, and a scrolling list cuts its sides.
    func rowFocusRing(radius: CGFloat = MacTokens.radius) -> some View {
        modifier(RowFocusRing(radius: radius))
    }
}

private struct RowFocusRing: ViewModifier {
    let radius: CGFloat
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .focusEffectDisabled()
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(MacTokens.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }
}
