import SwiftUI

/// Getting around a chat on the Mac: a question just sent goes to the top and
/// the page stays there, and over text still to read a round ↓ goes to the
/// start of a new answer, then to the end.
struct MacChatJumps: ViewModifier {
    /// The id of the whole page, its bottom margin included.
    static let page = "page"

    let place: ChatPlace
    /// An answer is on its way.
    let answering: Bool
    @Binding var room: ChatRoom
    let proxy: ScrollViewProxy

    @State private var visible: [UUID] = []
    /// Some of the last answer is still below.
    @State private var covered = false
    /// The question keeps its place while the answer is on its way and the
    /// heights around it settle, until the page is scrolled by hand.
    @State private var keeping = false

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting { keeping = false }
            }
            .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { visible = $0 }
            .onScrollGeometryChange(for: Bool.self) { [room] geometry in
                room.hidden(below: geometry.contentSize.height - geometry.visibleRect.maxY) > 0
            } action: { _, now in covered = now }
            .onScrollGeometryChange(for: CGSize.self) { CGSize(width: $0.visibleRect.height, height: $0.contentSize.height) } action: { _, now in
                room.page = now.width
                if keeping, answering { toQuestion() }
            }
            .onAppear { if answering, let question = place.question { ask(question) } }
            .onChange(of: place) { before, now in
                if let question = now.asked(since: before) {
                    ask(question)
                } else if now.chat != before.chat {
                    room.question = nil
                    toEnd()
                }
            }
            .overlay(alignment: .bottom) { edge }
            .overlay(alignment: .bottom) {
                ZStack { if covered { down.transition(.scale(scale: MacTokens.reduceMotion ? 1 : 0.8).combined(with: .opacity)) } }
                    .animation(MacTokens.snappy, value: covered)
            }
    }

    /// Lines leave softly under ↓, never cut across.
    private var edge: some View {
        LinearGradient(colors: [MacTokens.surface, MacTokens.surface.opacity(0)], startPoint: .bottom, endPoint: .top)
            .frame(height: FloatingRoundButton.size + MacTokens.space8)
            .opacity(covered ? 1 : 0)
            .toneFade(covered)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var down: some View {
        FloatingRoundButton(icon: "ArrowDown", help: "Latest message") {
            if let question = room.start(of: place.answer, visible: visible) { ask(question) } else { toEnd() }
        }
        .accessibilityIdentifier("chat-scroll-to-end")
        .padding(.bottom, MacTokens.space3)
    }

    private func ask(_ question: UUID) {
        room.question = question
        keeping = true
        toQuestion()
    }

    private func toQuestion() {
        guard let question = room.question else { return }
        withAnimation(MacTokens.smooth) { proxy.scrollTo(question, anchor: room.anchor) }
    }

    private func toEnd() {
        keeping = false
        withAnimation(MacTokens.smooth) { proxy.scrollTo(Self.page, anchor: .bottom) }
    }
}
