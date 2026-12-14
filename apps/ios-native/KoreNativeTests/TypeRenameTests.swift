import XCTest
@testable import Kore_Native

/// What a type settings save does to the notes, against Tauri's own cases
/// (packages/core/src/tags/option-renames.test.ts) and its key move
/// (apps/desktop/src/lib/tags/schema-renames.ts).
final class TypeRenameTests: XCTestCase {
    // MARK: renameOptionValue, case by case

    private let renames = OptionRenaming.map([OptionRename(from: "Todo", to: "To do"), OptionRename(from: "Active", to: "Doing")])

    func testRenamesASingleOptionAndSkipsUntouchedValues() {
        XCTAssertEqual(OptionRenaming.renamed(.string("Todo"), renames), .value(.string("To do")))
        XCTAssertEqual(OptionRenaming.renamed(.string("Done"), renames), .unchanged)
    }

    func testRenamesInsideAListKeepingOrderAndDroppingDuplicates() {
        XCTAssertEqual(OptionRenaming.renamed(.list(["Done", "Active"]), renames), .value(.list(["Done", "Doing"])))
        XCTAssertEqual(OptionRenaming.renamed(.list(["Doing", "Active"]), renames), .value(.list(["Doing"])))
        XCTAssertEqual(OptionRenaming.renamed(.list(["Done"]), renames), .unchanged)
    }

    func testSwapsTwoNamesInsteadOfCollapsingThem() {
        let swap = OptionRenaming.map([OptionRename(from: "A", to: "B"), OptionRename(from: "B", to: "A")])
        XCTAssertEqual(OptionRenaming.renamed(.string("A"), swap), .value(.string("B")))
        XCTAssertEqual(OptionRenaming.renamed(.string("B"), swap), .value(.string("A")))
        XCTAssertEqual(OptionRenaming.renamed(.list(["A", "B"]), swap), .value(.list(["B", "A"])))
    }

    func testTakesADeletedOptionOffAndMergesOneIntoAnother() {
        let changes = OptionRenaming.map([OptionRename(from: "in pausa", to: "paused"), OptionRename(from: "Old", to: nil)])
        XCTAssertEqual(OptionRenaming.renamed(.string("in pausa"), changes), .value(.string("paused")))
        XCTAssertEqual(OptionRenaming.renamed(.string("Old"), changes), .removed)
        XCTAssertEqual(OptionRenaming.renamed(.list(["Old", "in pausa", "paused"]), changes), .value(.list(["paused"])))
        XCTAssertEqual(OptionRenaming.renamed(.list(["Old"]), changes), .removed)
    }

    func testLeavesOtherShapesAlone() {
        XCTAssertEqual(OptionRenaming.renamed(.number(3), renames), .unchanged)
        XCTAssertEqual(OptionRenaming.renamed(.bool(true), renames), .unchanged)
    }

