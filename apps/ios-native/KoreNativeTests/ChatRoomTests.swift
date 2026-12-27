import XCTest
@testable import Kore_Native

/// Where a question just sent stands, and what ↓ is for.
final class ChatRoomTests: XCTestCase {
    /// A page of 600 with a question of 40 at its top.
    private func room(answer: CGFloat, asked: Bool = true) -> ChatRoom {
        var room = ChatRoom(top: 30, gap: 20, tail: 10)
        room.question = asked ? UUID() : nil
        (room.page, room.asked, room.answer) = (600, 40, answer)
        return room
    }

    func testAShortAnswerLeavesItsQuestionAtTheTop() {
        // 30 over the question, 40, 20, the answer's 500, 10 at the end.
        XCTAssertEqual(room(answer: 100).least, 500)
        XCTAssertEqual(room(answer: 100, asked: false).least, 0, "a chat only opened ends where it ends")
    }

    func testOnlyTextStillToReadCallsForTheArrow() {
        XCTAssertLessThanOrEqual(room(answer: 100).hidden(below: 300), 0, "bare room under a short answer")
        XCTAssertLessThanOrEqual(room(answer: 500).hidden(below: 10), 0, "the end's margin")
        XCTAssertEqual(room(answer: 900).hidden(below: 410), 400)
        XCTAssertEqual(room(answer: 900, asked: false).hidden(below: 410), 400)
    }

    func testTheQuestionStandsUnderTheBareSpace() {
        // The same point of the question and of the page: 30 = y * (600 - 40).
        XCTAssertEqual(room(answer: 0).anchor.y * (600 - 40), 30, accuracy: 0.001)
        var long = room(answer: 0)
        long.asked = 900
        XCTAssertEqual(long.anchor.y, 0, "a question taller than the page starts at its top")
    }

    func testDownGoesToTheStartOfAnAnswerNotSeenYet() {
        let room = room(answer: 900), answer = UUID()
        XCTAssertEqual(room.start(of: answer, visible: []), room.question)
        XCTAssertNil(room.start(of: answer, visible: [answer]))
    }

    func testAQuestionIsAskedOnlyInItsOwnChat() {
        var chat = Conversation(title: "")
        let empty = ChatPlace(chat)
        chat.messages = [ChatMessage(role: .user, text: "What is open?"), ChatMessage(role: .assistant, text: "")]
        let asked = ChatPlace(chat)
        XCTAssertEqual(asked.asked(since: empty), chat.messages[0].id)
        XCTAssertNil(asked.asked(since: asked), "Retry moves nothing")
        XCTAssertNil(ChatPlace(Conversation(title: "", messages: chat.messages)).asked(since: empty), "another chat")
    }
}
