import XCTest
@testable import Kore_Native

/// Tauri's contactDetailsMarkdown, line for line.
final class ContactSuggestionsTests: XCTestCase {
    func testDetailsTypeEmailsPhones() {
        let ada = ContactSuggestions.Match(fullName: "Ada Lovelace", emails: ["Ada@Example.com", "ada@example.com"], phones: ["+44 20 1234", "+44 20 1234"])
        XCTAssertEqual(ContactSuggestions.details(ada), "- Type: #person\n- Email: ada@example.com\n- Phone: +44 20 1234")
    }

    func testDetailsSkipTypeWhenTyped() {
        let ada = ContactSuggestions.Match(fullName: "Ada", emails: ["a@b.co"], phones: [])
        XCTAssertEqual(ContactSuggestions.details(ada, existingBody: "* Type: #person\n"), "- Email: a@b.co")
    }

    func testNoDetailsNothing() {
        XCTAssertEqual(ContactSuggestions.details(.init(fullName: "Ada", emails: [], phones: [])), "")
    }

    func testOffByDefault() {
        UserDefaults.standard.removeObject(forKey: ContactSuggestions.key)
        XCTAssertTrue(ContactSuggestions.matches("Ada").isEmpty)
    }
}
