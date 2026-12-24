import XCTest
@testable import Kore_Native

/// The colour Kore starts with is grey, and an indigo stored by an older
/// version becomes grey once: every launch stored it, chosen or not.
final class AccentStartTests: XCTestCase {
    func testKoreStartsGrey() {
        XCTAssertEqual(AccentChoice.starting(stored: nil, hasMovedToGray: false), .gray)
        XCTAssertEqual(AccentChoice.starting(stored: "a colour from a later version", hasMovedToGray: true), .gray)
        XCTAssertEqual(AccentChoice.allCases.first, .gray, "grey opens the picker")
    }

    func testAnOldIndigoBecomesGreyOnce() {
        XCTAssertEqual(AccentChoice.starting(stored: "indigo", hasMovedToGray: false), .gray)
        XCTAssertEqual(AccentChoice.starting(stored: "indigo", hasMovedToGray: true), .indigo, "picked again, it stays")
    }

    func testEveryOtherColourStays() {
        XCTAssertEqual(AccentChoice.starting(stored: "teal", hasMovedToGray: false), .teal)
        XCTAssertEqual(AccentChoice.starting(stored: "slate", hasMovedToGray: true), .slate)
    }
}
