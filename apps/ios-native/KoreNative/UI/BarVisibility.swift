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

    /// Out of sight, with nothing in its place.
    var hidden: Bool { scrolledAway && button == nil }
    /// The front page's own button, which stands where the tab bar was.
    private(set) var button: PageButton?
    private var scrolledAway = false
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
        guard scrolledAway != value else { return }
        withAnimation(.koreSmooth) { scrolledAway = value }
    }

    /// Puts a page's button in the tab bar's place, until that page gives it back.
    func yield(to button: PageButton) {
        guard self.button?.id != button.id else { return }
        withAnimation(.koreSmooth) { self.button = button }
    }

    /// The tab bar comes back, unless another page's button took the place since.
    func takeBack(from holder: AnyObject) {
        guard button?.id == ObjectIdentifier(holder) else { return }
        withAnimation(.koreSmooth) { button = nil }
    }
}

/// The one thing to do on a page that isn't one of Kore's own, like "Add to
/// vault". It is drawn in the tab bar's place and not on the page, as the bar
/// for selected blocks is: whatever stands there is over the page's touches.
struct PageButton: Identifiable {
    /// The page's own object, which tells its button from another page's.
    let id: ObjectIdentifier
    let title: String
    let icon: String
    let identifier: String
    /// Kore's own text fades out behind the button. A PDF or a web page has
    /// colours of its own, and a fade would only stain them.
    let fadesPage: Bool
    let action: () -> Void
}

struct PageButtonBar: View {
    let button: PageButton

    var body: some View {
        Button(action: button.action) {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: button.icon, size: KoreLayout.glyphSize)
                Text(button.title).font(.kore(.row, .medium))
            }
            .foregroundStyle(Color(token: Tokens.textOnAccent))
            .padding(.horizontal, Tokens.space5)
            .frame(minHeight: KoreLayout.target + Tokens.space2)
            .background(Capsule().fill(Color(token: Tokens.accentFill)).shadow(color: .black.opacity(0.18), radius: Tokens.space3, y: Tokens.space2))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier(button.identifier)
        .padding(.bottom, Tokens.space1)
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
