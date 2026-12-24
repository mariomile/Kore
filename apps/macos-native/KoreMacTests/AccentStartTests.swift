import XCTest
@testable import Kore_Native

/// The colour Kore starts with is grey, and an indigo stored by an older
/// version becomes grey once.
final class AccentStartTests: XCTestCase {
    private func defaults(accent: String? = nil) throws -> UserDefaults {
        let made = try XCTUnwrap(UserDefaults(suiteName: "kore.tests.\(UUID().uuidString)"))
        if let accent { made.set(accent, forKey: MacAppearance.accentKey) }
        return made
    }

    func testKoreStartsGrey() throws {
        XCTAssertEqual(MacAppearance.startingAccent(try defaults()), .gray)
        XCTAssertEqual(KoreAccent.allCases.first, .gray, "grey opens the picker")
    }

    func testAnOldIndigoBecomesGreyOnce() throws {
        let stored = try defaults(accent: "indigo")
        XCTAssertEqual(MacAppearance.startingAccent(stored), .gray)
        XCTAssertNil(stored.string(forKey: MacAppearance.accentKey), "the picker shows grey too")
        stored.set("indigo", forKey: MacAppearance.accentKey)
        XCTAssertEqual(MacAppearance.startingAccent(stored), .indigo, "picked again, it stays")
    }

    func testEveryOtherColourStays() throws {
        XCTAssertEqual(MacAppearance.startingAccent(try defaults(accent: "teal")), .teal)
        XCTAssertEqual(MacAppearance.startingAccent(try defaults(accent: "custom")), .custom)
    }
}
