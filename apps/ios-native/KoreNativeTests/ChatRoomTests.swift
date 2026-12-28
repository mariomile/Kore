import XCTest
@testable import Kore_Native

/// Where a question just sent stands, and what ↓ is for.
final class ChatRoomTests: XCTestCase {
    /// A page of 600, all in sight, with a question of 40 at its top, and `below` out of sight.
    private func room(answer: CGFloat, question: CGFloat = 40, asked: Bool = true, below: CGFloat = 0) -> ChatRoom {
        let room = ChatRoom(top: 30, gap: 20, tail: 10)
        room.question = asked ? UUID() : nil
        room.questionHeight = question
        room.answerHeight = answer
        room.see(page(600))
        room.scroll = scroll(below: below)
        return room
    }

    private func page(_ height: CGFloat, in container: CGSize = CGSize(width: 400, height: 600)) -> ChatRoom.Page {
        ChatRoom.Page(container: container, height: height)
    }

    /// Messages of 5000 with `below` of them under a page of 600.
    private func scroll(below: CGFloat) -> ChatRoom.Scroll {
        ChatRoom.Scroll(content: 5000, above: 5000 - 600 - below)
    }

    func testAShortAnswerLeavesItsQuestionAtTheTop() {
        // 30 over the question, 40, 20, the answer's 500, 10 at the end.
        XCTAssertEqual(room(answer: 100).least, 500)
        XCTAssertEqual(room(answer: 100, asked: false).least, 0, "a chat only opened ends where it ends")
    }

    func testTheKeyboardTakesNoRoomATurnedPageIsAnother() {
        let room = room(answer: 100)
        room.see(page(300))
        XCTAssertEqual(room.least, 500, "the keyboard is up")
        room.see(page(250, in: CGSize(width: 800, height: 400)))
        XCTAssertEqual(room.least, 300, "turned on its side")
    }

    func testOnlyTextStillToReadCallsForTheArrow() {
        XCTAssertFalse(room(answer: 100, below: 300).covered, "bare room under a short answer")
        XCTAssertFalse(room(answer: 500, below: 10).covered, "the end's margin")
        XCTAssertTrue(room(answer: 900, below: 410).covered)
        XCTAssertTrue(room(answer: 900, asked: false, below: 410).covered)
        let waiting = room(answer: 44)
        XCTAssertFalse(waiting.covered)
        waiting.answerHeight = 900
        waiting.scroll = scroll(below: 400)
        XCTAssertTrue(waiting.covered, "a long answer came")
    }

    func testAnAnswerUnderTheKeyboardCallsForTheArrow() {
        let room = room(answer: 400)
        XCTAssertFalse(room.covered, "it fits the page")
        room.see(page(300))
        XCTAssertTrue(room.covered, "its last lines are under the keyboard")
    }

    func testDownEndsOnTheTextNotOnTheBareRoomUnderIt() throws {
        let room = room(answer: 400)
        room.see(page(300))
        // The answer's row of 500 goes up 110: its 400 and the margin of 10 end the page of 300.
        XCTAssertEqual(try XCTUnwrap(room.endAnchor) * (300 - 500), -110, accuracy: 0.001)
        XCTAssertNil(self.room(answer: 900).endAnchor, "nothing bare under a long one")
        XCTAssertNil(self.room(answer: 900, asked: false).endAnchor)
    }

    func testGoingUpOffersTheWayBackOnlyFarFromTheEnd() {
        XCTAssertFalse(room(answer: 100).far)
        XCTAssertTrue(room(answer: 100, below: 300).far, "the bare room counts: the page rests on it")
        let typing = room(answer: 100)
        typing.see(page(300))
        XCTAssertFalse(typing.far, "the keyboard doesn't")
    }

    func testTheQuestionStandsUnderTheBareSpace() {
        // The same point of the question and of the page: 30 = y * (600 - 40).
        XCTAssertEqual(room(answer: 0).questionAnchor * (600 - 40), 30, accuracy: 0.001)
        XCTAssertEqual(room(answer: 0, question: 900).questionAnchor, 0, "one taller than the page starts at its top")
    }

    func testDownGoesToTheStartOfAnAnswerNotSeenYet() {
        let short = room(answer: 900), long = room(answer: 900, question: 700), answer = UUID()
        XCTAssertEqual(short.start(of: answer), short.question)
        XCTAssertEqual(long.start(of: answer), answer, "its question fills the page")
        short.visible = [answer]
        XCTAssertNil(short.start(of: answer))
        XCTAssertNil(room(answer: 900, asked: false).start(of: answer), "a chat only opened goes to its end")
    }

    func testAQuestionIsAskedOnlyInItsOwnChat() {
        var chat = Conversation(title: "")
        let empty = ChatPlace(chat)
        chat.messages = [ChatMessage(role: .user, text: "What is open?"), ChatMessage(role: .assistant, text: "")]
        let asked = ChatPlace(chat)
        XCTAssertEqual(asked.newQuestion(since: empty), chat.messages[0].id)
        XCTAssertNil(asked.newQuestion(since: asked), "Retry moves nothing")
        XCTAssertNil(ChatPlace(Conversation(title: "", messages: chat.messages)).newQuestion(since: empty), "another chat")
    }
}
