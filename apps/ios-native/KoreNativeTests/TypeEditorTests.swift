import XCTest
@testable import Kore_Native

/// The type editor's new parts against Tauri's own cases: template and
/// folder (tag-type-write.test.ts), option colours and deletes
/// (tag-config-drafts.test.ts), starting values (starting-values.test.ts,
/// tag-config-drafts.test.ts), presets, the views list and the AI prompt.
final class TypeEditorTests: XCTestCase {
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
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: template: and folder:

    /// Tauri's fixture: 'reads a bound template from a marked definition'.
    func testReadsATemplateAndRoundTripsByteExact() throws {
        let text = "---\nkore: tag\ntemplate: templates/book.md\nproperties: []\n---\n"
        let d = TypeDefinition.read(tag: "book", text: text)
        XCTAssertEqual(d.template, "templates/book.md")
        XCTAssertEqual(try d.written(over: text), text)
    }

    /// 'writes a bound template onto a new definition', in core's key order.
    func testWritesTemplateAndFolderOntoANewDefinitionInCoresOrder() throws {
        var d = TypeDefinition.read(tag: "Book", text: nil)
        d.properties = [TypeProperty(name: "Author", key: "author", type: "text")]
        d.template = "templates/book.md"
        d.folder = "Library/{title}"
        d.icon = "📚"
        XCTAssertEqual(try d.written(over: nil), """
        ---
        kore: tag
        properties:
          - name: Author
            key: author
            type: text
        template: templates/book.md
        folder: Library/{title}
        icon: 📚
        ---

        """)
    }

    func testChangesAndClearsTemplateAndFolderInPlace() throws {
        let text = "---\nkore: tag\ntemplate: templates/a.md # mine\nproperties: []\nfolder: \"Old\"\nother: 1\n---\nBody\n"
        var d = TypeDefinition.read(tag: "x", text: text)
        XCTAssertEqual(d.folder, "Old")
        // Unchanged: every byte stays, quotes and comment included.
        XCTAssertEqual(try d.written(over: text), text)
        d.template = "templates/b.md"
        d.folder = nil
        XCTAssertEqual(try d.written(over: text), "---\nkore: tag\ntemplate: templates/b.md\nproperties: []\nother: 1\n---\nBody\n")
    }

    func testAMovedHomeKeepsItsFolderPerNoteLayout() {
        XCTAssertEqual(TypeEditing.withHomeFolder("Active/Projects/{title}", base: "Work"), "Work/{title}")
        XCTAssertEqual(TypeEditing.withHomeFolder("Active/Projects", base: "Work"), "Work")
        XCTAssertNil(TypeEditing.withHomeFolder("Active/Projects/{title}", base: nil))
        XCTAssertEqual(TypeEditing.homeFolder("Active/Projects/{title}"), "Active/Projects")
        XCTAssertEqual(TypeEditing.folderDescription(nil), "Where new notes go")
        XCTAssertEqual(TypeEditing.folderDescription("A/{title}"), "New notes go here, each in its own folder")
    }

    // MARK: Option colours

    private let colored = """
    ---
    kore: tag
    properties:
      - name: Status
        key: status
        type: status
        options: [Todo, Done]
        colors: { Done: green, Todo: not-a-color }
        default: Todo
    ---

    """

    /// 'round-trips order and known colors, dropping unknown color names'.
    func testPickingAColourWritesTheFlowMapAndDropsUnknownNames() throws {
        var d = TypeDefinition.read(tag: "task", text: colored)
        XCTAssertEqual(try d.written(over: colored), colored)
        XCTAssertEqual(d.properties[0].color(at: 1), .green)
        XCTAssertNil(d.properties[0].color(at: 0))
        d.properties[0].setColor(.violet, at: 0)
        let out = try d.written(over: colored)
        XCTAssertTrue(out.contains("    colors: { Todo: violet, Done: green }\n"), out)
        // Automatic takes the pick off again.
        d.properties[0].setColor(nil, at: 0)
        XCTAssertTrue(try d.written(over: colored).contains("    colors: { Done: green }\n"))
    }

    func testANewOptionsColourFollowsItsRename() {
        var p = TypeProperty(name: "S", key: "s", type: "select")
        p.addOption("Draft")
        p.setColor(.blue, at: 0)
        p.renameOption(at: 0, to: "Drafting")
        XCTAssertEqual(p.color(at: 0), .blue)
        XCTAssertEqual(p.keptColors.map(\.option), ["Drafting"])
    }

