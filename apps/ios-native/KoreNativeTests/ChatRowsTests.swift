import XCTest
@testable import Kore_Native

/// What a row of the chats list says, and what a search finds.
final class ChatRowsTests: XCTestCase {
    private func chat(_ title: String = "Trail map", _ messages: ChatMessage..., model: ChatModelChoice? = nil) -> Conversation {
        Conversation(title: title, messages: messages, model: model)
    }
    private func asked(_ text: String) -> ChatMessage { ChatMessage(role: .user, text: text) }
    private func answered(_ text: String, error: String? = nil, onDevice: Bool? = nil) -> ChatMessage {
        ChatMessage(role: .assistant, text: text, error: error, onDevice: onDevice)
    }

    // MARK: The line under the title

    func testTheLastAnswerReadsAsPlainWords() {
        let answer = """
        ## Two things

        ::note{path="Maps/Ridge.md"}
        | Tent | Weight |
        |---|---|
        ![[ridge.png]]
        > - [ ] The [[Offline tiles|tiles]] and **the first** `screen`
        ---
        ```swift
        let secret = 1
        ```
        1. Then [the site](https://example.com)
        """
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("What is left?"), answered(answer))),
                       "Two things The tiles and the first screen Then the site")
    }

    func testAQuestionWithNoAnswerYetSaysTheQuestion() {
        let question = "What is left?" + ChatMessage.attaching(["[[Map]] (path: Map.md)"])
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked(question))), "What is left?")
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked(ChatMessage.attaching(["[[Map]] (path: Map.md)"])))), "Attached notes")
        XCTAssertEqual(ChatPreview.line(of: chat("T", ChatMessage(role: .user, text: "", images: ["one.jpg"]))), "Photo")
    }

    func testAnAnswerThatNeverCameSaysWhy() {
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("Go"), answered(""))), "Stopped before the end")
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("Go"), answered("", error: ChatError.interrupted.localizedDescription))), "Stopped before the end")
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("Go"), answered("", error: "No credit left."))), "No credit left.")
    }

    func testAnAnswerCutShortSaysSoWhateverItWrote() {
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("Go"), answered("Ten hikers", error: "No credit left."))), "Stopped before the end")
        var reply = answered("Ten hikers")
        reply.stopped = true
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("Go"), reply)), "Stopped before the end")
    }

    func testAnOnDeviceAnswerIsNeverShown() {
        let private_ = answered("The diagnosis is in Health", onDevice: true)
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("Go"), private_)), "On this device")
        XCTAssertEqual(ChatPreview.line(of: chat("T", asked("Go"), model: .apple)), "On this device")
    }

    // MARK: Search

    private func lit(_ text: FoundText?) -> String? { text.flatMap { text in text.match.map { String(text.text[$0]) } } }

    func testASearchFindsAnAnswerAndOpensNearTheWord() throws {
        let long = "We went through every sheet of the old survey and then chose the ridge path for the hikers."
        let rows = ChatRow.rows([chat("Summer", asked("Which?"), answered(long)), chat("Winter", asked("Snow?"))], saying: "RIDGE")
        XCTAssertEqual(rows.map(\.conversation.title), ["Summer"])
        XCTAssertEqual(lit(rows.first?.line), "ridge")
        XCTAssertTrue(try XCTUnwrap(rows.first).line.text.hasPrefix("…"))
        XCTAssertNil(rows.first?.title.match)
    }

    func testASearchFindsATitleAnywhereInAWordAndWithoutAccents() {
        let rows = ChatRow.rows([chat("Caffè e mappe", asked("Go"))], saying: "affe")
        XCTAssertEqual(lit(rows.first?.title), "affè")
        XCTAssertEqual(rows.first?.line.text, "Go")
    }

    func testAWordLateInALongTitleIsShownUnderIt() {
        let title = "Questions for the call with Grace about paper maps"
        let row = ChatRow.rows([chat(title, asked("Go"))], saying: "paper").first
        XCTAssertNil(row?.title.match)
        XCTAssertEqual(lit(row?.line), "paper")
    }

    func testASearchNeverQuotesAnOnDeviceAnswer() {
        let chats = [chat("T", asked("Go"), answered("The diagnosis is in Health", onDevice: true))]
        let rows = ChatRow.rows(chats, saying: "diagnosis")
        XCTAssertEqual(rows.map(\.line.text), ["On this device"])
    }

    func testMarksAndAttachedNotesAreNotSearched() {
        let question = asked("Go" + ChatMessage.attaching(["[[Map]] (path: Trails/Map.md)"]))
        XCTAssertTrue(ChatRow.rows([chat("T", question, answered("See [this](https://example.com)"))], saying: "Trails").isEmpty)
        XCTAssertTrue(ChatRow.rows([chat("T", question, answered("See [this](https://example.com)"))], saying: "example").isEmpty)
    }

    @MainActor func testWhatASearchFoundFollowsItsChats() async {
        let history = ChatHistory()
        history.undoTime = .zero
        // A word of this run: the chats on disk outlive a test that ends early.
        let word = UUID().uuidString
        let kept = chat("\(word) map", asked("Go")), gone = chat("\(word) list", asked("Go"))
        history.save(kept)
        history.save(gone)
        defer { history.delete(kept.id) }
        let finder = ChatFinder()
        finder.query = word
        XCTAssertFalse(finder.isSettled)
        await finder.find(in: history)
        XCTAssertTrue(finder.isSettled)
        history.delete(gone.id)
        history.rename(kept.id, to: "Wombat map")
        XCTAssertEqual(finder.groups(history).flatMap(\.items).map(\.title.text), ["Wombat map"])
    }

    // MARK: Groups and icons

    func testPinnedChatsComeFirstThenTheDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = Date(timeIntervalSince1970: 1_766_577_600) // 2025-12-24 12:00
        func at(_ title: String, _ days: Double, pinned: Bool = false) -> Conversation {
            Conversation(title: title, updated: now.addingTimeInterval(-days * 86_400), pinned: pinned)
        }
        let groups = ChatRow.groups(ChatRow.rows([at("Now", 0), at("Before", 1), at("Kept", 2, pinned: true), at("Week", 3)]), now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.label), ["Pinned", "Today", "Yesterday", "Last 7 days"])
        XCTAssertEqual(groups.map { $0.items.map(\.conversation.title) }, [["Kept"], ["Now"], ["Before"], ["Week"]])
    }

    func testTheIconSaysWhoseModelWasPicked() {
        XCTAssertEqual(chat().mark, .icon("Chat"))
        XCTAssertEqual(chat(model: .apple).mark, .icon("Lock"))
        XCTAssertEqual(chat(model: ChatModelChoice(providerID: "gone", model: "any")).mark, .icon("Chat"))
    }
}
