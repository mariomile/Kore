import XCTest
@testable import Kore_Native

/// Delete with Undo, and a rename that stays.
@MainActor
final class ChatHistoryTests: XCTestCase {
    private var made: [UUID] = []

    override func tearDown() async throws {
        let history = ChatHistory()
        history.undoTime = .zero
        made.forEach(history.delete)
        for _ in 0..<100 where !history.deleted.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func saved(_ title: String, in history: ChatHistory) -> UUID {
        let chat = Conversation(title: title, messages: [ChatMessage(role: .user, text: "Where is the map?")])
        history.save(chat)
        made.append(chat.id)
        return chat.id
    }

    func testUndoBringsBackEveryChatJustDeleted() {
        let history = ChatHistory()
        let first = saved("First", in: history), second = saved("Second", in: history)
        history.delete(first)
        history.delete(second)
        XCTAssertEqual(history.deleted.map(\.id), [first, second])
        XCTAssertTrue(ChatHistory.storedIDs().isDisjoint(with: [first, second]))
        history.undoDelete()
        XCTAssertTrue(history.deleted.isEmpty)
        XCTAssertEqual(history.conversation(first)?.title, "First")
        XCTAssertTrue(ChatHistory.storedIDs().isSuperset(of: [first, second]))
        XCTAssertNotNil(ChatHistory().conversation(second), "and the next launch has it")
    }

    func testADeletedChatIsGoneOnceUndoIsOver() async throws {
        let history = ChatHistory()
        history.undoTime = .milliseconds(20)
        let id = saved("Gone", in: history)
        history.delete(id)
        for _ in 0..<200 where !history.deleted.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        history.undoDelete()
        XCTAssertNil(history.conversation(id))
        XCTAssertNil(ChatHistory().conversation(id))
    }

    func testAChatBroughtBackAsKoreClosedOutlivesTheNextLaunch() throws {
        let history = ChatHistory()
        let kept = saved("Kept", in: history), gone = saved("Gone", in: history)
        let chat = try XCTUnwrap(history.conversation(kept))
        history.delete(kept)
        history.delete(gone)
        // Undo had written its file, not yet taken away the one set aside.
        try ChatHistory.store(chat)
        ChatHistory.finishDeletions()
        XCTAssertEqual(ChatHistory().conversation(kept)?.title, "Kept")
        XCTAssertNil(ChatHistory().conversation(gone))
    }

    func testTheOpenChatKeepsItsNewNameAndPin() {
        let chat = ChatController()
        let id = saved("Old name", in: chat.history)
        chat.open(id)
        chat.rename(id, to: "  New name ")
        chat.setPinned(true, id)
        // Any later save writes the open chat whole.
        chat.model = .apple
        XCTAssertEqual(chat.history.conversation(id)?.title, "New name")
        XCTAssertEqual(chat.history.conversation(id)?.pinned, true)
        chat.rename(id, to: "  ")
        XCTAssertEqual(chat.current.title, "New name")
    }

    func testUndoOpensTheChatThatWasOnScreen() {
        let chat = ChatController()
        let id = saved("On screen", in: chat.history)
        chat.open(id)
        chat.delete(id)
        XCTAssertTrue(chat.isEmpty)
        chat.undoDelete()
        XCTAssertEqual(chat.current.id, id)
    }

    func testUndoLeavesAnotherOpenChatAlone() {
        let chat = ChatController()
        let id = saved("On screen", in: chat.history), other = saved("Other", in: chat.history)
        chat.open(id)
        chat.delete(id)
        chat.open(other)
        chat.undoDelete()
        XCTAssertEqual(chat.current.id, other)
        XCTAssertNotNil(chat.history.conversation(id))
    }
}
