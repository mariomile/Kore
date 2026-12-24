import XCTest
@testable import Kore_Native

/// A typed note's fields beyond its type: how the note lists them, what each
/// type hides, and how a loose field joins the type.
final class FieldsOutsideTypeTests: XCTestCase {
    private func vault(_ files: [String: String]) throws -> Vault {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return Vault(root: root)
    }

    private let person = "---\nkore: tag\nproperties:\n  - name: Email\n    key: email\n    type: email\n  - name: Company\n    key: company\n    type: relation\n---\n"

    private func groups(_ note: String, _ vault: Vault, hidden: HiddenNoteFields = .init(), emptied: Set<String> = [], filled: Set<String> = []) -> FieldGroups<NoteField> {
        let types = vault.noteTypes()
        let schemas = types.map { TagSchema(tag: $0.tag, icon: $0.icon, properties: $0.properties) }
        return FieldGroups(NoteField.fields(values: NoteText.frontmatterValues(note), schemas: schemas), types: types, hidden: hidden, emptied: emptied, filled: filled)
    }

    // MARK: How the note lists its fields

    func testATypedNoteShowsItsTypesFieldsAndClosesTheRest() throws {
        let vault = try vault(["tags/person.md": person])
        let note = "---\ntags: [person]\ncompany: \"[[Studio]]\"\nstatus: backlog\ncategory: other\n---\n"
        let fields = groups(note, vault)
        XCTAssertEqual(fields.shown.map(\.key), ["company"])
        XCTAssertEqual(fields.folded.map(\.key), ["email"])
        XCTAssertEqual(fields.loose.map(\.key), ["status", "category"])
        XCTAssertEqual(fields.foldedLabel, "1 empty")
        XCTAssertEqual(fields.looseLabel, "2 not in Person")
    }

    func testTheFoldSaysWhatItHolds() throws {
        let vault = try vault(["tags/person.md": person])
        let note = "---\ntags: [person]\ncompany: \"[[Studio]]\"\n---\n"
        let hidesCompany = HiddenNoteFields(inType: ["person": ["company"]])
        XCTAssertEqual(groups(note, vault, hidden: hidesCompany).foldedLabel, "2 empty or hidden")
        let filled = "---\ntags: [person]\nemail: a@b.co\ncompany: \"[[Studio]]\"\n---\n"
        XCTAssertEqual(groups(filled, vault, hidden: hidesCompany).foldedLabel, "1 hidden")
        XCTAssertNil(groups(filled, vault).foldedLabel)
        XCTAssertNil(groups(filled, vault).looseLabel)
    }

    func testAComputedFieldOfTheTypeIsNotOutsideIt() throws {
        let vault = try vault(["tags/person.md": "---\nkore: tag\nproperties:\n  - name: Added\n    key: added\n    type: created\n---\n"])
        let fields = groups("---\nadded: 2026-03-01\n---\n", vault)
        XCTAssertEqual(fields.shown.map(\.key), ["added"])
        XCTAssertNil(fields.looseLabel)
    }

    func testAFieldBeingEditedKeepsItsPlace() throws {
        let vault = try vault(["tags/person.md": person])
        XCTAssertEqual(groups("---\ntags: [person]\n---\n", vault, emptied: ["email"]).shown.map(\.key), ["email"])
        let filled = groups("---\nemail: a@b.co\n---\n", vault, filled: ["email"])
        XCTAssertEqual(filled.folded.map(\.key), ["email", "company"])
        XCTAssertEqual(filled.foldedLabel, "2 empty")
    }

    func testANoteWithNoTypeHasNothingOutsideIt() throws {
        let vault = try vault(["Note.md": ""])
        let fields = groups("---\nowner: Ada\nlanguage: it\nrelated:\n---\n", vault, hidden: HiddenNoteFields(everywhere: ["owner"]))
        XCTAssertEqual(fields.shown.map(\.key), ["language"])
        XCTAssertEqual(fields.foldedLabel, "2 empty or hidden")
        XCTAssertNil(fields.looseLabel)
    }

    func testANoteOfTwoTypesNamesNeither() throws {
        let vault = try vault(["tags/person.md": person, "tags/client.md": "---\nkore: tag\nproperties:\n  - name: Since\n    key: since\n    type: date\n---\n"])
        XCTAssertEqual(groups("---\nstatus: backlog\n---\n", vault).looseLabel, "1 not in its types")
    }

