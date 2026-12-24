import XCTest
@testable import Kore_Native

/// The rules behind the drawn title, the properties panel and the open
/// page's observed state (NoteTitleField, PropertyLine, PropertyPanelPrefs,
/// MacSession.setLive).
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

    /// The kinds the Mac lists and the iPhone skips keep their place too.
    func testATypesComputedFieldIsNeverOutsideIt() {
        let type = NoteType(tag: "berth", key: "berth", icon: nil, folder: nil, summary: nil,
                            properties: [SchemaProperty(name: "Seen", key: "seen", type: "updated", options: [], target: nil)], path: "tags/berth.md")
        let lines = PropertyLine.lines(values: [("seen", .string("2031-03-04")), ("agent", .string("bot"))], types: [type])
        let groups = FieldGroups(lines, types: [type], hidden: HiddenNoteFields())
        XCTAssertEqual(groups.shown.map(\.key), ["seen"])
        XCTAssertEqual(groups.loose.map(\.key), ["agent"])
    }

    /// The note's own field stays the row it was: a picker open on it, or the
    /// keyboard, would go with a row of another kind.
    func testTheNotesOwnFieldKeepsItsKindWhenEmptied() {
        for (yaml, kind) in [("- calm", "multiselect"), ("- \"[[Tide table]]\"", "relations"), ("2031-03-04", "date"), ("\"[[Tide table]]\"", "relation"), ("12", "number")] {
            let text = "---\nberths:\(yaml.hasPrefix("-") ? "\n  " : " ")\(yaml)\n---\nBody\n"
            let line = PropertyLine.lines(values: NoteText.frontmatterValues(text), types: [])[0]
            XCTAssertEqual(line.type, kind)
            let after = NoteText.settingProperty(text, key: "berths", value: line.emptied)
            let emptied = PropertyLine.lines(values: NoteText.frontmatterValues(after), types: [], kept: ["berths": kind])
            XCTAssertEqual(emptied.map(\.type), [kind], "\(kind): its row stays")
            XCTAssertTrue(emptied.allSatisfy(\.isBlank), "\(kind): with nothing in it")
        }
        let typed = PropertyLine(key: "stage", name: "Stage", type: "select", value: .string("Moored"), owner: "berth")
        XCTAssertNil(typed.emptied, "a type's field leaves nothing in the note")
    }

    func testAFoldedPanelFollowsItsNoteAndItsFolder() {
        let folded: Set = ["Work/A.md", "Work/Sub/B.md", "Workshop/C.md"]
        XCTAssertEqual(PropertyPanelPrefs.folded(folded, movedFrom: "Work/A.md", to: "Work/Z.md"), ["Work/Z.md", "Work/Sub/B.md", "Workshop/C.md"])
        XCTAssertEqual(PropertyPanelPrefs.folded(folded, movedFrom: "Work", to: "Old/Work"), ["Old/Work/A.md", "Old/Work/Sub/B.md", "Workshop/C.md"])
    }

    // MARK: The open page

    func testTheHeadIsTheFrontmatterAlone() {
        XCTAssertEqual(MacSession.head(of: "---\na: b\n---\nBody"), "---\na: b\n---\n")
        XCTAssertEqual(MacSession.head(of: "Body"), "")
        XCTAssertEqual(MacSession.head(of: "---\nnever closed"), "")
    }

    /// The prompt goes at the first letter, and the starting bullet alone is
    /// still an empty note.
    func testThePromptShowsUntilTheFirstLetter() {
        let view = MacNoteTextView(usingTextLayoutManager: true)
        XCTAssertFalse(view.asksPrompt, "a note that asks nothing")
        view.prompt = "What matters this week?"
        for (text, asks) in [("", true), ("- ", true), ("a", false), ("# ", false), ("- a", false)] {
            view.string = text
            XCTAssertEqual(view.asksPrompt, asks, text)
        }
    }
}