    // MARK: Deleting an option

    /// 'deletes an unused option outright and keeps a used one to pick its notes' fate'.
    func testDeletingAnUnusedOptionLeavesAndAUsedOneWaits() throws {
        var unused = TypeDefinition.read(tag: "task", text: colored).properties[0]
        unused.deleteOption(at: 0, inUse: false)
        XCTAssertEqual(unused.options, ["Done"])
        XCTAssertTrue(unused.removedOptions.isEmpty)
        XCTAssertTrue(unused.optionChanges.isEmpty)

        var d = TypeDefinition.read(tag: "task", text: colored)
        d.properties[0].deleteOption(at: 0, inUse: true)
        XCTAssertEqual(d.properties[0].removedOptions, [RemovedOption(original: "Todo", index: 0)])
        XCTAssertEqual(d.properties[0].optionChanges, [OptionRename(from: "Todo", to: nil)])
        // The definition drops it with its colour; the starting value had nowhere to go.
        XCTAssertEqual(try d.written(over: colored), """
        ---
        kore: tag
        properties:
          - name: Status
            key: status
            type: status
            options:
              - Done
            colors: { Done: green }
        ---

        """)
    }

    /// 'moves a deleted option's notes, and the starting value, to the picked option'.
    func testMovingADeletedOptionsNotesAndItsStartingValue() {
        var p = TypeDefinition.read(tag: "task", text: colored).properties[0]
        p.deleteOption(at: 0, inUse: true)
        p.moveRemoved("Todo", to: p.optionRef(0))
        XCTAssertEqual(p.optionChanges, [OptionRename(from: "Todo", to: "Done")])
        XCTAssertEqual(p.keptDefault, "Done")
        // Deleting the target too leaves nothing to move to.
        p.deleteOption(at: 0, inUse: true)
        XCTAssertEqual(p.optionChanges, [OptionRename(from: "Todo", to: nil), OptionRename(from: "Done", to: nil)])
    }

    /// 'keeps values of a re-added name', and Undo puts it back in place.
    func testAReAddedNameKeepsTheValuesAndUndoRestores() {
        var p = TypeDefinition.read(tag: "task", text: colored).properties[0]
        let before = p
        p.deleteOption(at: 0, inUse: true)
        p.addOption("Todo")
        XCTAssertTrue(p.optionChanges.isEmpty)
        p = before
        p.deleteOption(at: 0, inUse: true)
        p.restoreOption("Todo")
        XCTAssertEqual(p, before)
    }

    func testDeleteRemoveAndMoveReachTheNotes() throws {
        try put("tags/task.md", colored.replacingOccurrences(of: "options: [Todo, Done]", with: "options: [Todo, Doing, Done]"))
        try put("a.md", "---\ntags: [task]\nstatus: Todo\n---\n# A\n")
        try put("b.md", "---\ntags: [task]\nstatus: Doing\n---\n# B\n")
        try put("c.md", "---\ntags: [other]\nstatus: Todo\n---\n# C\n")
        let paths = ["a.md", "b.md", "c.md"]
        XCTAssertEqual(vault.optionUsage(key: "status", ofType: "task", among: paths), ["Todo": 1, "Doing": 1])
        var d = vault.typeDefinition("task")
        // Todo: off the notes. Doing: moved to Done.
        d.properties[0].deleteOption(at: 0, inUse: true)
        d.properties[0].deleteOption(at: 0, inUse: true)
        d.properties[0].moveRemoved("Doing", to: d.properties[0].optionRef(0))
        try vault.save(d)
        let written = try vault.renameOptions([OptionRenames(key: "status", renames: d.properties[0].optionChanges)], ofType: "task", among: paths)
        XCTAssertEqual(Set(written), ["a.md", "b.md"])
        XCTAssertEqual(try vault.read("a.md"), "---\ntags: [task]\n---\n# A\n")
        XCTAssertEqual(try vault.read("b.md"), "---\ntags: [task]\nstatus: Done\n---\n# B\n")
        XCTAssertEqual(try vault.read("c.md"), "---\ntags: [other]\nstatus: Todo\n---\n# C\n")
    }

