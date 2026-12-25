import XCTest
@testable import Kore_Native

/// What Kore proposes to tie to a note, and what a yes, an undo and a "don't
/// suggest" leave in the files.
@MainActor
final class RelationSuggestionTests: XCTestCase {
    private var vault: TestVault!
    override func setUp() async throws { vault = try TestVault() }
    override func tearDown() async throws { vault.remove() }

    private func type(_ name: String, _ properties: String) throws {
        try vault.write("tags/type/\(name).md", "---\nkore: tag\nproperties:\n\(properties)\n---\n")
    }

    private func suggestions(_ path: String, similar: [String] = []) throws -> [RelationSuggestion] {
        let around = try XCTUnwrap(vault.vault.surroundings(of: path))
        return vault.vault.similarSuggestions(around: around, similar: similar, after: vault.vault.namedSuggestions(around: around))
    }

    func testSuggestsNamesThenSimilarNotes() throws {
        try vault.write("Atlas.md", "---\ntags: [type/project]\n---\nAda Lane draws the map. A plan for Rome, and [[Colors]].\n")
        try vault.write("Ada Lane.md", "---\ntags: [type/person]\n---\n")
        try vault.write("Colors.md", "x\n")
        try vault.write("Plan.md", "x\n")
        try vault.write("Call.md", "---\ntags: [type/meeting]\n---\nWe talked about Atlas.\n")
        try vault.write("Diary.md", "---\nprivate: true\n---\nAtlas again.\n")
        try vault.write("Maps.md", "x\n")
        // Two meetings already say `project`: the vault's own habit.
        for name in ["One", "Two"] { try vault.write("\(name).md", "---\ntags: [type/meeting]\nproject: \"[[Orion]]\"\n---\n") }
        try vault.write("Orion.md", "---\ntags: [type/project]\n---\n")
        let found = try suggestions("Atlas.md", similar: ["Colors.md", "Maps.md", "Diary.md", "Ada Lane.md"])
        XCTAssertEqual(found.map(\.id), ["Ada Lane.md", "Call.md", "Maps.md"])
        XCTAssertEqual(found.map(\.relation), [nil, .init(relation: "project", side: .in), nil])
        XCTAssertEqual(found.last?.reason, .similar)
        guard case .named(let quote)? = found.first?.reason else { return XCTFail("named") }
        XCTAssertTrue(quote.text.contains("Ada Lane draws the map"))
    }

    func testANoStays() throws {
        try vault.write(".kore.json", "{\"pins\":[\"x\"]}\n")
        try vault.write("Atlas.md", "Ada Lane\n")
        try vault.write("Ada Lane.md", "x\n")
        XCTAssertEqual(try suggestions("Atlas.md").count, 1)
        try DismissedSuggestions.set(true, "Atlas.md", "Ada Lane.md", root: vault.root)
        XCTAssertEqual(try suggestions("Atlas.md").count, 0)
        XCTAssertEqual(try suggestions("Ada Lane.md").count, 0)
        XCTAssertFalse(try vault.text(".kore.json").contains("Ada"))
        try DismissedSuggestions.set(false, "Ada Lane.md", "Atlas.md", root: vault.root)
        XCTAssertEqual(try suggestions("Atlas.md").count, 1)
        XCTAssertTrue(try vault.text(".kore.json").contains("pins"))
        XCTAssertFalse(try vault.text(".kore.json").contains("graph"))
    }

    // MARK: Editing

    private func editor(_ center: String) -> RelationEditor {
        let files = vault!
        return RelationEditor(vault: files.vault, center: center, title: { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }) { path, change in
            guard let text = try? files.text(path) else { return }
            try? files.write(path, change(text))
        }
    }

    private func end(_ path: String) throws -> RelationGroup.End { .note(try XCTUnwrap(vault.vault.linkedNote(path))) }

    func testSavesInTheNoteTheRelationIsReadFrom() throws {
        try vault.write("Atlas.md", "Atlas\n")
        try vault.write("Call.md", "Call\n")
        let done = try editor("Atlas.md").add(.init(relation: "project", side: .in), to: try end("Call.md"))
        XCTAssertEqual(try vault.text("Call.md"), "---\nproject: \"[[Atlas]]\"\n---\nCall\n")
        XCTAssertEqual(done.notice, "Saved in the properties of “Call”")
        try done.undo()
        XCTAssertEqual(try vault.text("Call.md"), "Call\n")
        XCTAssertEqual(try vault.text("Atlas.md"), "Atlas\n")
    }