    func testAFieldHiddenInEveryNoteFoldsWithTheHidden() throws {
        let vault = try vault(["tags/person.md": person])
        let note = "---\ntags: [person]\nstatus: backlog\ncategory: other\n---\n"
        let fields = groups(note, vault, hidden: HiddenNoteFields(everywhere: ["status"]))
        XCTAssertEqual(fields.loose.map(\.key), ["category"])
        XCTAssertEqual(fields.folded.map(\.key), ["email", "company", "status"])
        XCTAssertEqual(fields.foldedLabel, "3 empty or hidden")
    }

    // MARK: What a field offers

    func testWhatEachFieldOffers() throws {
        let vault = try vault(["tags/person.md": person])
        let types = vault.noteTypes()
        func offers(_ key: String, _ hidden: HiddenNoteFields = .init(), typed: Bool = true) -> [String] {
            let note = "---\nemail: a@b.co\nstatus: backlog\nCompany: Quay\n---\n"
            let all = groups(note, typed ? vault : Vault(root: vault.root.appendingPathComponent("none")), hidden: hidden)
            let field = (all.shown + all.folded + all.loose).first { $0.key == key }
            return field.map { FieldAction.all(for: $0, types: typed ? types : [], hidden: hidden).map(\.title) } ?? []
        }
        XCTAssertEqual(offers("email"), ["Hide in Person notes", "Clear value"])
        XCTAssertEqual(offers("company"), ["Hide in Person notes"])
        XCTAssertEqual(offers("email", HiddenNoteFields(inType: ["person": ["email"]])), ["Show in Person notes", "Clear value"])
        XCTAssertEqual(offers("email", HiddenNoteFields(everywhere: ["email"])), ["Show in all notes", "Clear value"])
        XCTAssertEqual(offers("status"), ["Add to all Person notes", "Remove from this note"])
        XCTAssertEqual(offers("status", HiddenNoteFields(everywhere: ["status"])), ["Show in all notes", "Add to all Person notes", "Remove from this note"])
        XCTAssertEqual(offers("Company"), ["Person already has Company", "Remove from this note"])
        XCTAssertEqual(offers("status", typed: false), ["Hide in notes", "Remove property"])
    }

    // MARK: Hiding

    func testHidingInATypeLeavesTheOtherTypesAlone() throws {
        let vault = try vault([".kore.json": #"{"other": 1, "properties": {"kept": true, "hiddenInNote": ["updated"]}}"#])
        let fields = try HiddenNoteFields.set("company", hidden: true, in: "person", root: vault.root)
        XCTAssertTrue(fields.hides("company", of: "person"))
        XCTAssertFalse(fields.hides("company", of: "client"))
        XCTAssertFalse(fields.hides("company", of: nil))
        XCTAssertTrue(fields.hides("updated", of: "client"), "what every note hides stays hidden")
        XCTAssertEqual(HiddenNoteFields.load(root: vault.root), fields)
        let file = try ConnectorSettingsStore.readVaultFile(root: vault.root)
        XCTAssertEqual(file["other"] as? Int, 1)
        XCTAssertEqual((file["properties"] as? [String: Any])?["kept"] as? Bool, true)
        XCTAssertEqual((file["properties"] as? [String: Any])?["hiddenInNote"] as? [String], ["updated"])
    }

    func testShowingTheLastHiddenFieldLeavesNoEmptyList() throws {
        let vault = try vault([:])
        try FileManager.default.createDirectory(at: vault.root, withIntermediateDirectories: true)
        try HiddenNoteFields.set("company", hidden: true, in: "person", root: vault.root)
        XCTAssertEqual(try HiddenNoteFields.set("company", hidden: false, in: "person", root: vault.root), HiddenNoteFields())
        let file = try ConnectorSettingsStore.readVaultFile(root: vault.root)
        XCTAssertEqual((file["properties"] as? [String: Any])?.isEmpty, true)
    }

    func testABrokenSettingsFileIsNeverWrittenOver() throws {
        let vault = try vault([".kore.json": "{ broken"])
        XCTAssertThrowsError(try HiddenNoteFields.set("company", hidden: true, in: "person", root: vault.root))
        XCTAssertEqual(try vault.read(".kore.json"), "{ broken")
    }

    func testWhatATypeHidesFollowsItsNewTag() throws {
        let vault = try vault(["tags/type/person.md": person, "Ada.md": "---\ntags: [type/person]\n---\n"])
        try HiddenNoteFields.set("company", hidden: true, in: "type/person", root: vault.root)
        let plan = vault.tagRenamePlan(TagRenameRequest(from: "type/person", to: "contact"))
        let (_, log) = vault.applyTagRename(plan)
        XCTAssertEqual(HiddenNoteFields.load(root: vault.root).inType, ["contact": ["company"]])
        _ = vault.undoTagRename(log)
        XCTAssertEqual(HiddenNoteFields.load(root: vault.root).inType, ["type/person": ["company"]])
    }

    // MARK: What the notes hold

    func testFoundPropertiesCountTheNotesAndGuessTheKind() throws {
        let vault = try vault([
            "A.md": "---\nstatus: backlog\nmet: 2026-03-01\nsite: https://a.example\nnote: Met at the fair in spring\nemail: a@b.co\n---\n",
            "B.md": "---\nstatus: active\nmet: 2026-04-02\nlead: \"[[Ada]]\"\ntopics:\n  - art\n  - print\n---\n",
            "C.md": "---\nstatus: backlog\nscore: 4\nnote: Writes about museums\nempty: \"\"\n---\n",
            "D.md": "---\nstatus: backlog\nvip: true\n---\n",
        ])
        let found = vault.foundProperties(in: ["A.md", "B.md", "C.md", "D.md"], declared: ["email"])
        XCTAssertEqual(found.first?.summary, "In 4 notes \u{00B7} backlog, active")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: found.map { ($0.key, $0.type) }),
                       ["status": "select", "met": "date", "site": "url", "note": "text", "lead": "relation", "topics": "multiselect", "score": "number", "vip": "checkbox"])
        XCTAssertEqual(found.map(\.key).prefix(3), ["status", "met", "note"], "the most common first")
        XCTAssertEqual(found.first { $0.key == "vip" }?.summary, "In 1 note")
    }

