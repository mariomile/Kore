import SwiftUI

/// Getting around a long chat (UX pass 2026-12-20, from the Claude app):
/// scrolling back up through a reply brings a "Previous message" pill that
/// jumps to the top of the message on screen, then to the one before it;
/// away from the end, a round ↓ goes back to the latest line.
enum ChatTrace {
    nonisolated(unsafe) static var text = ""
    static func add(_ line: String) {
        text += String(format: "%.2f ", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)) + line + "\n"
        guard let vault = UserDefaults.standard.string(forKey: "KoreVaultPath") else { return }
        try? text.write(toFile: vault + "/chat-trace.txt", atomically: true, encoding: .utf8)
    }
}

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
    /// How far up (negative: down) the page has gone since it last turned:
    /// a slow drag moves it a fraction of a point a frame.
    @State private var run: CGFloat = 0
    /// Only the finger's scrolling counts: the keyboard leaving, a reply
    /// growing or a jump moves the page too, and must not show or hide the pill.
    @State private var byFinger = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far from the end the ↓ shows: more than a short reply's height.
    private static let downAfter: CGFloat = 240

    private struct Geometry: Equatable {
        var offset: CGFloat
        /// What the scrolling is measured by. The offset is no measure: a
        /// lazy row above that comes on screen taller than the list guessed
        /// moves it down while the finger goes up, and so does the keyboard.
        var fromEnd: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                // Tracking too: a slow drag can move the page before the
                // phase reads as interacting.
                byFinger = phase == .tracking || phase == .interacting || phase == .decelerating
                if !byFinger { run = 0 }
                ChatTrace.add("phase \(phase) finger \(byFinger)")
                // Read on by hand: the next jump starts from the message on screen.
                if phase == .interacting { lastJump = nil }
            }
            .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { visible = $0 }
            .onScrollGeometryChange(for: Geometry.self) { geo in
                Geometry(offset: geo.contentOffset.y,
                         fromEnd: geo.contentSize.height + geo.contentInsets.bottom - geo.contentOffset.y - geo.containerSize.height)
            } action: { old, new in
                let far = new.fromEnd > Self.downAfter
                if far != farFromEnd { farFromEnd = far }
                // Going up, away from the end and the start: the pill offers
                // the way back to where the message began.
                let step = new.fromEnd - old.fromEnd
                ChatTrace.add("o \(Int(new.offset)) e \(Int(new.fromEnd)) s \(Int(step)) r \(Int(run)) f \(byFinger) p \(showPrevious)")
                guard byFinger, step != 0 else { return }
                run = (step > 0) == (run > 0) ? run + step : step
                if run > Tokens.space3, far, new.offset > Tokens.space6, ids.count > 1 {
                    if !showPrevious { showPrevious = true }
                    hideSoon()
                } else if run < -Tokens.space3, showPrevious {
                    showPrevious = false
                }
            }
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

    /// The top of the message on screen; once there, the one before it.
    private func previous() {
        guard let top = ids.first(where: visible.contains) else { return }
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
        withAnimation(.koreSnappy.reduced(reduceMotion)) { proxy.scrollTo(end, anchor: .bottom) }
    }

    /// How long the pill stays once the scrolling up stops. UI tests on a
    /// loaded simulator pass `-chat.previousLinger` to read it in time.
    private static var linger: Double {
        let set = UserDefaults.standard.double(forKey: "chat.previousLinger")
        return set > 0 ? set : 2.5
    }

    /// The pill leaves a moment after the scrolling up stops.
    private func hideSoon() {
        hide?.cancel()
        hide = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.linger))
            guard !Task.isCancelled else { return }
            ChatTrace.add("linger over")
            showPrevious = false
        }
    }
}
