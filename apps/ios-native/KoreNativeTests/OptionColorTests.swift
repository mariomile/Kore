import XCTest
@testable import Kore_Native

/// Select option colours match Kore's select-colors.ts (values from running
/// its djb2 in JavaScript) and the table footer reads as columnAggregate.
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

    func testFooterAggregates() {
        let status = SchemaProperty(name: "Status", key: "status", type: "select", options: [], target: nil)
        let score = SchemaProperty(name: "Score", key: "score", type: "number", options: [], target: nil)
        let rows: [[String: FrontmatterValue]] = [
            ["status": .string("Done"), "score": .string("2")],
            ["status": .string("Planned"), "score": .string("3.5")],
            [:],
        ]
        XCTAssertEqual(TypeTable.aggregate(status, rows), "2 filled")
        XCTAssertEqual(TypeTable.aggregate(score, rows), "\u{03A3} 5.5")
        XCTAssertEqual(TypeTable.aggregate(status, [[:]]), "")
    }

    /// A folder-per-note home (`Active/Projects/{title}`) holds only notes
    /// filed under it: a project in top-level Projects/ is no folder there.
    func testFolderHomeHoldsOnlyNotesUnderIt() {
        let type = NoteType(tag: "project", key: "project", icon: nil, folder: "Active/Projects/{title}", summary: nil, properties: [], path: "tags/project.md")
        XCTAssertTrue(type.holds(folder: "Active/Projects/Atlas"))
        XCTAssertFalse(type.holds(folder: "Projects"))
        XCTAssertFalse(type.holds(folder: "Active/Projects"))
    }

    /// A plain home (`Active/Projects`) holds its subfolders too.
    func testPlainHomeHoldsNotesInItsSubfolders() {
        let type = NoteType(tag: "project", key: "project", icon: nil, folder: "Active/Projects", summary: nil, properties: [], path: "tags/project.md")
        XCTAssertTrue(type.holds(folder: "Active/Projects"))
        XCTAssertTrue(type.holds(folder: "active/projects/Atlas/Drafts"))
        XCTAssertFalse(type.holds(folder: "Active/Projects Old"))
        XCTAssertFalse(type.holds(folder: "Active"))
    }

    /// Two types with homes apart: in either home the note is not sent to the other.
    func testANoteInOneOfItsTypesHomesIsOfferedNoMove() {
        func type(_ name: String, _ folder: String?) -> NoteType {
            NoteType(tag: name, key: name, icon: nil, folder: folder, summary: nil, properties: [], path: "tags/\(name).md")
        }
        let types = [type("idea", nil), type("project", "Projects"), type("trip", "Trips")]
        XCTAssertNil(NoteType.home(of: types, outside: "Trips/Alps"))
        XCTAssertNil(NoteType.home(of: types, outside: "Projects"))
        XCTAssertEqual(NoteType.home(of: types, outside: "Inbox")?.key, "project")
        XCTAssertNil(NoteType.home(of: [types[0]], outside: "Inbox"))
    }
}