    func testTheEditorReportsRenamesNotAddsOrReorders() {
        var p = TypeDefinition.read(tag: "t", text: "---\nkore: tag\nproperties:\n  - {name: S, key: s, type: select, options: [A, B, C]}\n---\n").properties[0]
        p.moveOptions(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        p.addOption("D")
        XCTAssertTrue(p.optionRenames.isEmpty)
        p.renameOption(at: 1, to: " B2 ")
        p.removeOption(at: 0)
        XCTAssertEqual(p.options, [" B2 ", "B", "D"])
        XCTAssertEqual(p.optionRenames.map(\.from), ["A"])
        XCTAssertEqual(p.optionRenames.map(\.to), ["B2"])
    }

    // MARK: In a vault

    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tags"), withIntermediateDirectories: true)
        vault = Vault(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func put(_ path: String, _ text: String) throws {
        try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    private let definition = """
    ---
    kore: tag
    properties:
      - name: Status
        key: status
        type: select
        options: [Todo, Active, Done]
      - name: Labels
        key: labels
        type: multiselect
        options: [Red, Blue]
    ---

    """

    private var paths: [String] { ["a.md", "b.md", "c.md", "d.md"] }

    func testAnOptionRenameUpdatesTheTypesNotesOnly() throws {
        try put("tags/project.md", definition)
        try put("a.md", "---\ntags: [project]\nstatus: Active\nlabels: [Red, Blue]\n---\n# A\n")
        try put("b.md", "---\ntags: [other]\nstatus: Active\nlabels: [Red]\n---\n# B\n")
        try put("c.md", "---\nstatus: Todo\nlabels:\n  - Red\n---\n# C\n\n#project\n")
        try put("d.md", "---\ntags: [project]\nstatus: Done\n---\n# D\n")
        var d = vault.typeDefinition("project")
        d.properties[0].renameOption(at: 1, to: "Doing")
        d.properties[0].renameOption(at: 0, to: "To do")
        d.properties[1].renameOption(at: 0, to: "Crimson")
        try vault.save(d)
        let changes = d.properties.map { p in OptionRenames(key: p.key, renames: p.optionRenames.map { OptionRename(from: $0.from, to: $0.to) }) }
        let written = try vault.renameOptions(changes, ofType: "project", among: paths)
        XCTAssertEqual(Set(written), ["a.md", "c.md"])
        XCTAssertEqual(try vault.read("a.md"), "---\ntags: [project]\nstatus: Doing\nlabels:\n  - Crimson\n  - Blue\n---\n# A\n")
        // A body membership line makes it a note of the type too.
        XCTAssertEqual(try vault.read("c.md"), "---\nstatus: To do\nlabels:\n  - Crimson\n---\n# C\n\n#project\n")
        // Another type's notes and untouched values stay as they were.
        XCTAssertEqual(try vault.read("b.md"), "---\ntags: [other]\nstatus: Active\nlabels: [Red]\n---\n# B\n")
        XCTAssertEqual(try vault.read("d.md"), "---\ntags: [project]\nstatus: Done\n---\n# D\n")
        XCTAssertEqual(vault.typeDefinition("project").properties[0].options, ["To do", "Doing", "Done"])
    }

    func testAKeyRenameMovesValuesAndOverwritesAnExistingNewKey() throws {
        try put("tags/project.md", definition)
        try put("a.md", "---\ntags: [project]\nstatus: Active\nwhen: today\n---\n# A\n")
        // The new key is already there: it takes the old key's value in its place.
        try put("b.md", "---\nphase: Old\ntags: [project]\nstatus:\n  - Todo\n  - Done\n---\n# B\n")
        try put("c.md", "---\ntags: [project]\n---\n# C\n")
        // Any note holding the key moves, as Tauri's listNotesWithProperty(from) has no tag filter.
        try put("d.md", "---\ntags: [other]\nstatus: Done\n---\n# D\n")
        var d = vault.typeDefinition("project")
        d.properties[0].key = "phase"
        let moves = vault.keyMoves(d.properties.compactMap { p in p.storedKey.flatMap { $0 != p.key ? (from: $0, to: p.key) : nil } }, among: paths)
        XCTAssertEqual(moves, [KeyMove(from: "status", to: "phase", paths: ["a.md", "b.md", "d.md"])])
        try vault.save(d)
        XCTAssertEqual(Set(try vault.moveValues(moves)), ["a.md", "b.md", "d.md"])
        XCTAssertEqual(try vault.read("a.md"), "---\ntags: [project]\nphase: Active\nwhen: today\n---\n# A\n")
        XCTAssertEqual(try vault.read("b.md"), "---\nphase:\n  - Todo\n  - Done\ntags: [project]\n---\n# B\n")
        XCTAssertEqual(try vault.read("c.md"), "---\ntags: [project]\n---\n# C\n")
        XCTAssertEqual(try vault.read("d.md"), "---\ntags: [other]\nphase: Done\n---\n# D\n")
    }

    func testSavingWithoutMovingLeavesTheValues() throws {
        try put("tags/project.md", definition)
        try put("a.md", "---\ntags: [project]\nstatus: Active\n---\n# A\n")
        var d = vault.typeDefinition("project")
        d.properties[0].key = "phase"
        try vault.save(d)
        XCTAssertEqual(try vault.moveValues([]), [])
        XCTAssertEqual(try vault.read("a.md"), "---\ntags: [project]\nstatus: Active\n---\n# A\n")
        XCTAssertTrue(try vault.read("tags/project.md").contains("    key: phase\n"))
    }

    func testMovingAKeyBelowTheNewOne() {
        let text = "---\nphase: x\nother: 1\nstatus: y\n---\nBody"
        XCTAssertEqual(NoteText.movingProperty(text, from: "status", to: "phase"), "---\nphase: y\nother: 1\n---\nBody")
        XCTAssertNil(NoteText.movingProperty("---\nother: 1\n---\n", from: "status", to: "phase"))
    }
}
