import Foundation
import Observation

/// The place of a chat's last question and answer on the page, on both apps: a
/// question just sent goes to the top, and there is room under it for it to
/// stay there while the answer is on its way and once it is whole.
@Observable
final class ChatRoom {
    /// A chat's scroll view as it stands.
    struct Sight: Equatable {
        /// The scroll view, bars and keyboard included.
        var container = CGSize.zero
        /// What is in sight of it, the height of all the messages, and how
        /// much of them is still below.
        var page: CGFloat = 0, content: CGFloat = 0, below: CGFloat = 0
    }

    /// The bare space over a question at the top, between it and its answer,
    /// and from the answer to the end of the page.
    let top, gap, tail: CGFloat
    /// The question sent here; nil in a chat only opened, which shows its end.
    var question: UUID? { didSet { settle() } }
    /// The heights of the last question and its answer.
    @ObservationIgnored var questionHeight: CGFloat = 0 { didSet { settle() } }
    @ObservationIgnored var answerHeight: CGFloat = 0 { didSet { settle() } }
    @ObservationIgnored private(set) var sight = Sight()
    /// The messages on screen.
    @ObservationIgnored var visible: [UUID] = []
    /// The page with no keyboard over it.
    @ObservationIgnored private var page: CGFloat = 0

    /// The least height of the answer that keeps its question at the top.
    private(set) var least: CGFloat = 0
    /// Some of the last answer is still below.
    private(set) var covered = false

    init(top: CGFloat, gap: CGFloat, tail: CGFloat) { (self.top, self.gap, self.tail) = (top, gap, tail) }

    /// The scroll view changed. The keyboard takes from the page only for a
    /// moment; a turned or resized one is another page.
    func see(_ now: Sight) {
        page = now.container == sight.container ? max(page, now.page) : now.page
        sight = now
        settle()
    }

    /// How much of the answer is hidden below: the bare room under it is
    /// nothing to read.
    var hidden: CGFloat { sight.below - tail - max(0, least - answerHeight) }

    /// Where on the page, from 0 to 1, a question's own point goes for its top
    /// to stand under the bare space.
    var questionAnchor: CGFloat { sight.page - questionHeight > top ? top / (sight.page - questionHeight) : 0 }

    /// Where ↓ goes first: the start of an answer not reached yet, with its
    /// question over it unless that would fill the page.
    func start(of answer: UUID?) -> UUID? {
        guard let question, let answer, !visible.contains(answer) else { return nil }
        return questionHeight < sight.page / 2 ? question : answer
    }

    private func settle() {
        let least = question == nil ? 0 : max(0, page - top - questionHeight - gap - tail)
        if least != self.least { self.least = least }
        let covered = hidden > 0
        if covered != self.covered { self.covered = covered }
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
    func newQuestion(since earlier: ChatPlace) -> UUID? {
        chat == earlier.chat && messages.count > earlier.messages.count ? question : nil
    }
}
