import SwiftUI

/// The place of a chat's last question and answer on the page, on both apps: a
/// question just sent goes to the top, and there is room under it for it to
/// stay there while the answer is on its way and once it is whole.
struct ChatRoom: Equatable {
    /// The bare space over a question at the top, between it and its answer,
    /// and from the answer to the end of the page.
    let top, gap, tail: CGFloat
    /// The question sent here; nil in a chat only opened, which shows its end.
    var question: UUID?
    /// The heights of the page in sight, the last question and its answer.
    var page: CGFloat = 0, asked: CGFloat = 0, answer: CGFloat = 0

    init(top: CGFloat, gap: CGFloat, tail: CGFloat) { (self.top, self.gap, self.tail) = (top, gap, tail) }

    /// The least height of the answer that keeps its question at the top.
    var least: CGFloat { question == nil ? 0 : max(0, page - top - asked - gap - tail) }

    /// How much of the answer is hidden below, when `below` of the whole page
    /// is: the bare room under it is nothing to read.
    func hidden(below: CGFloat) -> CGFloat { below - tail - max(0, least - answer) }

    /// Where on the page, from 0 to 1, a question's own point goes for its top
    /// to stand under the bare space.
    var anchor: UnitPoint { UnitPoint(x: 0.5, y: page - asked > top ? top / (page - asked) : 0) }

    /// Down goes first to the start of an answer not reached yet, then to the end.
    func start(of answer: UUID?, visible: [UUID]) -> UUID? {
        answer.map(visible.contains) == false ? question : nil
    }
}

/// A chat's messages as the page follows them.
struct ChatPlace: Equatable {
    let chat: UUID
    let messages: [UUID]
    /// The last question, and the answer after it.
    let question, answer: UUID?

    init(_ conversation: Conversation) {
        chat = conversation.id
        messages = conversation.messages.map(\.id)
        let last = Array(conversation.messages.suffix(2))
        let paired = last.count == 2 && last[0].role == .user && last[1].role == .assistant
        question = paired ? last[0].id : nil
        answer = paired ? last[1].id : nil
    }

    /// The question sent since `earlier`, in the same chat.
    func asked(since earlier: ChatPlace) -> UUID? {
        chat == earlier.chat && messages.count > earlier.messages.count ? question : nil
    }
}

extension View {
    /// Tells `room` how tall the last question and answer are, and leaves the
    /// answer the room it needs.
    func chatRoom(_ room: Binding<ChatRoom>, _ id: UUID, in place: ChatPlace) -> some View {
        modifier(ChatRoomPart(room: room, part: id == place.question ? .question : id == place.answer ? .answer : nil))
    }
}

private struct ChatRoomPart: ViewModifier {
    enum Part { case question, answer }
    private struct Height: Equatable {
        let part: Part?
        let height: CGFloat
    }

    @Binding var room: ChatRoom
    let part: Part?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Height.self) { [part] in Height(part: part, height: part == nil ? 0 : $0.size.height) } action: { now in
                switch now.part {
                case .question: room.asked = now.height
                case .answer: room.answer = now.height
                case nil: break
                }
            }
            .frame(minHeight: part == .answer ? room.least : nil, alignment: .top)
    }
}

// MARK: - An answer comes in

extension View {
    /// A piece of an answer that has just come whole: it fades and rises into
    /// place, `order` pieces after the first. `live` is false for one that was
    /// there all along.
    func arrives(_ live: Bool, order: Int = 0) -> some View { modifier(Arrival(live: live, order: order)) }
}

private struct Arrival: ViewModifier {
    let live: Bool
    let order: Int
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = here || !live || reduceMotion
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .onAppear { withAnimation(.koreSmooth.delay(Double(min(order, 4)) * 0.045)) { here = true } }
    }
}
