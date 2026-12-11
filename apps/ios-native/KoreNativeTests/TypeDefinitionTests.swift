import XCTest
@testable import Kore_Native

/// The type editor's definition note, read and written as Tauri's
/// tag-type-write.ts does, and the #930 rule for Target and Of.
final class TypeDefinitionTests: XCTestCase {
    /// A definition as the desktop writes it.
    private let desktop = """
    ---
    kore: tag
    icon: 🚀
    properties:
      - name: Stage
        key: stage
        type: select
        options: [Idea, Doing, Done]
        default: Idea
      - name: Company
        key: company
        type: relation
        target: company
      - name: Projects
        key: projects
        type: reverse
        reverse: { tag: project, property: company }
      - name: Total
        key: total
        type: rollup
        rollup: { relation: company, property: rating, aggregation: sum }
      - name: Price x VAT
        key: gross
        type: formula
        formula: { expression: 'prop("price") * 1.22' }
    template: templates/project.md
    folder: Active/Projects/{title}
    # a comment the user wrote
    ---
    What a project is.
    """

    func testReadsEveryKindsExtras() {
        let d = TypeDefinition.read(tag: "project", text: desktop)
        XCTAssertFalse(d.needsConversion)
        XCTAssertEqual(d.properties.map(\.key), ["stage", "company", "projects", "total", "gross"])
        XCTAssertEqual(d.properties[0].options, ["Idea", "Doing", "Done"])
        XCTAssertEqual(d.properties[0].defaultValue, "Idea")
        XCTAssertEqual(d.properties[1].target, "company")
        XCTAssertEqual(d.properties[2].reverseTag, "project")
        XCTAssertEqual(d.properties[2].reverseProperty, "company")
        XCTAssertEqual(d.properties[3].rollupAggregation, "sum")
        XCTAssertEqual(d.properties[4].formula, #"prop("price") * 1.22"#)
    }

    func testRoundTripKeepsEverythingAndRereadsTheSame() throws {
        let d = TypeDefinition.read(tag: "project", text: desktop)
        let out = try d.written(over: desktop)
        XCTAssertTrue(out.contains("icon: 🚀"))
        XCTAssertTrue(out.contains("template: templates/project.md"))
        XCTAssertTrue(out.contains("folder: Active/Projects/{title}"))
        XCTAssertTrue(out.contains("# a comment the user wrote"))
        XCTAssertTrue(out.hasSuffix("What a project is."))
        XCTAssertEqual(TypeDefinition.read(tag: "project", text: out).properties, d.properties)
    }

    func testEditWritesOnlyTheKindsOwnExtras() throws {
        var d = TypeDefinition.read(tag: "project", text: desktop)
        d.properties[1].type = "text" // a relation turned into text loses its target
        d.properties.append(TypeProperty(name: "Owner", key: "owner", type: "person", target: "person"))
        let out = try d.written(over: desktop)
        let company = out.components(separatedBy: "- name: Company")[1].components(separatedBy: "- name:")[0]
        XCTAssertFalse(company.contains("target"), company)
        XCTAssertTrue(out.contains("    key: owner\n    type: person\n    target: person"), out)
    }

    func testMissingNoteIsCreated() throws {
        let d = TypeDefinition.read(tag: "Book", text: nil)
        XCTAssertTrue(d.isNew)
        XCTAssertEqual(d.path, "tags/book.md")
        var edited = d
        edited.properties = [TypeProperty(name: "Author", key: "author", type: "text")]
        XCTAssertEqual(try edited.written(over: nil), "---\nkore: tag\nproperties:\n  - name: Author\n    key: author\n    type: text\n---\n")
    }

    func testUnmarkedNoteIsConvertedKeepingItsBodyAndKeys() throws {
        let plain = "---\nauthor: Ada\nlore: old\n---\nMy notes about books.\n"
        let d = TypeDefinition.read(tag: "book", text: plain)
        XCTAssertTrue(d.needsConversion)
        let out = try d.written(over: plain)
        XCTAssertEqual(out, "---\nkore: tag\nauthor: Ada\nproperties: []\n---\nMy notes about books.\n")
        XCTAssertFalse(TypeDefinition.read(tag: "book", text: out).needsConversion)
    }

    func testBrokenFrontmatterIsRefused() {
        let broken = "---\nkore: tag\nproperties:\n  - name: A\n"
        XCTAssertThrowsError(try TypeDefinition.read(tag: "x", text: broken).written(over: broken)) {
            XCTAssertEqual($0 as? TypeDefinitionError, .brokenFrontmatter)
        }
    }

    func testQuotesWhatYAMLWouldMisread() throws {
        var d = TypeDefinition(tag: "x", properties: [])
        d.properties = [TypeProperty(name: "Due: soon", key: "due", type: "select", options: ["1", "Yes", "a, b"])]
        let out = try d.written(over: nil)
        XCTAssertTrue(out.contains(#"- name: "Due: soon""#), out)
        XCTAssertEqual(TypeDefinition.read(tag: "x", text: out).properties.first?.options, ["1", "Yes", "a, b"])
        XCTAssertEqual(TypeDefinition.read(tag: "x", text: out).properties.first?.name, "Due: soon")
    }

    func testValidation() {
        let a = TypeProperty(name: "A", key: "a", type: "text")
        XCTAssertNil(TypeDefinition.problem(a, among: [a]))
        XCTAssertEqual(TypeDefinition.problem(TypeProperty(name: " ", key: "b", type: "text"), among: []), "Needs a name")
        XCTAssertEqual(TypeDefinition.problem(TypeProperty(name: "T", key: "tags", type: "text"), among: []), "Key is reserved")
        XCTAssertEqual(TypeDefinition.problem(TypeProperty(name: "T", key: "-x", type: "text"), among: []), "Key not valid")
        XCTAssertEqual(TypeDefinition.problem(a, among: [a, a]), "Key used twice")
    }

    // MARK: #930

    private func type(_ tag: String, icon: String? = nil) -> NoteType {
        NoteType(tag: tag, key: NoteType.fold(tag), icon: icon, folder: nil, summary: nil, properties: [], path: "tags/\(tag).md")
    }

    func testTargetListsAnyNoteFirstThenTypesOnly() {
        let choices = TypeChoice.targets([type("company", icon: "🏢"), type("type/person")], current: "", anyNote: true)
        XCTAssertEqual(choices.map(\.name), ["Any note", "Company", "Person"])
        XCTAssertEqual(choices.map(\.key), ["", "company", "type/person"])
        XCTAssertEqual(choices[1].icon, "🏢")
        XCTAssertFalse(choices.contains { $0.name.hasPrefix("#") })
    }

    func testOfHasNoAnyNote() {
        XCTAssertEqual(TypeChoice.targets([type("project")], current: "", anyNote: false).map(\.name), ["Project"])
    }

    func testAStoredTargetThatIsNoLongerATypeStillShows() {
        let choices = TypeChoice.targets([type("company")], current: "crm/lead", anyNote: true)
        XCTAssertEqual(choices.last, TypeChoice(key: "crm/lead", name: "Lead", icon: nil))
    }

    func testSaveCreatesTagsFolderAndNote() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        var d = vault.typeDefinition("Recipe")
        XCTAssertTrue(d.isNew)
        d.properties = [TypeProperty(name: "Time", key: "time", type: "number")]
        try vault.save(d)
        XCTAssertEqual(vault.noteTypes().map(\.key), ["recipe"])
        XCTAssertEqual(vault.noteTypes().first?.properties.map(\.key), ["time"])
        XCTAssertFalse(vault.typeDefinition("recipe").isNew)
    }

    /// A folder per note: the second "Untitled" gets its own folder, not a
    /// file inside the first one's.
    func testSecondFolderNoteGetsItsOwnFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let type = NoteType(tag: "project", key: "project", icon: nil, folder: "Active/Projects/{title}", summary: nil, properties: [], path: "tags/project.md")
        XCTAssertEqual(try vault.createNote(of: type, titled: "Untitled"), "Active/Projects/Untitled/Untitled.md")
        XCTAssertEqual(try vault.createNote(of: type, titled: "Untitled"), "Active/Projects/Untitled 2/Untitled 2.md")
        XCTAssertEqual(try vault.createNote(of: type, titled: "Untitled"), "Active/Projects/Untitled 3/Untitled 3.md")
    }
}
