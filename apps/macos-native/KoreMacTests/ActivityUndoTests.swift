import XCTest
@testable import Kore_Native

/// Undoing a sitting from Activity never overwrites a note made since, never
/// trashes a note whose replacement failed to write, and says where it
/// stopped. Each case is a real Git repository in a temporary folder.
final class ActivityUndoTests: XCTestCase {
    private var root: URL!
    private var vault: Vault { Vault(root: root) }

    override func setUpWithError() throws {
        try XCTSkipUnless(NoteGit.available, "Git is needed to read the history")
        root = FileManager.default.temporaryDirectory.appending(path: "activity-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        git("init", "-q")
        write("Seed.md", "# Seed\n")
        commit("Kore sync")
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appending(path: "Old").path) }
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: Cases

    func testUndoRenamePutsTheNoteBackAndTrashesTheNewName() throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")

        let steps = try plannedSteps()
        let outcome = ActivityLog.apply(steps, in: vault)
        XCTAssertNil(outcome.stopped)
        XCTAssertEqual(read("A.md"), "# A\nfirst\n")
        XCTAssertNil(read("B.md"), "the renamed file went to the trash")
        XCTAssertEqual(outcome.restored, ["A.md"])
        XCTAssertEqual(outcome.removed, ["B.md"])
    }

    func testARecreatedOldNameBlocksTheUndoAndNothingIsWritten() throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")
        // A new note at the old name, not yet in the history.
        write("A.md", "# A\nsomething new\n")

        guard case .failure(let failure) = plan() else { return XCTFail("the plan must refuse") }
        XCTAssertEqual(failure.conflicts.map(\.0), ["A.md"])
        XCTAssertEqual(read("A.md"), "# A\nsomething new\n")
        XCTAssertEqual(read("B.md"), "# A\nfirst\n")
    }

    func testANoteMadeAtTheOldNameAfterThePlanStopsTheRunAndKeepsBoth() throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")

        let steps = try plannedSteps()
        write("A.md", "# A\nmade meanwhile\n")
        let outcome = ActivityLog.apply(steps, in: vault)
        XCTAssertEqual(outcome.stopped?.path, "A.md")
        XCTAssertTrue(outcome.restored.isEmpty && outcome.removed.isEmpty)
        XCTAssertEqual(read("A.md"), "# A\nmade meanwhile\n")
        XCTAssertEqual(read("B.md"), "# A\nfirst\n", "B is still there and readable")
    }

    func testAFailedWriteNeverTrashesTheRenamedNote() throws {
        write("Old/A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "Old/A.md", "B.md")
        commit("Move", agent: "Flow agent")
        // The old folder can't be written to.
        try FileManager.default.createDirectory(at: root.appending(path: "Old"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.appending(path: "Old").path)

        let steps = try plannedSteps()
        let outcome = ActivityLog.apply(steps, in: vault)
        XCTAssertEqual(outcome.stopped?.path, "Old/A.md")
        XCTAssertTrue(outcome.removed.isEmpty)
        XCTAssertEqual(read("B.md"), "# A\nfirst\n", "B is not trashed after the failed write")
    }

    func testAnEditAfterThePlanStopsTheRun() throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        write("A.md", "# A\nby the agent\n")
        commit("Edit", agent: "Flow agent")

        let steps = try plannedSteps()
        write("A.md", "# A\ntyped meanwhile\n")
        let outcome = ActivityLog.apply(steps, in: vault)
        XCTAssertEqual(outcome.stopped?.reason, "changed while undoing")
        XCTAssertEqual(read("A.md"), "# A\ntyped meanwhile\n")
    }

    func testCaseOnlyRenameIsRenamedBackNotTrashed() throws {
        write("note.md", "# note\nfirst\n")
        commit("Kore sync")
        git("mv", "note.md", "Note.md")
        commit("Rename", agent: "Flow agent")

        let steps = try plannedSteps()
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps[0].action, .renameBack(to: "note.md", "# note\nfirst\n"))
        let outcome = ActivityLog.apply(steps, in: vault)
        XCTAssertNil(outcome.stopped)
        XCTAssertTrue(outcome.removed.isEmpty, "the one file is renamed back, never trashed")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".md") }
        XCTAssertTrue(names.contains("note.md"), "\(names)")
        XCTAssertFalse(names.contains("Note.md"), "\(names)")
        XCTAssertEqual(read("note.md"), "# note\nfirst\n")
    }

    func testUndoingAnAddedNoteTrashesIt() throws {
        write("New.md", "# New\n")
        commit("Add", agent: "Flow agent")

        let outcome = ActivityLog.apply(try plannedSteps(), in: vault)
        XCTAssertNil(outcome.stopped)
        XCTAssertEqual(outcome.removed, ["New.md"])
        XCTAssertNil(read("New.md"))
    }

    // MARK: Helpers

    private func plan() -> Result<[ActivityLog.Step], ActivityLog.UndoFailure> {
        guard let page = ActivityLog.page(root: root, skip: 0, limit: 50),
              let sitting = ActivityLog.sittings(page.commits).first(where: { $0.author.key == ActivityAuthor.agent("Flow agent").key })
        else { return .success([]) }
        return ActivityLog.plan(sitting, root: root)
    }

    private func plannedSteps(file: StaticString = #filePath, line: UInt = #line) throws -> [ActivityLog.Step] {
        switch plan() {
        case .success(let steps):
            XCTAssertFalse(steps.isEmpty, "the agent's sitting is planned", file: file, line: line)
            return steps
        case .failure(let failure):
            XCTFail("unexpected conflicts \(failure.conflicts)", file: file, line: line)
            throw XCTSkip("no plan")
        }
    }

    private func write(_ path: String, _ text: String) {
        let url = root.appending(path: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    @discardableResult
    private func git(_ args: String...) -> String? {
        NoteGit.git(["-c", "user.name=Kore", "-c", "user.email=kore@example.invalid"] + args, in: root)
    }

    private func commit(_ message: String, agent: String? = nil) {
        git("add", "-A")
        if let agent {
            git("commit", "-q", "-m", message, "-m", "Kore-Agent: \(agent)")
        } else {
            git("commit", "-q", "-m", message)
        }
    }
}
