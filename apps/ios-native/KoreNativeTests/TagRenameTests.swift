import XCTest
@testable import Kore_Native

/// Renaming and merging tags against Tauri's own cases
/// (packages/core/src/tags/tag-rename.test.ts), then end to end on a vault.
final class TagRenameTests: XCTestCase {
    private let rename = TagRenameRequest(from: "type/project", to: "project")

    // MARK: renameTagInSource

    func testRenamesFrontmatterListsNestedTagsAndBodyHashtagsTouchingNothingElse() {
        let long = String(repeating: "x", count: 120)
        let source = [
            "---", "description: \"\(long)\"", "tags:", "  - type/project", "  - \"#type/project/client\"", "  - domain/tools", "---",
            "# Atlas #type/project", "", "See `#type/project` and [[type/project]].", "",
        ].joined(separator: "\n")
        XCTAssertEqual(TagRename.renaming(source, rename), [
            "---", "description: \"\(long)\"", "tags:", "  - project", "  - \"#project/client\"", "  - domain/tools", "---",
            "# Atlas #project", "", "See `#type/project` and [[type/project]].", "",
        ].joined(separator: "\n"))
    }

    func testKeepsFlowListsAndStringValuesInTheirOwnStyle() {
        XCTAssertEqual(TagRename.renaming("---\ntags: [\"type/project\", \"a\"]\n---\nBody\n", rename), "---\ntags: [\"project\", \"a\"]\n---\nBody\n")
        XCTAssertEqual(TagRename.renaming("---\ntags: a, type/project\n---\n", rename), "---\ntags: a, project\n---\n")
    }

    func testDropsTheEntryAMergeDuplicatesInBlockAndFlowLists() {
        XCTAssertEqual(TagRename.renaming("---\ntags:\n  - project\n  - type/project\n---\n", rename), "---\ntags:\n  - project\n---\n")
        XCTAssertEqual(TagRename.renaming("---\ntags: [\"type/project\", \"project\"]\n---\n", rename), "---\ntags: [\"project\"]\n---\n")
    }

    func testLeavesANoteWithoutTheTagAlone() {
        XCTAssertNil(TagRename.renaming("---\ntags: [type/projects]\n---\n#typeX\n", rename))
    }

    func testRewritesADefinitionsExtendsAndRelationTarget() {
        let definition = "---\nkore: tag\nextends: type/project\nproperties:\n  - key: parent\n    type: relation\n    target: type/project\n---\n"
        XCTAssertEqual(TagRename.renaming(definition, rename),
                       "---\nkore: tag\nextends: project\nproperties:\n  - key: parent\n    type: relation\n    target: project\n---\n")
        // Native's flow-map rows (`- {..., target: x}`) too.
        XCTAssertEqual(TagRename.renaming("---\nkore: tag\nproperties:\n  - {name: P, key: p, type: relation, target: type/project}\n---\n", rename),
                       "---\nkore: tag\nproperties:\n  - {name: P, key: p, type: relation, target: project}\n---\n")
    }

    /// A note that only mentions the tag in prose changes too (renameBodyTags).
    func testAMentionOnlyNoteIsRewritten() {
        XCTAssertEqual(TagRename.renaming("# Notes\n\nTalked about #Type/Project/client today, see https://x.io/#type/project.\n", rename),
                       "# Notes\n\nTalked about #project/client today, see https://x.io/#type/project.\n")
        // A fenced block stays as written.
        XCTAssertNil(TagRename.renaming("```\n#type/project\n```\n", rename))
    }

    // MARK: renameTagInBaseSource

    func testRewritesTagFiltersInASavedViewAndNothingElse() {
        let source = [
            "filters:", "  and:", "    - file.hasTag(\"type/project\")", "    - file.tags.contains('type/project/client')",
            "    - file.tags.containsAny(\"domain/tools\", \"#type/project\")", "    - file.hasTag(\"type/projects\")",
            "    - note.status == \"type/project\"", "formulas:", "  kind: if(file.hasTag(\"type/project\"), \"Project\", \"Other\")", "",
        ].joined(separator: "\n")
        XCTAssertEqual(TagRename.renamingBase(source, rename), [
            "filters:", "  and:", "    - file.hasTag(\"project\")", "    - file.tags.contains('project/client')",
            "    - file.tags.containsAny(\"domain/tools\", \"#project\")", "    - file.hasTag(\"type/projects\")",
            "    - note.status == \"type/project\"", "formulas:", "  kind: if(file.hasTag(\"project\"), \"Project\", \"Other\")", "",
        ].joined(separator: "\n"))
    }

    func testMatchesTheTagFoldedAndReturnsNilWhenNoFilterNamesIt() {
        XCTAssertEqual(TagRename.renamingBase("filters: file.hasTag(\"Type/Project\")", rename), "filters: file.hasTag(\"project\")")
        XCTAssertNil(TagRename.renamingBase("filters: file.hasTag(\"concept\")", rename))
    }

    // MARK: planTagRename

    func testPlanRewritesTheSavedViewsThatFilterByTheTag() {
        let plan = TagRename.plan(rename, notes: [], definitions: [], tags: ["type/project"], bases: [
            ("views/projects.base", "filters: file.hasTag(\"type/project\")\n"),
            ("views/people.base", "filters: file.hasTag(\"person\")\n"),
        ])
        XCTAssertEqual(plan.baseWrites, [TagRenameWrite(path: "views/projects.base", before: "filters: file.hasTag(\"type/project\")\n", after: "filters: file.hasTag(\"project\")\n")])
    }

