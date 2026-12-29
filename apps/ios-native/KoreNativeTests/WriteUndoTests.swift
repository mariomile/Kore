import XCTest
@testable import Kore_Native

/// Undo takes back what a write did and nothing else: a line that another
/// writer adds right after it is not the write's to remove.
final class WriteUndoTests: XCTestCase {
    private var vault: Vault!
    private var tools: VaultTools!
    private let theirs = "a line the editor saved meanwhile\n"

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("write-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        vault = Vault(root: root)
        tools = VaultTools(vault: vault, allowPrivate: false)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: vault.root) }

    private func write(_ text: String, _ path: String = "Plan.md") throws {
        let file = vault.url(for: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Runs `body` while another writer adds its line the moment the first write is in.
    private func joined<Result>(_ body: () throws -> Result) rethrows -> Result {
        var isAdded = false
        let watch = NotificationCenter.default.addObserver(forName: .koreVaultWrote, object: nil, queue: nil) { [vault, theirs] note in
            guard !isAdded, let file = note.object as? URL, file.path.hasPrefix(vault!.root.path) else { return }
            isAdded = true
            try? ((try? String(contentsOf: file, encoding: .utf8)) ?? "").appending(theirs).write(to: file, atomically: true, encoding: .utf8)
        }
        defer { NotificationCenter.default.removeObserver(watch) }
        return try body()
    }

    func testAWriteReturnsTheTextItFoundAndTheTextItLeft() throws {
        try write("one\n")
        let edited = try joined { try vault.edit("Plan.md") { $0 + "two\n" } }
        XCTAssertEqual(edited, NoteChange(path: "Plan.md", before: "one\n", after: "one\ntwo\n"))
        XCTAssertEqual(try joined { try vault.append("first", to: "New.md") }, NoteChange(path: "New.md", before: nil, after: "first\n"))
        XCTAssertNil(try vault.change("None.md") { _ in nil })
        XCTAssertEqual(try vault.edit("New.md") { $0 }.isEmpty, true)
    }

    func testABatchTakenBackLeavesWhatCameInBetween() throws {
        try write("- [ ] one\n- [ ] two\n")
        let batch = joined { vault.change(vault.tasks(in: "Plan.md")) { try vault.toggleTask($0) } }
        XCTAssertEqual(batch.failed, 0)
        XCTAssertEqual(try vault.read("Plan.md"), "- [x] one\n- [x] two\n" + theirs)
        try vault.undo(batch.changes)
        XCTAssertEqual(try vault.read("Plan.md"), "- [ ] one\n- [ ] two\n" + theirs)
    }

    func testABatchOverOneNoteIsOneRecord() throws {
        try write("- [ ] one\n- [ ] two\n- [ ] three\n")
        let batch = vault.change(vault.tasks(in: "Plan.md")) { try vault.toggleTask($0) }
        XCTAssertEqual(batch.changes, [NoteChange(path: "Plan.md", before: "- [ ] one\n- [ ] two\n- [ ] three\n", after: "- [x] one\n- [x] two\n- [x] three\n")])
    }

    /// Every chat tool that writes: Undo never takes a line that came after it.
    func testTheChatsUndoNeverTakesAnotherWritersLine() throws {
        let start = "# Plan\n\n- [ ] call Ada\nold words\n"
        let writes: [(String, () throws -> VaultTools.Output)] = [
            ("today", { try self.tools.addToToday("bread", task: false) }),
            ("append", { try self.tools.append("more", to: "Plan.md") }),
            ("edit", { try self.tools.edit("Plan.md", find: "old", replace: "new") }),
            ("create", { try self.tools.create(title: "Trip", body: "Rome", folder: "") }),
            ("complete", { try self.tools.completeTask("call Ada", in: "Plan.md") }),
            ("property", { try self.tools.setNoteProperty(path: "Plan.md", key: "status", value: "open", clear: false) }),
            ("type", { try self.tools.setNoteType(path: "Plan.md", tag: "project", remove: false) }),
            ("icon", { try self.tools.setTagIcon(tag: "project", icon: "folder") }),
            ("schema", { try self.tools.setTagSchema(tag: "book", properties: [["name": "Author", "type": "text"]]) }),
        ]
        for (name, tool) in writes {
            try write(start)
            let done = try joined(tool)
            let change = try XCTUnwrap(done.activity.changes?.first, name)
            XCTAssertFalse(change.after.contains(theirs), "\(name) counts it as its own")
            XCTAssertThrowsError(try vault.undo([change]), name) { XCTAssertTrue($0.localizedDescription.hasSuffix("changed since, so it was left as it is."), $0.localizedDescription) }
            XCTAssertTrue(try vault.read(change.path).hasSuffix(theirs), name)
        }
    }

    func testTheChatsUndoPutsANoteBackOrInTheTrash() throws {
        try write("old\n")
        let edited = try tools.edit("Plan.md", find: "old", replace: "new"), made = try tools.create(title: "Trip", body: "Rome", folder: "")
        try vault.undo(XCTUnwrap(edited.activity.changes) + XCTUnwrap(made.activity.changes))
        XCTAssertEqual(try vault.read("Plan.md"), "old\n")
        XCTAssertFalse(Vault.present(vault.url(for: "Trip.md")))
        XCTAssertEqual(try vault.read(".trash/Trip.md"), "# Trip\n\nRome\n")
        XCTAssertNoThrow(try vault.undo(XCTUnwrap(made.activity.changes)), "back already")
    }

    /// Both notes are looked at before either is written.
    func testNothingGoesBackWhenOneNoteMovedOn() throws {
        try write("one\n")
        try write("two\n", "Other.md")
        let changes = try [vault.edit("Plan.md") { $0 + "more\n" }, vault.edit("Other.md") { $0 + "more\n" }]
        try vault.append("mine", to: "Plan.md")
        XCTAssertThrowsError(try vault.undo(changes))
        XCTAssertEqual(try vault.read("Other.md"), "two\nmore\n")
    }
}