    func testOptionUseCounts() {
        // optionUseCounts(['paused', ['paused', 'active'], 'active', 'active', 3])
        let counts = TypeEditing.optionUseCounts([.string("paused"), .list(["paused", "active"]), .string("active"), .string("active"), .number(3)])
        XCTAssertEqual(counts, ["paused": 2, "active": 3])
    }

    // MARK: Starting values

    /// 'round-trips each kind and drops one the type no longer takes'.
    func testStartingValuesRoundTripAndDropWhatTheTypeCannotHold() throws {
        let text = """
        ---
        kore: tag
        properties:
          - name: Met
            key: met
            type: date
            default: today
          - name: Count
            key: count
            type: number
            default: 3
          - name: Done
            key: done
            type: checkbox
            default: false
        ---

        """
        var d = TypeDefinition.read(tag: "x", text: text)
        XCTAssertEqual(d.properties.map { StartingValue.kind($0.defaultValue) }, [.today, .fixed, .fixed])
        XCTAssertEqual(try d.written(over: text), text)
        d.properties[0].type = "number"
        XCTAssertTrue(try d.written(over: text).contains("  - name: Met\n    key: met\n    type: number\n  - name: Count"))
    }

    func testEditingAStartingValueWritesItTyped() throws {
        var d = TypeDefinition.read(tag: "x", text: nil)
        var n = TypeProperty(name: "Invoice", key: "invoice", type: "number")
        n.defaultValue = "next-number"
        var r = TypeProperty(name: "Score", key: "score", type: "rating")
        r.defaultValue = "3.50"
        var t = TypeProperty(name: "When", key: "when", type: "text")
        t.defaultValue = "now"
        var bad = TypeProperty(name: "Due", key: "due", type: "date")
        bad.defaultValue = "tomorrow"
        d.properties = [n, r, t, bad]
        let out = try d.written(over: nil)
        XCTAssertTrue(out.contains("    type: number\n    default: next-number\n"), out)
        XCTAssertTrue(out.contains("    type: rating\n    default: 3.5\n"), out)
        XCTAssertTrue(out.contains("    type: text\n    default: now\n"), out)
        XCTAssertFalse(out.contains("tomorrow"), out)
        XCTAssertEqual(StartingValue.kinds("date"), [.today, .fixed])
        XCTAssertEqual(StartingValue.kinds("relation"), [])
    }

    // MARK: Presets, views, AI

    func testPresetsAreTheDefaultObjectsThenReadingList() throws {
        XCTAssertEqual(TypePreset.all.map(\.name), ["Project", "Person", "Company", "Meeting", "Reading list"])
        XCTAssertEqual(TypePreset.all[0].summary, "Status \u{00B7} Due \u{00B7} Priority")
        var d = TypeDefinition.read(tag: "Atlas", text: nil)
        d.properties = TypePreset.all[4].seeded
        XCTAssertTrue(d.properties.allSatisfy { $0.storedKey == nil })
        XCTAssertEqual(try d.written(over: nil), """
        ---
        kore: tag
        properties:
          - name: Author
            key: author
            type: text
          - name: Status
            key: status
            type: status
            options:
              - To read
              - Reading
              - Done
          - name: Rating
            key: rating
            type: rating
        ---

        """)
    }

    func testViewsListSaysWhatEachViewNeeds() {
        let none = TypeViewUnlock.rows([])
        XCTAssertEqual(none.map(\.ready), [nil, nil, nil])
        XCTAssertEqual(none.map(\.needs), ["Needs a property", "Needs a Select or Status", "Needs a Date"])
        let text = TypeProperty(name: "Status", key: "status", type: "text")
        let rows = TypeViewUnlock.rows([text])
        XCTAssertEqual(rows[0].ready, "A column for each property")
        // The starter never claims a taken key or name.
        XCTAssertEqual(rows[1].add?.starter.name, "Status 2")
        XCTAssertEqual(rows[1].add?.starter.key, "status-2")
        XCTAssertEqual(rows[1].add?.starter.options, ["To do", "In progress", "Done"])
        let ready = TypeViewUnlock.rows([TypeProperty(name: "Stage", key: "stage", type: "select"), TypeProperty(name: "Due", key: "due", type: "date")])
        XCTAssertEqual(ready.map(\.ready), ["A column for each property", "Grouped by Stage", "Placed by Due"])
    }

