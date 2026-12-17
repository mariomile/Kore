import SwiftUI

/// How the side columns open and close (the sidebar, the context rail).
///
/// The window lays out for the new state once, at the click: the page is
/// never resized again while the column travels. What moves afterwards is
/// drawn from each column's progress, 0 closed to 1 open, on its spring:
/// the page card's edges, the page inside it (kept centred in the card, so a
/// centred note reads exactly as a live resize would), the tab strip, and
/// the column itself, which comes out of the window's edge. Only position,
/// clip and opacity change per frame, so the motion holds 120 Hz whatever
/// the page costs to lay out, and a second click mid-flight turns the
/// spring around from where it is.
struct GlideShift: ViewModifier, Animatable {
    /// The column's progress, 0 closed to 1 open (past 1 while its spring overshoots).
    var progress: CGFloat
    /// Where the view sits, and how much of it shows, at a progress.
    let offset: (CGFloat) -> CGFloat
    var opacity: (CGFloat) -> CGFloat = { _ in 1 }

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(min(1, max(0, opacity(progress)))).offset(x: offset(progress))
    }
}

/// The page between the columns: its card's edges are where the columns are
/// now, and the page, laid out for where they will be, sits in the card
/// where a live resize would have put it. A page with a reading column
/// keeps that column centred while the card is wider than it; any other
/// page stays on the card's leading edge and its far side is clipped or
/// uncovered, so text is never cut from the start of its lines.
struct GlidePage: ViewModifier, Animatable {
    var side: CGFloat
    var rail: CGFloat
    /// The card's leading and trailing edges at a progress, from the layout's.
    let lead: (CGFloat) -> CGFloat
    let trail: (CGFloat) -> CGFloat
    /// The width the page centres its content in, nil when it fills the card.
    let column: CGFloat?
    let radius: CGFloat
    let fill: Color

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(side, rail) }
        set { side = newValue.first; rail = newValue.second }
    }

    func body(content: Content) -> some View {
        let card = GlideCard(lead: lead(side), trail: trail(rail), radius: radius)
        content
            .visualEffect { [column] page, proxy in
                page.offset(x: Self.shift(width: proxy.size.width, lead: card.lead, trail: card.trail, column: column))
            }
            .background(card.fill(fill))
            .clipShape(card)
    }

    /// How far the page sits from its layout while the card's edges are `lead` and `trail` away from theirs.
    nonisolated static func shift(width: CGFloat, lead: CGFloat, trail: CGFloat, column: CGFloat?) -> CGFloat {
        guard let column else { return lead }
        func margin(_ card: CGFloat) -> CGFloat { max(0, (card - column) / 2) }
        return lead + margin(width - lead + trail) - margin(width)
    }
}

/// The page card while a column travels: the rounded card of its layout,
/// its leading and trailing edges moved by the distance still to go.
struct GlideCard: Shape {
    var lead: CGFloat
    var trail: CGFloat
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var card = rect
        card.origin.x += lead
        card.size.width = max(0, card.width - lead + trail)
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: card)
    }
}

extension EnvironmentValues {
    /// Whether the sidebar is open: its parts come in one after the other.
    @Entry var sidebarOpen = true
}

/// One part of the sidebar (its top line, the nav row, a shelf, the footer)
/// arriving a beat after the one above it. Leaving, they all go at once.
struct SidebarCascade: ViewModifier {
    /// The part's place from the top, 0 first.
    let place: Int
    @Environment(\.sidebarOpen) private var open
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(open ? 1 : 0)
            .offset(x: open || reduceMotion ? 0 : -MacTokens.space4)
            .animation(open ? MacTokens.arrive.delay(Double(place) * MacTokens.cascadeStep) : MacTokens.leave, value: open)
    }
}

extension View {
    func sidebarCascade(_ place: Int) -> some View { modifier(SidebarCascade(place: place)) }
}
