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

    // MARK: Surgical save (colors, comments, unknown keys)

    /// A definition with option colours, comments, a blank line, unknown
    /// keys at the top and on an item, flow and block styles mixed.
    private let colored = """
    ---
    # the user's own note on top
    kore: tag
    description: Things I track
    properties:
      # statuses first
      - name: Status
        key: status
        type: select
        options: [Todo, Active, Done]
        colors: { Active: blue, Done: green }
        hint: pick one

      - name: Labels
        key: labels
        type: multiselect
        options:
          - Red team
          - Blue team
        colors:
          Red team: red
      - {name: Owner, key: owner, type: person, target: person}
    views:
      - {id: a, name: All, view: table}
    custom: { keep: me }
    ---
    Body stays.
    """

    func testUnchangedSaveIsByteExact() throws {
        let d = TypeDefinition.read(tag: "task", text: colored)
        XCTAssertEqual(d.properties[0].colors, ["Active": "blue", "Done": "green"])
        XCTAssertEqual(d.properties[1].colors, ["Red team": "red"])
        XCTAssertEqual(try d.written(over: colored), colored)
        // The same through the vault: the file is left exactly as it was.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try colored.write(to: root.appendingPathComponent("tags/task.md"), atomically: true, encoding: .utf8)
        let vault = Vault(root: root)
        try vault.save(vault.typeDefinition("task"))
        XCTAssertEqual(try vault.read("tags/task.md"), colored)
        // A CRLF file too.
        let crlf = colored.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(try TypeDefinition.read(tag: "task", text: crlf).written(over: crlf), crlf)
    }

    func testEditingOnePropertyKeepsEverythingElseAndTheColors() throws {
        var d = TypeDefinition.read(tag: "task", text: colored)
        d.properties[0].name = "State"
        d.properties[0].renameOption(at: 1, to: "Doing")
        let out = try d.written(over: colored)
        let expected = colored.replacingOccurrences(of: """
          - name: Status
            key: status
            type: select
            options: [Todo, Active, Done]
            colors: { Active: blue, Done: green }
            hint: pick one
        """, with: """
          - name: State
            key: status
            type: select
            options:
              - Todo
              - Doing
              - Done
            colors: { Doing: blue, Done: green }
            hint: pick one
        """)
        XCTAssertNotEqual(expected, colored)
        XCTAssertEqual(out, expected)
        let reread = TypeDefinition.read(tag: "task", text: out)
        XCTAssertEqual(reread.properties[0].colors, ["Doing": "blue", "Done": "green"])
        XCTAssertEqual(reread.properties[1].colors, ["Red team": "red"])
        XCTAssertEqual(reread.properties.map(\.key), ["status", "labels", "owner"])
    }

    func testRemovingAndAddingPropertiesLeavesTheOthersByteExact() throws {
        var d = TypeDefinition.read(tag: "task", text: colored)
        d.properties.remove(at: 2)
        d.properties.append(TypeProperty(name: "Due", key: "due", type: "date"))
        let out = try d.written(over: colored)
        XCTAssertEqual(out, colored.replacingOccurrences(of: "  - {name: Owner, key: owner, type: person, target: person}\n", with: "  - name: Due\n    key: due\n    type: date\n"))
    }

    /// The seed core writes for a new tag (yaml 2.9 `new Document(...)` over
    /// frontmatterPatchToYaml, printed from Tauri's own code).
    func testNewDefinitionIsTauriSeedExactly() throws {
        var d = TypeDefinition.read(tag: "Book", text: nil)
        XCTAssertEqual(try d.written(over: nil), "---\nkore: tag\nproperties: []\n---\n")
        var status = TypeProperty(name: "Status", key: "status", type: "select")
        status.addOption("Todo")
        status.addOption("Done")
        var n = TypeProperty(name: "N", key: "n", type: "select", options: ["1", "Yes", "a, b"])
        n.defaultValue = "Yes"
        var score = TypeProperty(name: "Score", key: "score", type: "number")
        score.defaultValue = "3"
        d.properties = [
            status,
            TypeProperty(name: "Due: soon", key: "due", type: "date"),
            TypeProperty(name: "Co", key: "co", type: "relation", target: "company"),
            TypeProperty(name: "R", key: "r", type: "rollup", rollupRelation: "co", rollupProperty: "x", rollupAggregation: "sum"),
            TypeProperty(name: "People", key: "people", type: "reverse", reverseTag: "person", reverseProperty: "company"),
            TypeProperty(name: "F", key: "f", type: "formula", formula: #"prop("price") * 1.22"#),
            n,
            score,
        ]
        d.icon = "📚"
        d.parents = ["contact"]
        XCTAssertEqual(try d.written(over: nil), """
        ---
        kore: tag
        properties:
          - name: Status
            key: status
            type: select
            options:
              - Todo
              - Done
          - name: "Due: soon"
            key: due
            type: date
          - name: Co
            key: co
            type: relation
            target: company
          - name: R
            key: r
            type: rollup
            rollup:
              relation: co
              property: x
              aggregation: sum
          - name: People
            key: people
            type: reverse
            reverse:
              tag: person
              property: company
          - name: F
            key: f
            type: formula
            formula:
              expression: prop("price") * 1.22
          - name: N
            key: n
            type: select
            options:
              - "1"
              - Yes
              - a, b
            default: Yes
          - name: Score
            key: score
            type: number
            default: 3
        icon: 📚
        extends:
          - contact
        ---

        """)
    }

    func testSavingANewTagCreatesItsDefinitionNote() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        var d = vault.typeDefinition("Book")
        XCTAssertTrue(d.isNew)
        d.properties = [TypeProperty(name: "Author", key: "author", type: "text")]
        try vault.save(d)
        XCTAssertEqual(try vault.read("tags/book.md"), "---\nkore: tag\nproperties:\n  - name: Author\n    key: author\n    type: text\n---\n")
        XCTAssertEqual(vault.noteTypes().map(\.key), ["book"])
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

    // MARK: Logos

    func testATypeNamedAfterXOrReadwiseShowsItsLogoWhileItHasNoIcon() {
        XCTAssertEqual(["x", "type/X", "Readwise", "type/readwise"].map { type($0).symbol }, ["Sym-x", "Sym-x", "Sym-readwise", "Sym-readwise"])
        XCTAssertEqual(["work/x", "xs", "book"].map { type($0).symbol }, [nil, nil, nil], "the whole tag counts")
        XCTAssertEqual(type("x", icon: "icon:book").symbol, "Sym-book", "a chosen icon wins")
        XCTAssertNil(type("x", icon: "🐦").symbol)
        XCTAssertEqual(type("x", icon: "🐦").glyph, "🐦")
        XCTAssertEqual(TypeChoice.targets([type("x")], current: "", anyNote: false).map(\.icon), ["icon:x"])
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

    func testATypeSaysWhatItsNotesAre() {
        func type(_ tag: String, _ summary: String? = nil) -> NoteType {
            NoteType(tag: tag, key: tag, icon: nil, folder: nil, summary: summary, properties: [], path: "tags/\(tag).md")
        }
        XCTAssertEqual(type("expedition").about, "An expedition.")
        XCTAssertEqual(type("trip").about, "A trip.")
        XCTAssertEqual(type("trip", "Days away").about, "Days away")
    }
}
