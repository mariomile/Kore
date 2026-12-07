import SwiftUI
import UIKit

/// The floating tab bar steps aside while you read: scrolling down a note,
/// a day or a list slides it away, scrolling up (or reaching the top or the
/// end) brings it back, as in the Kore iPhone app (`chrome-visibility.ts`).
/// Only the reader's own scrolling counts: a caret the editor scrolls into
/// view, or a list that reloads, never moves the bar.
@MainActor
@Observable
final class BarVisibility {
    static let shared = BarVisibility()

    private(set) var hidden = false
    /// Where the last user scroll was, to tell down from up.
    @ObservationIgnored private var last: CGFloat?

    /// How far a scroll must travel before the bar answers it.
    private static let threshold: CGFloat = 12

    /// One frame of a scroll: `offset` is the distance scrolled from the
    /// top, `byUser` whether a finger (or its fling) is moving it.
    func scrolled(offset: CGFloat, content: CGFloat, viewport: CGFloat, byUser: Bool) {
        guard byUser else { last = nil; return }
        // At the top or at the end the bar is always there.
        if offset <= Self.threshold || offset + viewport >= content - Self.threshold {
            show()
            last = offset
            return
        }
        guard let previous = last else { last = offset; return }
        let delta = offset - previous
        guard abs(delta) >= Self.threshold else { return }
        last = offset
        set(delta > 0)
    }

    /// A new screen, a tab switch, a sheet: the bar comes back.
    func show() { set(false) }

    private func set(_ value: Bool) {
        guard hidden != value else { return }
        withAnimation(.smooth(duration: 0.3)) { hidden = value }
    }
}

extension View {
    /// Reports this scroll view's movement to the tab bar.
    func hidesTabBarOnScroll() -> some View { modifier(HidesTabBarOnScroll()) }
}

private struct HidesTabBarOnScroll: ViewModifier {
    @State private var byUser = false

    struct Sample: Equatable {
        var offset: CGFloat
        var content: CGFloat
        var viewport: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                byUser = phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: Sample.self) { geometry in
                Sample(offset: geometry.contentOffset.y + geometry.contentInsets.top,
                       content: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom,
                       viewport: geometry.containerSize.height)
            } action: { _, sample in
                BarVisibility.shared.scrolled(offset: sample.offset, content: sample.content, viewport: sample.viewport, byUser: byUser)
            }
            .onAppear { BarVisibility.shared.show() }
    }
}

extension UIScrollView {
    /// The same report from a UIKit scroll view (the note editor).
    @MainActor func reportToTabBar() {
        BarVisibility.shared.scrolled(offset: contentOffset.y + adjustedContentInset.top,
                                      content: contentSize.height + adjustedContentInset.top + adjustedContentInset.bottom,
                                      viewport: bounds.height,
                                      byUser: isTracking || isDecelerating)
    }
}
