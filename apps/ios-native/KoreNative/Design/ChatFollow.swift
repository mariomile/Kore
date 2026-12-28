import SwiftUI

/// How a chat's page moves by itself, on both apps: to the end of a chat just
/// opened, and to a question just sent, which goes to the top. After that only
/// the user moves it: `button` puts ↓ over text still to read, which goes to
/// the start of a new answer, then to the end.
struct ChatFollow<Down: View>: ViewModifier {
    /// The id of the view at the very end of the messages.
    static var end: String { "chat-end" }
    /// The id of the end of the last answer, above the bare room under it.
    static var answerEnd: String { "chat-answer-end" }

    let place: ChatPlace
    /// An answer is on its way.
    let answering: Bool
    let room: ChatRoom
    let proxy: ScrollViewProxy
    @ViewBuilder let button: (_ down: @escaping () -> Void) -> Down

    private enum Goal: Equatable { case message(UUID), answerEnd, end }

    /// Where the page is on its way to. The heights of lazy rows are guesses
    /// until they come on screen, so it aims again when they change.
    @State private var goal: Goal?
    @State private var arrival: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting { goal = nil }
            }
            .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { room.visible = $0 }
            .onScrollGeometryChange(for: ChatRoom.Sight.self) { geometry in
                // `visibleRect` runs on under the composer and the keyboard.
                let height = geometry.containerSize.height, foot = height - geometry.contentInsets.bottom
                return ChatRoom.Sight(container: height, page: foot - geometry.contentInsets.top, content: geometry.contentSize.height,
                                      below: geometry.contentSize.height - geometry.contentOffset.y - foot)
            } action: { before, now in
                room.see(now)
                if before.page != now.page || before.content != now.content { aim() }
            }
            .defaultScrollAnchor(.bottom)
            // A chat only opened keeps to its end while its rows find their height.
            .defaultScrollAnchor(room.question == nil ? .bottom : .top, for: .sizeChanges)
            .onAppear { if answering, let question = place.question { ask(question) } }
            .onChange(of: place) { before, now in
                if let question = now.newQuestion(since: before) {
                    ask(question)
                } else if now.chat != before.chat {
                    room.question = nil
                    go(to: .end)
                }
            }
            // Retry in a chat only opened: its new answer is one to wait for.
            .onChange(of: answering) { if answering, room.question == nil { room.question = place.question } }
            .overlay(alignment: .bottom) {
                ZStack { if room.covered { button(down).transition(.opacity) } }
                    .animation(.koreSnappy.reduced(reduceMotion), value: room.covered)
            }
    }

    private func ask(_ question: UUID) {
        room.question = question
        go(to: .message(question))
    }

    private func down() {
        go(to: room.start(of: place.answer).map(Goal.message) ?? (room.question == nil ? .end : .answerEnd))
    }

    private func go(to goal: Goal) {
        self.goal = goal
        aim()
        arrival?.cancel()
        arrival = Task {
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { self.goal = nil }
        }
    }

    private func aim() {
        withAnimation(.koreSmooth.reduced(reduceMotion)) {
            switch goal {
            case .message(let id): proxy.scrollTo(id, anchor: id == room.question ? UnitPoint(x: 0.5, y: room.questionAnchor) : .top)
            case .answerEnd: proxy.scrollTo(Self.answerEnd, anchor: .bottom)
            case .end: proxy.scrollTo(Self.end, anchor: .bottom)
            case nil: break
            }
        }
    }
}

extension View {
    /// Tells `room` how tall the last question and answer are, and leaves the
    /// answer the room it needs.
    func chatRoom(_ room: ChatRoom, _ id: UUID, in place: ChatPlace) -> some View {
        modifier(ChatRoomPart(room: room, part: id == place.question ? .question : id == place.answer ? .answer : nil))
    }
}

private struct ChatRoomPart: ViewModifier {
    enum Part { case question, answer }
    private struct Height: Equatable {
        let part: Part?
        let height: CGFloat
    }

    let room: ChatRoom
    let part: Part?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Height.self) { [part] in Height(part: part, height: part == nil ? 0 : $0.size.height) } action: { now in
                switch now.part {
                case .question: room.questionHeight = now.height
                case .answer: room.answerHeight = now.height
                case nil: break
                }
            }
            .background(alignment: .bottom) {
                if part == .answer {
                    Color.clear.frame(height: 1)
                        .alignmentGuide(.bottom) { $0[.bottom] - room.tail }
                        .id(ChatFollow<EmptyView>.answerEnd)
                }
            }
            .frame(minHeight: part == .answer ? room.least : nil, alignment: .top)
    }
}