    func testMixedValuesStayText() {
        XCTAssertEqual(FoundProperty(key: "size", values: [.number(3), .string("large")]).type, "text")
    }

    func testAKeyTheTypeAlreadyHasInOtherCapitalsCannotJoin() {
        XCTAssertFalse(FoundProperty.canJoin("Status", declared: ["status"]))
        XCTAssertEqual(FoundProperty.twin(of: "Status", in: ["email", "status"]), "status")
        XCTAssertFalse(FoundProperty.canJoin("read on", declared: []), "a type's key takes no spaces")
        XCTAssertFalse(FoundProperty.canJoin("tags", declared: []))
        XCTAssertTrue(FoundProperty.canJoin("status", declared: ["email"]))
    }

    // MARK: Joining the type

    func testJoiningTheTypeWritesOnlyTheTypesNote() throws {
        let note = "---\ntags: [person]\nstatus: backlog\n---\nAda\n"
        let vault = try vault(["tags/person.md": person, "A.md": note, "B.md": note])
        let found = vault.foundProperties(in: ["A.md", "B.md"], declared: ["email", "company"])
        let type = try XCTUnwrap(vault.noteTypes().first)
        let declared = try XCTUnwrap(vault.declare(found[0].property, on: type))
        let status = try XCTUnwrap(vault.noteTypes().first?.properties.last)
        XCTAssertEqual([status.key, status.type], ["status", "select"])
        XCTAssertEqual(status.options, ["backlog"])
        XCTAssertEqual(try vault.read("A.md"), note)
        XCTAssertTrue(groups(note, vault).loose.isEmpty)
        XCTAssertNil(try vault.declare(found[0].property, on: type), "it is there already: nothing to undo")
        try vault.undo(declared)
        XCTAssertEqual(try vault.read("tags/person.md"), person)
    }

