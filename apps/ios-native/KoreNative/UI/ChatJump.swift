import SwiftUI

/// Getting around a long chat (UX pass 2026-12-20, from the Claude app):
/// scrolling back up through a reply brings a "Previous message" pill that
/// jumps to the top of the message on screen, then to the one before it;
/// away from the end, a round ↓ goes back to the latest line.
struct ChatJumps: ViewModifier {
    /// The transcript's messages, top to bottom.
    let ids: [UUID]
    let proxy: ScrollViewProxy
    /// The view at the very end of the transcript.
    let end: String

    @State private var visible: [UUID] = []
    @State private var farFromEnd = false
    @State private var showPrevious = false
    @State private var lastJump: UUID?
    @State private var hide: Task<Void, Never>?
    /// The finger is taking the page back up. Read from the finger, never
    /// from the page's numbers: the lazy rows' heights are guesses until they
    /// come on screen, and each correction moves the offset and the distance
    /// from the end by up to a page, either way, mid-drag.
    @State private var goingUp = false
    /// The page moves under the finger or its flick, not for a jump, the
    /// keyboard or a growing reply.
    @State private var scrolling = false
    /// The page keeps to the reply's last line, until the finger goes back up.
    /// The scroll view's own anchor lets go when the reply grows while the
    /// page is still on its way to a message just sent.
    @State private var following = true
    @State private var scrolled = false
    /// Below the first message's top: there is something to go back to.
    @State private var belowStart = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far from the end the ↓ shows: more than a short reply's height.
    private static let downAfter: CGFloat = 240

    private struct Place: Equatable {
        var atEnd: Bool
        var farFromEnd: Bool
        var scrolled: Bool
        var belowStart: Bool
    }

    func body(content: Content) -> some View {
        content
            .gesture(VerticalPan(turned: turned))
            .onScrollPhaseChange { _, phase in
                scrolling = phase == .tracking || phase == .interacting || phase == .decelerating
                if scrolling { offerPrevious() }
                if phase == .interacting {
                    // Read on by hand: the next jump starts from the message on screen.
                    lastJump = nil
                    hide?.cancel()
                }
                if phase == .idle {
                    goingUp = false
                    if showPrevious { hideSoon() }
                }
            }
            .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { visible = $0 }
            .onScrollGeometryChange(for: Place.self) { geo in
                // What is left below the visible part. The keyboard and the
                // composer are insets, not text still to read.
                let below = geo.contentSize.height - geo.visibleRect.maxY
                return Place(atEnd: below <= Tokens.space6, farFromEnd: below > Self.downAfter,
                             scrolled: geo.contentOffset.y > 1, belowStart: geo.contentOffset.y > Tokens.space6)
            } action: { _, place in
                // Down there again by hand: the page follows once more.
                if place.atEnd, scrolling, !goingUp { following = true }
                farFromEnd = place.farFromEnd
                scrolled = place.scrolled
                belowStart = place.belowStart
                offerPrevious()
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, _ in
                if following, !scrolling { proxy.scrollTo(end, anchor: .bottom) }
            }
            .onChange(of: ids.count) { _, _ in
                following = true
                withAnimation(.koreSnappy.reduced(reduceMotion)) { proxy.scrollTo(end, anchor: .bottom) }
            }
            // Lines leave softly under the header, never cut across.
            .overlay(alignment: .top) { ScrollEdgeFade(edge: .top, shown: scrolled) }
            .overlay(alignment: .top) {
                ZStack { if showPrevious {
                    Button(action: previous) {
                        HStack(spacing: Tokens.space1) {
                            KoreIcon(name: "ArrowUp", size: 14)
                            Text("Previous message").font(.kore(.secondary, .medium))
                        }
                        .foregroundStyle(Color(token: Tokens.text))
                        .padding(.horizontal, Tokens.space3)
                        .frame(minHeight: 36)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        // 44 pt to the finger, however slim the pill reads.
                        .padding(.vertical, (KoreLayout.target - 36) / 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .padding(.top, Tokens.space1)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityIdentifier("chat-previous-message")
                } }
                .animation(.koreSnappy.reduced(reduceMotion), value: showPrevious)
            }
            .overlay(alignment: .bottom) {
                ZStack { if farFromEnd {
                    Button(action: toEnd) {
                        KoreIcon(name: "ArrowDown", size: 18)
                            .foregroundStyle(Color(token: Tokens.text))
                            .frame(width: KoreLayout.target, height: KoreLayout.target)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .glassEffect(.regular.interactive(), in: .circle)
                    .padding(.bottom, Tokens.space3)
                    .transition(.scale(scale: reduceMotion ? 1 : 0.8).combined(with: .opacity))
                    .accessibilityLabel("Latest message")
                    .accessibilityIdentifier("chat-scroll-to-end")
                } }
                .animation(.koreSnappy.reduced(reduceMotion), value: farFromEnd)
            }
    }

    /// The finger set off up the page, or turned back down it.
    private func turned(up: Bool) {
        goingUp = up
        if up { following = false; offerPrevious() } else { showPrevious = false }
    }

    /// Going up, away from the end and the start: the pill offers the way
    /// back to where the message began.
    private func offerPrevious() {
        if goingUp, scrolling, farFromEnd, belowStart, ids.count > 1 { showPrevious = true }
    }

    /// The top of the message on screen; once there, the one before it.
    private func previous() {
        guard let top = ids.first(where: visible.contains) else { return }
        following = false
        var target = top
        if top == lastJump, let index = ids.firstIndex(of: top), index > 0 { target = ids[index - 1] }
        lastJump = target
        Haptics.selection()
        withAnimation(.koreSnappy.reduced(reduceMotion)) { proxy.scrollTo(target, anchor: .top) }
        hideSoon()
    }

    private func toEnd() {
        Haptics.selection()
        showPrevious = false
        lastJump = nil
        following = true
        withAnimation(.koreSnappy.reduced(reduceMotion)) { proxy.scrollTo(end, anchor: .bottom) }
    }

    /// How long the pill stays once the scrolling up stops. UI tests on a
    /// loaded simulator pass `-chat.previousLinger` to read it in time.
    private static var linger: Double {
        let set = UserDefaults.standard.double(forKey: "chat.previousLinger")
        return set > 0 ? set : 2.5
    }

    /// The pill leaves a moment after the scrolling stops.
    private func hideSoon() {
        hide?.cancel()
        hide = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.linger))
            guard !Task.isCancelled else { return }
            showPrevious = false
        }
    }
}

/// Which way a finger takes a page, beside the page's own scrolling: told
/// once it has gone 12 points one way, and again when it turns.
private struct VerticalPan: UIGestureRecognizerRepresentable {
    let turned: (_ up: Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// How far the finger went since it last turned; down the screen
        /// (positive) takes the page up.
        var run: CGFloat = 0
        var up: Bool?

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let finger = context.coordinator
        if recognizer.state == .began { finger.run = 0; finger.up = nil }
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let step = recognizer.translation(in: nil).y
        recognizer.setTranslation(.zero, in: nil)
        guard step != 0 else { return }
        finger.run = (step > 0) == (finger.run > 0) ? finger.run + step : step
        let up = finger.run > 0
        guard abs(finger.run) > Tokens.space3, up != finger.up else { return }
        finger.up = up
        turned(up)
    }
}
