import SwiftUI

/// Getting around a long chat (UX pass 2026-12-20, from the Claude app):
/// ChatFollow with its ↓, and scrolling back up through a reply brings a
/// "Previous message" pill that jumps to the top of the message on screen,
/// then to the one before it.
struct ChatJumps: ViewModifier {
    let place: ChatPlace
    let answering: Bool
    let room: ChatRoom
    let proxy: ScrollViewProxy

    @State private var showPrevious = false
    @State private var lastJump: UUID?
    @State private var hide: Task<Void, Never>?
    /// The finger is taking the page back up. Read from the finger, never
    /// from the page's numbers: the lazy rows' heights are guesses until they
    /// come on screen, and each correction moves the offset and the distance
    /// from the end by up to a page, either way, mid-drag.
    @State private var goingUp = false
    /// The page moves under the finger or its flick, not for a jump or the
    /// keyboard.
    @State private var scrolling = false
    @State private var scrolled = false
    /// Below the first message's top: there is something to go back to.
    @State private var belowStart = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far from the end going up offers the way back to a message's start.
    private static let far: CGFloat = 240

    private var ids: [UUID] { place.messages }

    private struct Place: Equatable {
        var scrolled: Bool
        var belowStart: Bool
        var farFromEnd: Bool
    }

    func body(content: Content) -> some View {
        content
            .modifier(ChatFollow(place: place, answering: answering, room: room, proxy: proxy, button: latest))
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
            .onScrollGeometryChange(for: Place.self) { geometry in
                Place(scrolled: geometry.contentOffset.y > 1, belowStart: geometry.contentOffset.y > Tokens.space6,
                      farFromEnd: geometry.contentSize.height - geometry.visibleRect.maxY > Self.far)
            } action: { _, now in
                scrolled = now.scrolled
                belowStart = now.belowStart
                offerPrevious()
            }
            .onChange(of: place) { lastJump = nil }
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
    }

    private func latest(_ down: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            showPrevious = false
            lastJump = nil
            down()
        } label: {
            KoreIcon(name: "ArrowDown", size: 18)
                .foregroundStyle(Color(token: Tokens.text))
                .frame(width: KoreLayout.target, height: KoreLayout.target)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .glassEffect(.regular.interactive(), in: .circle)
        .padding(.bottom, Tokens.space3)
        .accessibilityLabel("Latest message")
        .accessibilityIdentifier("chat-scroll-to-end")
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) { ScrollEdgeFade(edge: .bottom, height: KoreLayout.target + Tokens.space8) }
    }

    /// The finger set off up the page, or turned back down it.
    private func turned(up: Bool) {
        goingUp = up
        if up { offerPrevious() } else { showPrevious = false }
    }

    /// Going up, away from the end and the start: the pill offers the way
    /// back to where the message began.
    private func offerPrevious() {
        if goingUp, scrolling, room.hidden > Self.far, belowStart, ids.count > 1 { showPrevious = true }
    }

    /// The top of the message on screen; once there, the one before it.
    private func previous() {
        guard let top = ids.first(where: room.visible.contains) else { return }
        var target = top
        if top == lastJump, let index = ids.firstIndex(of: top), index > 0 { target = ids[index - 1] }
        lastJump = target
        Haptics.selection()
        withAnimation(.koreSnappy.reduced(reduceMotion)) { proxy.scrollTo(target, anchor: .top) }
        hideSoon()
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