    /// The type's note joins and comes back byte for byte, however it is written.
    func testUndoPutsTheTypesNoteBackAsItWas() throws {
        let notes = [
            "---\nkore: tag\n---\n# Crew\n",
            "---\nkore: tag\nproperties:\nicon: x\n---\n",
            "---\nkore: tag\nproperties: [{name: Role, key: role, type: text}]\n---\n",
            "---\nlore: tag\nproperties:\n  - name: Role\n    key: role\n    type: text\n---\n",
        ]
        for text in notes {
            let vault = try vault(["tags/Crew.md": text])
            let type = try XCTUnwrap(vault.noteTypes().first)
            let declared = try XCTUnwrap(vault.declare(TypeProperty(name: "status", key: "status", type: "text"), on: type))
            XCTAssertEqual(vault.noteTypes().first?.properties.last?.key, "status", text)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: vault.root.path + "/tags"), ["Crew.md"], "the type's own file, capitals kept")
            try vault.undo(declared)
            XCTAssertEqual(try vault.read("tags/Crew.md"), text)
        }
    }

    func testUndoKeepsWhatTheTypeWasGivenSince() throws {
        let vault = try vault(["tags/person.md": person])
        let type = try XCTUnwrap(vault.noteTypes().first)
        let status = try XCTUnwrap(vault.declare(TypeProperty(name: "status", key: "status", type: "text"), on: type))
        _ = try vault.declare(TypeProperty(name: "role", key: "role", type: "text"), on: type)
        try vault.undo(status)
        XCTAssertEqual(vault.noteTypes().first?.properties.map(\.key), ["email", "company", "role"])
    }

    func testAnItemKoreCannotReadStaysInTheTypesNote() throws {
        let broken = "  - name: Half\n    note: not finished\n"
        let text = "---\nkore: tag\nproperties:\n  - name: Role\n    key: role\n    type: text\n" + broken + "---\n"
        let vault = try vault(["tags/crew.md": text])
        let type = try XCTUnwrap(vault.noteTypes().first)
        _ = try vault.declare(TypeProperty(name: "status", key: "status", type: "text"), on: type)
        XCTAssertTrue(try vault.read("tags/crew.md").contains("type: text\n" + broken + "  - name: status"))
    }

    func testAMissingTypeNoteIsNeverMadeUp() throws {
        let vault = try vault(["tags/person.md": person])
        let type = try XCTUnwrap(vault.noteTypes().first)
        try FileManager.default.removeItem(at: vault.url(for: type.path))
        XCTAssertThrowsError(try vault.declare(TypeProperty(name: "status", key: "status", type: "text"), on: type))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.url(for: type.path).path))
    }

    func testTheKindFollowsTheValueOnScreen() throws {
        let vault = try vault(["A.md": "---\nmet: soon\n---\n", "B.md": "---\nmet: 2026-04-02\n---\n"])
        let found = vault.foundProperty("met", in: ["A.md", "B.md"], shown: .string("2026-03-01"), at: "A.md")
        XCTAssertEqual([found.type, "\(found.count)"], ["date", "2"])
    }

    // MARK: Out of one note

    func testUndoOfRemoveKeepsTheLinesAsWritten() throws {
        let block = "about: |\n  First line.\n\n  Second line.\n"
        for kept in [block, "place:\n  city: Rome\n  floor: 2\n", "code: 007\n", "topics:\n- art\n- print\n"] {
            let note = "---\ntags: [person]\n" + kept + "status: backlog\n---\nAda\n"
            let key = String(kept.prefix { $0 != ":" })
            let removed = try XCTUnwrap(RemovedProperty(key, from: note))
            XCTAssertEqual(removed.text, "---\ntags: [person]\nstatus: backlog\n---\nAda\n")
            XCTAssertEqual(removed.restored(in: removed.text), note)
            XCTAssertEqual(removed.restored(in: removed.text + "More.\n"), note + "More.\n", "edited since: back in its place")
        }
    }

    func testUndoOfRemoveNeverWritesOverANewValue() throws {
        let removed = try XCTUnwrap(RemovedProperty("status", from: "---\nstatus: backlog\n---\nAda\n"))
        XCTAssertEqual(removed.text, "Ada\n")
        XCTAssertEqual(removed.restored(in: "---\nstatus: done\n---\nAda\n"), "---\nstatus: done\n---\nAda\n")
        XCTAssertEqual(removed.restored(in: "Ada, again\n"), "---\nstatus: backlog\n---\nAda, again\n")
        let long = try XCTUnwrap(RemovedProperty("status", from: "---\na: 1\nstatus: backlog\n---\n"))
        XCTAssertEqual(long.restored(in: "---\na:\n  - x\n  - y\n---\n"), "---\na:\n  - x\n  - y\nstatus: backlog\n---\n")
        XCTAssertNil(RemovedProperty("role", from: "---\nstatus: backlog\n---\n"))
    }

    func testALooseKeyIsOfferedToATypeUnlessItHasItAlready() {
        let type = NoteType(tag: "crew", key: "crew", icon: nil, folder: nil, summary: nil,
                            properties: [SchemaProperty(name: "Status", key: "status", type: "status", options: [], target: nil)], path: "tags/crew.md")
        XCTAssertEqual(type.joining("role"), .offered)
        XCTAssertEqual(type.joining("STATUS"), .has("Status"))
        XCTAssertNil(type.joining("cover"), "the page keeps it for itself")
    }

    func testANewFieldsNameMustBeFree() {
        let taken = ["Read on", "read-on"]
        XCTAssertNil(NoteField.problem(naming: "", taken: taken, in: "Crew"))
        XCTAssertNil(NoteField.problem(naming: "Role", taken: taken, in: "Crew"))
        XCTAssertEqual(NoteField.problem(naming: "read ON", taken: taken, in: "Crew"), "Crew already has read-on.")
        XCTAssertEqual(NoteField.problem(naming: "Tags", taken: taken, in: "Crew"), "Kore keeps this name for itself.")
    }
}
