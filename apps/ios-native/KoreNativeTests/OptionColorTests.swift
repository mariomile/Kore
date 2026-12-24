import XCTest
@testable import Kore_Native

/// Select option colours match Kore's select-colors.ts (values from running
/// its djb2 in JavaScript).
final class OptionColorTests: XCTestCase {
    func testHashMatchesKore() {
        let expected: [String: OptionColor] = [
            "Done": .blue, "In progress": .orange, "Planned": .orange,
            "reading": .pink, "Très long élan 🚀": .green, "a": .teal,
        ]
        for (option, color) in expected { XCTAssertEqual(OptionColor.hashed(option), color, option) }
    }

    func testDefinitionColourWinsAndUnknownNamesHash() {
        XCTAssertEqual(OptionColor.of("Done", colors: ["Done": "green"]), .green)
        XCTAssertEqual(OptionColor.of("Done", colors: ["Done": "chartreuse"]), .blue)
    }

    /// A folder-per-note home (`Active/Projects/{title}`) holds only notes
    /// filed under it: a project in top-level Projects/ is no folder there.
    func testFolderHomeHoldsOnlyNotesUnderIt() {
        let type = NoteType(tag: "project", key: "project", icon: nil, folder: "Active/Projects/{title}", summary: nil, properties: [], path: "tags/project.md")
        XCTAssertTrue(type.holds(folder: "Active/Projects/Atlas"))
        XCTAssertFalse(type.holds(folder: "Projects"))
        XCTAssertFalse(type.holds(folder: "Active/Projects"))
    }
}
