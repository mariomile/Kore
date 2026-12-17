import AppKit
import XCTest
@testable import Kore_Native

/// What opens the editor's suggestion card (MacLinkCompleter.query): `[[`,
/// `#` and `@`, as Tauri and the iPhone open theirs.
@MainActor final class SuggestionTests: XCTestCase {
    private func query(_ text: String) -> MacLinkCompleter.Query? {
        MacLinkCompleter.query(in: text as NSString, caret: (text as NSString).length)
    }

    func testDoubleBracketOpensNotes() {
        XCTAssertEqual(query("see [[Proj"), .init(kind: .link, start: 6, text: "Proj"))
        XCTAssertNil(query("see [[Proj]] and"))
    }

    func testHashOpensTags() {
        XCTAssertEqual(query("about #wor"), .init(kind: .tag, start: 7, text: "wor"))
        XCTAssertEqual(query("#"), .init(kind: .tag, start: 1, text: ""))
        // A heading's marker, a word's middle and a URL's fragment are not tags.
        XCTAssertNil(query("# Title"))
        XCTAssertNil(query("C#"))
        XCTAssertNil(query("https://kore.app/#top"))
    }

    func testAtOpensMentionsOnlyAtAWordsStart() {
        XCTAssertEqual(query("ask @Ada"), .init(kind: .mention, start: 4, text: "Ada"))
        XCTAssertEqual(query("@"), .init(kind: .mention, start: 0, text: ""))
        XCTAssertNil(query("mail ada@kore.app"))
        XCTAssertNil(query("call @09:30"))
    }
}
