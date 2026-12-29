import XCTest
@testable import Kore_Native

/// Words typed in a chat and not sent stay in that chat.
@MainActor
final class ChatDraftsTests: XCTestCase {
    private var made: [UUID] = []
    private var file: URL!

    override func setUp() async throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString).json")
    }

    override func tearDown() async throws {
        let history = ChatHistory()
        history.undoTime = .zero
        made.forEach(history.delete)
        for _ in 0..<100 where !history.deleted.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try? FileManager.default.removeItem(at: file)
    }

    private func saved(_ title: String, error: String? = nil) -> UUID {
        let history = ChatHistory()
        let chat = Conversation(title: title, messages: [ChatMessage(role: .user, text: "Where is the map?"), ChatMessage(role: .assistant, text: "Here.", error: error)])
        history.save(chat)
        made.append(chat.id)
        return chat.id
    }

    private func drafts() -> ChatDrafts { ChatDrafts(file: file, chats: ChatHistory.storedIDs()) }

    func testEachChatKeepsItsOwnWords() {
        let map = saved("Map"), tent = saved("Tent"), chat = ChatController(drafts: drafts())
        chat.draft = "What about"
        chat.open(map)
        XCTAssertEqual(chat.draft, "")
        chat.draft = "And the legend"
        chat.open(tent)
        XCTAssertEqual(chat.draft, "")
        chat.open(map)
        XCTAssertEqual(chat.draft, "And the legend")
        chat.newChat()
        XCTAssertEqual(chat.draft, "What about")
    }

    /// The iPhone's chat page starts over each time it opens.
    func testAChatLeftWithWordsNotSentIsThereAgain() {
        let map = saved("Map"), kept = drafts(), chat = ChatController(drafts: kept)
        chat.open(map)
        chat.draft = "And the legend"
        let back = ChatController(drafts: kept)
        XCTAssertEqual(back.current.id, map)
        XCTAssertEqual(back.draft, "And the legend")
        back.newChat()
        XCTAssertTrue(ChatController(drafts: kept).isEmpty, "a new chat was asked for: the other keeps its words in the list")
    }

    /// It may still be answering behind the closed page.
    func testAChatThatIsNotSettledIsNotOpenedAgain() {
        let map = saved("Map", error: "Interrupted"), kept = drafts(), chat = ChatController(drafts: kept)
        chat.open(map)
        chat.draft = "And the legend"
        let back = ChatController(drafts: kept)
        XCTAssertTrue(back.isEmpty)
        back.open(map)
        XCTAssertEqual(back.draft, "And the legend")
    }

    func testTheWordsOutliveTheAppButNotTheirChat() async throws {
        let map = saved("Map"), gone = saved("Gone"), kept = drafts(), chat = ChatController(drafts: kept)
        chat.draft = "A new question"
        chat.open(gone)
        chat.draft = "Never sent"
        chat.open(map)
        chat.draft = "And the legend"
        kept.flush()
        let history = ChatHistory()
        history.undoTime = .zero
        history.delete(gone)
        for _ in 0..<100 where !history.deleted.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let next = drafts()
        XCTAssertEqual(next.open, map)
        XCTAssertEqual(next[.chat(map)], "And the legend")
        XCTAssertEqual(next[.new], "A new question")
        XCTAssertEqual(next[.chat(gone)], "")
    }

    func testARequestOfKoresLeavesThePersonsWords() {
        let chat = ChatController(drafts: drafts())
        chat.draft = "What about"
        chat.newChat()
        chat.suggest("Suggest fields for Book")
        XCTAssertEqual(chat.draft, "Suggest fields for Book")
        chat.draft = "Suggest fields for Trip"
        XCTAssertEqual(chat.draft, "Suggest fields for Trip")
        chat.newChat()
        XCTAssertEqual(chat.draft, "What about")
    }

    /// Two answers stopped one after the other: what the first saved is still
    /// said, and a private note is not named.
    func testTheNoteCoversEveryAnswerCutOff() {
        func answer(_ paths: [String], stopped: Bool?) -> ChatMessage {
            ChatMessage(role: .assistant, text: "", activity: paths.map { ToolActivity(tool: "append_to_note", summary: "Added to \($0)", paths: [$0]) }, stopped: stopped)
        }
        let chat = [answer(["old.md"], stopped: nil), answer(["plan.md", "secret.md"], stopped: true),
                    ChatMessage(role: .user, text: "Only that"), answer([], stopped: true)]
        let note = ChatRetry.note(after: ChatRetry.cutOff(in: chat)) { $0.paths == ["secret.md"] } ?? ""
        XCTAssertTrue(note.contains("plan.md"))
        XCTAssertTrue(note.contains("on a private note"))
        XCTAssertFalse(note.contains("secret.md"))
        XCTAssertFalse(note.contains("old.md"), "that answer got to its end")
        XCTAssertNil(ChatRetry.note(after: ChatRetry.cutOff(in: [chat[0]])) { _ in false })
    }
}