    func testATypeCanHoldOneNote() throws {
        try type("project", "  - name: Owner\n    key: owner\n    type: relation")
        try vault.write("Atlas.md", "---\ntags: [type/project]\nowner: \"[[Ada]]\"\n---\n")
        try vault.write("Ada.md", "x\n")
        try vault.write("Bea.md", "x\n")
        let owner = RelationGroup.Written(relation: "owner", side: .out)
        let bea = try end("Bea.md")
        XCTAssertEqual(editor("Atlas.md").replacements()(owner), "Ada")
        XCTAssertEqual(editor("Atlas.md").replacements(with: bea)(owner), "Ada")
        XCTAssertNil(editor("Atlas.md").replacements(with: try end("Ada.md"))(owner), "the note it holds already")
        XCTAssertEqual(editor("Bea.md").replacements(with: try end("Atlas.md"))(.init(relation: "owner", side: .in)), "Ada")
        let done = try editor("Atlas.md").add(owner, to: bea)
        XCTAssertEqual(done.notice, "Replaced “Ada” in the properties of “Atlas”")
        XCTAssertTrue(try vault.text("Atlas.md").contains("owner: \"[[Bea]]\""))
        // Edited meanwhile: the undo puts back the property alone.
        try vault.write("Atlas.md", try vault.text("Atlas.md") + "More\n")
        try done.undo()
        XCTAssertEqual(try vault.text("Atlas.md"), "---\ntags: [type/project]\nowner: \"[[Ada]]\"\n---\nMore\n")
    }

    /// `owner: Mario Rossi` is something the person wrote, link or not.
    func testANameInPlainTextIsNotAnEmptyProperty() throws {
        try type("project", "  - name: Owner\n    key: owner\n    type: relation\n    target: type/person")
        try vault.write("Ada Lane.md", "---\ntags: [type/person]\n---\n")
        for (value, isOffered) in [("\"\"", true), ("Bea Moss", false), ("met [[Bea]] in May", false)] {
            try vault.write("Atlas.md", "---\ntags: [type/project]\nowner: \(value)\n---\nWith Ada Lane.\n")
            XCTAssertEqual(try suggestions("Atlas.md").map(\.relation), [isOffered ? .init(relation: "owner", side: .out) : nil], value)
        }
        try vault.write("Atlas.md", "---\ntags: [type/project]\nowner: Bea Moss\n---\n")
        let owner = RelationGroup.Written(relation: "owner", side: .out)
        XCTAssertEqual(editor("Atlas.md").replacements()(owner), "Bea Moss")
        XCTAssertEqual(try editor("Atlas.md").add(owner, to: try end("Ada Lane.md")).notice, "Replaced “Bea Moss” in the properties of “Atlas”")
    }

    func testTheSameNameAgainKeepsTheRelation() throws {
        let before = "---\nowner: \"[[Ada]]\"\n---\n"
        try vault.write("Atlas.md", before)
        try vault.write("Ada.md", "x\n")
        let owner = RelationGroup.Written(relation: "owner", side: .out)
        _ = try editor("Atlas.md").change(owner, to: .init(relation: "Owner", side: .out), for: try end("Ada.md"))
        XCTAssertEqual(try vault.text("Atlas.md"), before)
    }

    func testPropertiesKoreKeepsAreNoRelations() throws {
        try vault.write("Atlas.md", "---\ndate: \"[[2026-01-02]]\"\nowner: \"[[Ada]]\"\n---\n")
        try vault.write("Ada.md", "x\n")
        XCTAssertEqual(vault.vault.relationCounts().map(\.name), ["owner"])
        XCTAssertThrowsError(try editor("Atlas.md").add(.init(relation: "date", side: .out), to: try end("Ada.md")))
    }

