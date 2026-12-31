import XCTest
@testable import Kore_Native

/// An error of a provider or a CLI, in words for who writes the note.
final class ChatErrorWordsTests: XCTestCase {
    func testKnownErrorsSayWhatToDoNext() {
        let tooLong = "This conversation got too long for the model. Start a new chat to go on."
        for (raw, words) in [
            "Autocompact is thrashing: the context refilled to the limit within 3 turns": tooLong,
            "prompt is too long: 213000 tokens > 200000 maximum": tooLong,
            "This model's maximum context length is 128000 tokens.": tooLong,
            #"API Error: 529 {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#: "The model is busy right now. Try again in a moment.",
            "Credit balance is too low": "Your account with this model\u{2019}s provider is out of credit. Add some there, or pick another model.",
            "Unable to connect to API (ENOTFOUND)": "Kore couldn\u{2019}t reach the model. Check your connection and try again.",
        ] { XCTAssertEqual(ChatErrorWords.plain(raw), words, raw) }
    }

    func testAnotherNotFoundErrorIsNotAboutTheModel() {
        let raw = #"{"type":"error","error":{"type":"not_found_error","message":"Resource not found"}}"#
        XCTAssertEqual(ChatErrorWords.plain(raw), raw)
        XCTAssertEqual(ChatErrorWords.plain(#"{"type":"not_found_error","message":"model: claude-nope"}"#), "Your account can\u{2019}t use this model. Pick another one.")
    }

    func testALimitSaysWhenItEnds() {
        let words = ChatErrorWords.plain("Claude AI usage limit reached|1735603200")
        XCTAssertTrue(words.hasPrefix("You\u{2019}ve reached your Claude limit. It starts again on "), words)
        XCTAssertFalse(words.contains("1735603200"))
    }

    func testAnyOtherErrorStaysAsItCame() {
        let own: [ChatError] = [.noKey, .refused, .interrupted, .cutOff, .tooManySteps]
        for raw in own.map(\.localizedDescription) + ["You've hit your limit \u{00B7} resets 3pm", "Something new"] {
            XCTAssertEqual(ChatErrorWords.plain(raw), raw)
        }
    }
}
