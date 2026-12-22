import XCTest
@testable import Kore_Native

/// The suggested-contact card's writes (contacts/markdown.ts,
/// note-contact.ts): Add appends the details once, Ignore lists the name.
final class SuggestedContactTests: XCTestCase {
    private let ada = ContactSuggestions.Match(fullName: "Ada Lovelace", emails: ["Ada@Example.com"], phones: ["+44 20 1234"])

    func testAddAppendsTheDetailsAsTheirOwnBlock() {
        let added = ContactSuggestions.adding(ada, to: "# Ada Lovelace\n\nMet at the conference.\n")
        XCTAssertEqual(added, "# Ada Lovelace\n\nMet at the conference.\n\n- Type: #person\n- Email: ada@example.com\n- Phone: +44 20 1234\n")
        XCTAssertTrue(ContactSuggestions.hasDetails(added), "the details themselves hide the card")
    }

    func testIgnoreListsTheNameOnce() {
        let ignored = ContactSuggestions.ignoring(ada, in: "Notes\n")
        XCTAssertEqual(ignored, "---\nignoredContacts:\n  - Ada Lovelace\n---\nNotes\n")
        XCTAssertEqual(ContactSuggestions.ignoring(ada, in: ignored), ignored)
        XCTAssertTrue(ContactSuggestions.namesEqual("ada  lovelace", "Ada Lovelace"))
    }
}
