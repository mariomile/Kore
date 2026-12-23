import SwiftUI

/// The pull that opens global search, shared by the screen under the finger,
/// the field drawn over the app (`PulledSearchField`) and the search it opens.
@MainActor @Observable final class PullSearch {
    static let shared = PullSearch()

    /// How far (pt) a pull must travel before letting go opens search.
    static let threshold: CGFloat = 72

    /// How far the field has been pulled out, in points of the finger. It
    /// stays at the threshold while the search it opened is up.
    private(set) var distance: CGFloat = 0
    /// The screen already leads with its search field: the pull wakes that one.
    private(set) var fieldLeads = false
    /// Counts the times a finger reached the point where letting go opens.
    private(set) var snaps = 0
    /// The field stood at its full width when search opened: the two are one
    /// field, and nothing fades between them.
    private(set) var handsOver = false

    /// Where a pull took hold: 0, or the field still on its way back.
    @ObservationIgnored private var start: CGFloat?
    @ObservationIgnored private var letGo: (at: Date, from: CGFloat) = (.distantPast, 0)
    private static let back = Spring(duration: KoreTokensGen.Motion.snappy.duration, bounce: 1 - KoreTokensGen.Motion.snappy.damping)

    var armed: Bool { distance >= Self.threshold }

    func pull(by translation: CGFloat, fieldLeads: Bool) {
        let start = start ?? onScreen
        self.start = start
        self.fieldLeads = fieldLeads
        let next = max(0, start + translation)
        if !armed, next >= Self.threshold { snaps += 1 }
        distance = next
    }

    /// The finger lifted at `velocity` (pt/s), or lost the pull (nil). True
    /// opens search: pulled far enough, or thrown that far.
    func release(velocity: CGFloat?, animation: Animation) -> Bool {
        // Where the finger would have come to rest (UIScrollView's fast deceleration).
        let rate = UIScrollView.DecelerationRate.fast.rawValue
        guard let velocity, armed || distance > 20 && distance + velocity / 1000 * rate / (1 - rate) >= Self.threshold else {
            putBack(animation)
            return false
        }
        start = nil
        handsOver = armed
        withAnimation(animation) { distance = Self.threshold }
        return true
    }

    /// The field gives its row back to the screen.
    func putBack(_ animation: Animation?) {
        start = nil
        handsOver = false
        guard distance > 0 else { return }
        letGo = (.now, distance)
        withAnimation(animation) { distance = 0 }
    }

    /// Where the field is drawn now: a spring's target is not where it is.
    private var onScreen: CGFloat {
        let since = Date.now.timeIntervalSince(letGo.at)
        guard distance == 0, since < 2 * Self.back.duration else { return distance }
        return max(0, letGo.from + Self.back.value(target: -letGo.from, time: since))
    }
}

extension View {
    /// Pull down from the top of this screen to open global search.
    /// `fieldLeads`: the screen's first row is a search field already.
    func pullToSearch(fieldLeads: Bool = false) -> some View { modifier(PullToSearch(fieldLeads: fieldLeads)) }
}

/// A vertical pull that starts with the screen's scroller at its top. It
/// watches the touch beside the scroll views, never taking it from them, so
/// scrolling and the Daily day pager (a mostly sideways drag) are untouched.
private struct PullToSearch: ViewModifier {
    let fieldLeads: Bool
    @Environment(\.openSearch) private var openSearch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.gesture(PullPan(isEnabled: openSearch != nil, changed: { distance in
            PullSearch.shared.pull(by: distance, fieldLeads: fieldLeads)
        }, ended: { velocity in
            let kept = openSearch == nil || PinchIn.recent ? nil : velocity
            if PullSearch.shared.release(velocity: kept, animation: .koreSnappy.reduced(reduceMotion)) { openSearch?() }
        }))
    }
}

/// The search field a pull draws out of the top row, over the whole app: the
/// row clears, the field widens in its place and the page dims, still. Its
/// caret and glyph light, with a tap of the finger, once letting go opens.
struct PulledSearchField: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pull = PullSearch.shared
        PulledField(distance: pull.distance, fieldLeads: pull.fieldLeads, still: reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .koreFeedback(.selection, trigger: pull.snaps)
    }
}

/// One moment of the pull. Every part reads the same distance, so the way
/// back is the way out in reverse. Only a path, offsets and opacity change.
private struct PulledField: View, Animatable {
    var distance: CGFloat
    let fieldLeads: Bool
    /// Reduce Motion: the field fades in where it will be.
    let still: Bool

    var animatableData: CGFloat {
        get { distance }
        set { distance = newValue }
    }

