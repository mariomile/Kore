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

    /// What a page shows when it stops at a width of its own: a column in the
    /// middle of the pane, its content `width` wide, the page's title in it too.
    /// In a narrower pane it fills the room between the gutters. A page of
    /// rows or cards that uses all the pane has no column.
    func pageColumn(_ width: CGFloat = MacTokens.readingWidth) -> some View {
        column(width, gutter: MacTokens.pageGutter)
    }

    /// The same on the Settings card, whose gutter is a step wider.
    func settingsColumn() -> some View {
        column(MacTokens.readingWidth, gutter: MacTokens.pageGutter + MacTokens.space4)
    }

    private func column(_ width: CGFloat, gutter: CGFloat) -> some View {
        frame(maxWidth: width, alignment: .leading)
            .padding(.horizontal, gutter)
            .frame(maxWidth: .infinity)
    }

    /// A row's keyboard ring, in the row's own round shape and inside its
    /// edges. Kore draws it: the system's ring around a plain button stays
    /// square whatever shape it is given, and a scrolling list cuts its sides.
    func rowFocusRing(radius: CGFloat = MacTokens.radius) -> some View {
        modifier(RowFocusRing(radius: radius))
    }
}

/// A page in a column whose title stays while the rest scrolls under it.
struct ColumnPage<Title: View, Content: View>: View {
    let width: CGFloat
    @ViewBuilder let title: () -> Title
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            title()
                .frame(maxWidth: .infinity, alignment: .leading)
                .clearsWindowControls()
                .pageColumn(width)
                .frame(height: MacTokens.pageBar)
            GeometryReader { pane in
                PageScroll {
                    // The whole pane's width, like the title's: a scroll bar that
                    // always shows covers the gutter, it moves nothing.
                    content()
                        .pageColumn(width)
                        .panelWidth(pane.size.width)
                }
            }
        }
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
