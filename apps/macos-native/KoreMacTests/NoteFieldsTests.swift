import XCTest
@testable import Kore_Native

/// The rules behind the drawn title, the properties panel and the open
/// page's observed state (NoteTitleField, PropertyLine, PropertyPanelPrefs,
/// HiddenNoteFields, MacSession.setLive).
@MainActor final class NoteFieldsTests: XCTestCase {
    // MARK: The drawn title

    func testATitleLineGoesUnderTheFrontmatter() {
        XCTAssertEqual(NoteTitleField.addingTitleLine("Name", to: "Body\n"), "# Name\n\nBody\n")
        XCTAssertEqual(NoteTitleField.addingTitleLine("Name", to: "---\na: b\n---\n\nBody"), "---\na: b\n---\n# Name\n\nBody")
        XCTAssertEqual(NoteTitleField.addingTitleLine("Name", to: ""), "# Name\n")
    }

    func testANoteEndingAtItsFenceKeepsTheFenceOnItsOwnLine() {
        XCTAssertEqual(NoteTitleField.addingTitleLine("Name", to: "---\na: b\n---"), "---\na: b\n---\n# Name\n")
    }

    // MARK: Folding

    func testFoldLabels() {
        let lines = ["owner", "language", "related"].map { key in
            PropertyLine(key: key, name: key, type: "text", value: key == "related" ? nil : .string("x"), typed: false)
        }
        XCTAssertEqual(PropertyLine.fold(lines, hidden: []).label, "1 empty")
        XCTAssertEqual(PropertyLine.fold(lines, hidden: ["owner"]).label, "2 more")
        XCTAssertEqual(PropertyLine.fold(lines, hidden: ["owner"]).shown.map(\.key), ["language"])
        XCTAssertEqual(PropertyLine.fold(Array(lines.prefix(2)), hidden: ["owner"]).label, "1 hidden")
        XCTAssertNil(PropertyLine.fold(Array(lines.prefix(2)), hidden: []).label)
        let kept = PropertyLine.fold(lines, hidden: [], kept: Set(lines.map(\.key)))
        XCTAssertEqual(kept.shown, lines, "a field just emptied keeps its row")
        XCTAssertNil(kept.label)
    }

    func testAFoldedPanelFollowsItsNoteAndItsFolder() {
        let folded: Set = ["Work/A.md", "Work/Sub/B.md", "Workshop/C.md"]
        XCTAssertEqual(PropertyPanelPrefs.folded(folded, movedFrom: "Work/A.md", to: "Work/Z.md"), ["Work/Z.md", "Work/Sub/B.md", "Workshop/C.md"])
        XCTAssertEqual(PropertyPanelPrefs.folded(folded, movedFrom: "Work", to: "Old/Work"), ["Old/Work/A.md", "Old/Work/Sub/B.md", "Workshop/C.md"])
    }

    func testHidingAFieldKeepsTheRestOfTheFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent(".kore.json")
        try #"{"other": {"a": 1}, "properties": {"kept": true, "hiddenInNote": ["updated"]}}"#.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try HiddenNoteFields.set("owner", hidden: true, root: root), ["owner", "updated"])
        XCTAssertEqual(try HiddenNoteFields.set("updated", hidden: false, root: root), ["owner"])
        XCTAssertEqual(HiddenNoteFields.load(root: root), ["owner"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertNotNil(json["other"])
        XCTAssertEqual((json["properties"] as? [String: Any])?["kept"] as? Bool, true)
    }

    // MARK: The open page

    func testTheHeadIsTheFrontmatterAlone() {
        XCTAssertEqual(MacSession.head(of: "---\na: b\n---\nBody"), "---\na: b\n---\n")
        XCTAssertEqual(MacSession.head(of: "Body"), "")
        XCTAssertEqual(MacSession.head(of: "---\nnever closed"), "")
    }

    func testBlankUntilTheFirstWords() {
        for text in ["", "- ", "# Week 51\n\n- [ ] \n", "---\na: b\n---\n\n"] { XCTAssertTrue(MacWeekHeader.isBlank(text), text) }
        for text in ["words", "- one", "# Week 51\n\n- \n- two"] { XCTAssertFalse(MacWeekHeader.isBlank(text), text) }
    }
}