    func testTurnsARelationAroundAndBack() throws {
        try vault.write("Atlas.md", "---\nowner: \"[[Ada]]\"\n---\n")
        try vault.write("Ada.md", "Ada\n")
        let ada = try end("Ada.md")
        let done = try editor("Atlas.md").change(.init(relation: "owner", side: .out), to: .init(relation: "works on", side: .in), for: ada)
        XCTAssertEqual(try vault.text("Atlas.md"), "")
        XCTAssertEqual(try vault.text("Ada.md"), "---\nworks-on: \"[[Atlas]]\"\n---\nAda\n")
        XCTAssertEqual(done.notice, "Changed the properties of “Atlas” and “Ada”")
        try done.undo()
        XCTAssertEqual(try vault.text("Atlas.md"), "---\nowner: \"[[Ada]]\"\n---\n")
        XCTAssertEqual(try vault.text("Ada.md"), "Ada\n")
    }

    func testLinksByPathWhenAnotherNoteHasTheName() throws {
        try vault.write("A/Plan.md", "x\n")
        try vault.write("B/Plan.md", "x\n")
        try vault.write("Atlas.md", "x\n")
        let plan = try end("B/Plan.md")
        _ = try editor("Atlas.md").add(.init(relation: "plan", side: .out), to: plan)
        XCTAssertEqual(try vault.text("Atlas.md"), "---\nplan: \"[[B/Plan]]\"\n---\nx\n")
        _ = try editor("Atlas.md").remove(.init(relation: "plan", side: .out), from: plan)
        XCTAssertEqual(try vault.text("Atlas.md"), "x\n")
    }

    func testARefusalWritesNothing() throws {
        try vault.write("Atlas.md", "---\nowner: met [[Ada]] in May\n---\n")
        try vault.write("Ada.md", "Ada\n")
        let ada = try end("Ada.md")
        XCTAssertThrowsError(try editor("Atlas.md").change(.init(relation: "owner", side: .out), to: .init(relation: "friend", side: .in), for: ada))
        XCTAssertEqual(try vault.text("Ada.md"), "Ada\n")
        XCTAssertThrowsError(try editor("Atlas.md").add(.init(relation: "tags", side: .out), to: ada))
    }

    func testThePickerOffersEachRelationFromBothSidesAndANewName() {
        let used = [(name: "owner", count: 3), (name: "related", count: 2)]
        func titles(_ query: String) -> [String] { RelationChoice.matching(query, used: used, center: "Atlas").map(\.title) }
        XCTAssertEqual(titles(""), ["Owner", "Related", "Owner of"])
        XCTAssertEqual(titles("own"), ["Owner", "Owner of", "New: Own", "New: Linked as own"])
        XCTAssertEqual(titles("Owner"), ["Owner", "Owner of"])
        XCTAssertEqual(titles("tags"), [])
        XCTAssertEqual(RelationChoice.matching("", used: used, center: "Atlas", except: .init(relation: "owner", side: .out)).map(\.title), ["Related", "Owner of"])
        XCTAssertEqual(RelationChoice.matching("supersedes", used: [(name: "supersedes", count: 1)], center: "Atlas").map(\.title), ["Replaces", "Replaced by"])
        XCTAssertEqual(RelationChoice.refusal(of: "tags", used: used), "Kore already uses \u{201C}tags\u{201D}. Pick another name.")
        XCTAssertNil(RelationChoice.refusal(of: "own", used: used))
    }

    func testReadsWhatTheGraphShowsAroundANote() throws {
        try vault.write("Atlas.md", "---\nowner: \"[[Ada]]\"\n---\n[[Plan]]\n")
        try vault.write("Ada.md", "[[Lyra]]\n")
        try vault.write("Lyra.md", "")
        try vault.write("Plan.md", "")
        try vault.write("daily/2026-01-02.md", "[[Atlas]]\n")
        let near = try XCTUnwrap(Nearby(of: "Atlas.md", in: vault.vault, options: .init(twoSteps: true), style: .page))
        XCTAssertEqual(near.groups.map(\.title), ["Owner", "Other links"])
        XCTAssertEqual(near.count, 2)
        XCTAssertEqual(near.hiddenDays, 1)
        XCTAssertEqual(near.further["Ada.md"]?.map(\.id).sorted(), ["Atlas.md", "Lyra.md"])
        XCTAssertEqual(near.holds(.init(relation: "Owner", side: .out)), ["Ada.md"])
        XCTAssertEqual(Nearby(of: "Atlas.md", in: vault.vault, options: .init(daily: true), style: .page)?.count, 3)
        XCTAssertNil(Nearby(of: "Nope.md", in: vault.vault, options: .init(), style: .page))
    }
}