    func testPlanMovesTheDefinitionOrKeepsItWhenTheNewNameHasOne() {
        let notes = [(path: "a.md", source: "#type/project\n")]
        let free = TagRename.plan(rename, notes: notes, definitions: [("type/project", "tags/type/project.md")], tags: ["type/project", "type/project/client"])
        XCTAssertEqual(free.writes.count, 1)
        XCTAssertEqual(free.moves, [TagDefinitionMove(from: "tags/type/project.md", to: "tags/project.md")])
        XCTAssertEqual(free.nestedTags, ["project/client"])
        XCTAssertFalse(free.merges)

        let taken = TagRename.plan(rename, notes: notes, definitions: [("type/project", "tags/type/project.md"), ("project", "tags/project.md")], tags: ["type/project", "project"])
        XCTAssertEqual(taken.moves, [])
        XCTAssertEqual(taken.keptDefinitions, ["tags/type/project.md"])
        XCTAssertTrue(taken.merges)
    }

    func testRefusesAnEmptyInvalidOrUnchangedName() {
        XCTAssertNotNil(TagRename.problem(TagRenameRequest(from: "a", to: " ")))
        XCTAssertNotNil(TagRename.problem(TagRenameRequest(from: "a", to: "1x")))
        XCTAssertNotNil(TagRename.problem(TagRenameRequest(from: "a", to: "#a")))
        XCTAssertNil(TagRename.problem(TagRenameRequest(from: "a", to: "A")))
    }

    // MARK: On a vault

    private var root: URL!
    private var vault: Vault!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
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

    func testRenamingRewritesBodiesFrontmatterAndMovesTheDefinitionThenUndoes() throws {
        try put("tags/atlas.md", "---\nkore: tag\nproperties:\n  - name: Status\n    key: status\n    type: select\n---\n")
        try put("A.md", "---\ntags: [atlas, work]\n---\n# A\n")
        try put("B.md", "# B\n\nPlanning with #atlas today.\n")
        try put("C.md", "# C\n\nNothing here.\n")
        let r = TagRenameRequest(from: "atlas", to: "Orbit")
        try put("daily/2026-12-14.md", "Launch moved. #atlas\n")
        let plan = vault.tagRenamePlan(r)
        XCTAssertEqual(plan.writes.map(\.path), ["A.md", "B.md", "daily/2026-12-14.md"])
        XCTAssertEqual(plan.moves, [TagDefinitionMove(from: "tags/atlas.md", to: "tags/orbit.md")])
        let (outcome, log) = vault.applyTagRename(plan)
        XCTAssertEqual(outcome, TagRenameOutcome(changed: 3, failures: []))
        XCTAssertEqual(try vault.read("daily/2026-12-14.md"), "Launch moved. #Orbit\n")
        XCTAssertEqual(try vault.read("A.md"), "---\ntags: [Orbit, work]\n---\n# A\n")
        XCTAssertEqual(try vault.read("B.md"), "# B\n\nPlanning with #Orbit today.\n")
        XCTAssertEqual(try vault.read("tags/orbit.md"), "---\nkore: tag\nproperties:\n  - name: Status\n    key: status\n    type: select\n---\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("tags/atlas.md").path))

        let undone = vault.undoTagRename(log)
        XCTAssertEqual(undone.changed, 3)
        XCTAssertEqual(try vault.read("A.md"), "---\ntags: [atlas, work]\n---\n# A\n")
        XCTAssertEqual(try vault.read("B.md"), "# B\n\nPlanning with #atlas today.\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("tags/atlas.md").path))
    }

    func testMergingIntoAnExistingTagDedupesAndKeepsBothDefinitions() throws {
        try put("tags/atlas.md", "---\nkore: tag\nproperties: []\n---\n")
        try put("tags/orbit.md", "---\nkore: tag\nproperties:\n  - name: Due\n    key: due\n    type: date\n---\n")
        try put("A.md", "---\ntags:\n  - orbit\n  - atlas\n---\n# A\n")
        try put("B.md", "---\ntags: [orbit]\n---\n# B\n")
        let plan = vault.tagRenamePlan(TagRenameRequest(from: "atlas", to: "orbit"))
        XCTAssertTrue(plan.merges)
        XCTAssertEqual(plan.moves, [])
        XCTAssertEqual(plan.keptDefinitions, ["tags/atlas.md"])
        _ = vault.applyTagRename(plan)
        XCTAssertEqual(try vault.read("A.md"), "---\ntags:\n  - orbit\n---\n# A\n")
        XCTAssertEqual(try vault.read("B.md"), "---\ntags: [orbit]\n---\n# B\n")
        XCTAssertEqual(try vault.read("tags/orbit.md"), "---\nkore: tag\nproperties:\n  - name: Due\n    key: due\n    type: date\n---\n")
    }

    func testANoteEditedSinceThePreviewIsLeftAndNamed() throws {
        try put("A.md", "#atlas\n")
        let plan = vault.tagRenamePlan(TagRenameRequest(from: "atlas", to: "orbit"))
        try put("A.md", "#atlas and more\n")
        let (outcome, _) = vault.applyTagRename(plan)
        XCTAssertEqual(outcome.changed, 0)
        XCTAssertEqual(outcome.failures, ["A.md: was edited in the meantime"])
        XCTAssertEqual(try vault.read("A.md"), "#atlas and more\n")
    }
}