    var body: some View {
        let pulled = min(1, max(0, distance / PullSearch.threshold))
        let open = still || fieldLeads ? 1 : pulled * pulled * (3 - 2 * pulled)
        let armed = distance >= PullSearch.threshold
        let ink = Color(token: armed ? Tokens.accent : Tokens.textMuted)
        ZStack(alignment: .top) {
            Color(token: Tokens.surfaceApp).ignoresSafeArea().opacity(0.5 * pulled)
            if !fieldLeads {
                // The row under the field leaves before the field shows.
                Color(token: Tokens.surfaceApp)
                    .frame(height: SearchPill.height)
                    .opacity(ramp(pulled, 0.02, 0.17))
            }
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: "Search", size: 18).foregroundStyle(ink)
                Text(SearchPill.anything)
                    .font(.kore(.row))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
                    .opacity(fieldLeads ? 1 : ramp(pulled, 0.45, 0.9))
                    .overlay(alignment: .leading) {
                        Capsule().fill(ink).frame(width: 2, height: 20)
                            .opacity(armed ? 1 : 0)
                    }
                Spacer(minLength: 0)
            }
            .padding(.leading, Tokens.space4)
            .visualEffect { content, row in
                content.offset(x: (row.size.width - row.size.height) / 2 * (1 - open))
            }
            .frame(height: SearchPill.height)
            .background(PillPath(share: open, anchor: 0.5).fill(Color(token: Tokens.surface)))
            .padding(.horizontal, Tokens.space4)
            .offset(y: drop(pulled))
            .opacity(fieldLeads ? ramp(pulled, 0, 0.1) : ramp(pulled, 0.15, 0.36))
        }
    }

    /// The field comes down with the finger, then gives a little past the point.
    private func drop(_ pulled: CGFloat) -> CGFloat {
        guard !still else { return 0 }
        let past = max(0, distance - PullSearch.threshold)
        return (1 - pulled) * (fieldLeads ? Tokens.space1 : -10) + 8 * past / (past + 60)
    }

    private func ramp(_ value: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
        min(1, max(0, (value - from) / (to - from)))
    }
}

/// A capsule over part of its row, from a circle (0) to the whole row (1).
/// It grows as a path: nothing inside the row is laid out again.
struct PillPath: Shape {
    var share: CGFloat
    /// Which end stays: 0 the leading one, 0.5 the centre.
    let anchor: CGFloat

    var animatableData: CGFloat {
        get { share }
        set { share = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let width = rect.height + (rect.width - rect.height) * min(1, max(0, share))
        return Capsule().path(in: CGRect(x: rect.minX + (rect.width - width) * anchor, y: rect.minY, width: width, height: rect.height))
    }
}

/// The downward pan behind pull to search. It begins only for a mostly
/// vertical, downward drag whose nearest vertical scroller is at its top,
/// runs alongside the scroll views and cancels nothing. The page under it
/// holds still: the pull moves search, so that scroller gives up its
/// overscroll until the finger lifts.
private struct PullPan: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    let changed: (CGFloat) -> Void
    /// The finger's downward speed (pt/s) as it lifted, nil when the pull was taken away.
    let ended: (CGFloat?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// The vertical scroller under the finger, none over a header.
        private weak var scroller: UIScrollView?
        /// When the finger came down, and when it last moved.
        private var down: TimeInterval = 0
        var moved: TimeInterval = 0

        /// How long (s) a finger may rest before it pulls: past the hold on a
        /// link or an embed (`longPressed`), Kore's shortest, it holds what is under it.
        private static let hold: TimeInterval = 0.4

        /// Keeps the page at its top while a pull runs, and lets it bounce again after.
        func holdPage(_ hold: Bool) { scroller?.bouncesVertically = !hold }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if recognizer.numberOfTouches == 0 { down = touch.timestamp }
            return true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            scroller = nil
            guard CACurrentMediaTime() - down < Self.hold else { return false }
            guard let pan = recognizer as? UIPanGestureRecognizer, let root = pan.view else { return false }
            // A held block moves with the finger, downward too: never a pull.
            guard !BlockDrag.holding else { return false }
            // Two fingers are a pinch (Daily's zoom to the month), not a pull.
            guard pan.numberOfTouches < 2 else { return false }
            let v = pan.velocity(in: root)
            guard v.y > 0, v.y > abs(v.x) else { return false }
            // The scroller under the finger, or none (a header): at its top.
            var view = root.hitTest(pan.location(in: root), with: nil)
            while let node = view, node !== root {
                if let scroll = node as? UIScrollView, scroll.contentSize.height > scroll.bounds.height || scroll.alwaysBounceVertical {
                    scroller = scroll
                    return scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 16
                }
                view = node.superview
            }
            return true
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: context.coordinator.holdPage(true)
        case .changed:
            // A block lifted, or a second finger down (a pinch), after the
            // pull began: the pull lets go.
            if BlockDrag.holding || recognizer.numberOfTouches > 1 || PinchIn.recent {
                changed(0)
                recognizer.isEnabled = false
                recognizer.isEnabled = isEnabled
            } else {
                context.coordinator.moved = CACurrentMediaTime()
                changed(recognizer.translation(in: recognizer.view).y)
            }
        case .ended, .cancelled, .failed:
            context.coordinator.holdPage(false)
            // A finger that rested before it lifted throws nothing.
            let rested = CACurrentMediaTime() - context.coordinator.moved > 0.1
            ended(recognizer.state == .ended ? (rested ? 0 : recognizer.velocity(in: recognizer.view).y) : nil)
        default: break
        }
    }
}
