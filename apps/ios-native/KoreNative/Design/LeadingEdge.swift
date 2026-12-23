import SwiftUI

/// Content keeps its start. SwiftUI centres whatever is wider than its
/// container, so one long row pushes a whole panel off its left side. These
/// containers centre content that fits and start content that does not at the
/// leading edge. `scripts/check-native-edges.mjs` asks for them.
extension View {
    /// Takes the width offered, whatever the content asks for.
    fileprivate func holdingLeadingEdge() -> some View {
        frame(maxWidth: .infinity)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    /// The width of a panel, sheet, popover or column, in place of `.frame(width:)`.
    func panelWidth(_ width: CGFloat) -> some View {
        holdingLeadingEdge().frame(width: width)
    }

    /// The same for one that may be narrower, in place of `.frame(maxWidth:)`.
    func panelWidth(upTo width: CGFloat) -> some View {
        holdingLeadingEdge().frame(maxWidth: width)
    }
}

/// A page that scrolls up and down, in place of `ScrollView` around a `VStack`.
/// A leading `LazyVStack` needs none of this: it keeps to the width it is given.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            content().holdingLeadingEdge()
        }
    }
}