    /// schema-ai-prompt.test.ts.
    func testSuggestWithAIPrompt() {
        XCTAssertTrue(TypeEditing.schemaPrompt("type/course").contains("#type/course "))
        XCTAssertTrue(TypeEditing.schemaPrompt("book").contains("before changing anything"))
    }

    // MARK: What a note starts with (starting-values.test.ts, create-collection-note)

    private func book() throws -> NoteType {
        try put("tags/media.md", "---\nkore: tag\nproperties:\n  - name: Added\n    key: added\n    type: created\n---\n")
        try put("tags/book.md", """
        ---
        kore: tag
        extends: media
        template: templates/book.md
        properties:
          - name: Status
            key: status
            type: status
            options: [To read, Done]
            default: To read
          - name: Number
            key: number
            type: number
            default: next-number
          - name: Seen
            key: seen
            type: checkbox
            default: false
          - name: Wrong
            key: wrong
            type: select
            options: [A]
            default: B
        ---

        """)
        try put("templates/book.md", "---\nrating: 3\n---\n# {{title}}\n\n## Notes on {{title}}\n")
        try put("Old.md", "---\ntags: [book]\nnumber: 7\n---\n# Old\n")
        return try XCTUnwrap(vault.noteTypes().first { $0.key == "book" })
    }

    func testANewNoteStartsWithItsTypesTemplateAndValues() throws {
        let text = try vault.read(vault.createNote(of: book(), titled: "Dune"))
        XCTAssertEqual(text, "---\ntags:\n  - book\nstatus: To read\nnumber: 8\nseen: false\nadded: \(added(text))\n---\n# Dune\n\n## Notes on Dune\n")
        XCTAssertTrue(added(text).contains(NoteTemplates.isoDay(.now)))
    }

    /// A card made in a board lane carries the lane's value from its first
    /// write (Astra report 08): before, a second write added it, and when
    /// that one failed the card came back in another lane.
    func testALaneValueIsInTheNotesOnlyWrite() throws {
        let text = try vault.read(vault.createNote(of: book(), titled: "Dune", values: ["status": .string("Reading")]))
        XCTAssertEqual(text, "---\ntags:\n  - book\nstatus: Reading\nnumber: 8\nseen: false\nadded: \(added(text))\n---\n# Dune\n\n## Notes on Dune\n")
    }

    /// A base's new note gets its view's values and tags in the same write.
    func testABaseNoteGetsItsValuesInTheSameWrite() throws {
        let path = try vault.createNote(named: "Plan", in: "Projects", properties: [("status", .string("Active")), ("tags", .list(["project"]))])
        XCTAssertEqual(path, "Projects/Plan.md")
        XCTAssertEqual(try vault.read(path), "---\nstatus: Active\ntags:\n  - project\n---\n# Plan\n")
    }

    /// When the note can't be written, nothing is left behind to look made.
    func testAFailedCreateLeavesNoNote() throws {
        let locked = vault.url(for: "Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertThrowsError(try vault.createNote(of: book(), titled: "Dune", in: "Locked", values: ["status": .string("Reading")]))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: locked.path), [])
    }

    func testAnUntitledNoteKeepsAnEmptyTitleOverItsTemplate() throws {
        let text = try vault.read(vault.createNote(of: book(), titled: "Untitled"))
        XCTAssertTrue(text.hasSuffix("---\n# \n\n## Notes on\n") || text.hasSuffix("---\n# \n\n## Notes on \n"), text)
    }

    /// 'a key already in the frontmatter is left alone'.
    func testJoiningATypeFillsOnlyWhatIsMissing() throws {
        _ = try book()
        let fields = vault.startingFields(for: "book")
        let text = try XCTUnwrap(NoteText.joining("---\nstatus: Done\n---\n# Emma\n", tag: "book", fields: fields))
        let values = Dictionary(uniqueKeysWithValues: NoteText.frontmatterValues(text).map { ($0.key, $0.value) })
        XCTAssertEqual(values["status"], .string("Done"))
        XCTAssertEqual(values["number"], .number(8))
        XCTAssertNil(NoteText.joining(text, tag: "book", fields: fields), "a second tagging moves nothing")
    }

    private func added(_ text: String) -> String {
        text.components(separatedBy: "\n").first { $0.hasPrefix("added: ") }.map { String($0.dropFirst(7)) } ?? ""
    }
}
