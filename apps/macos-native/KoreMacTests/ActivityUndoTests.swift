import XCTest
@testable import Kore_Native

/// Undoing a sitting from Activity keeps what was written since, never
/// overwrites a note made since, never trashes a note whose replacement
/// failed to write, and names what it left. Each case is a real Git repository in a temporary folder.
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

    func testUndoRenameMovesTheNoteBack() async throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")

        let steps = await plannedSteps()
        let outcome = SessionUndo.apply(steps, in: vault)
        XCTAssertEqual(outcome.left, [])
        XCTAssertEqual(read("A.md"), "# A\nfirst\n")
        XCTAssertNil(read("B.md"))
        XCTAssertEqual(outcome.restored, ["A.md"])
        XCTAssertEqual(outcome.departures, [Departure(path: "B.md", movedTo: "A.md")])
        XCTAssertTrue(outcome.trashed.isEmpty, "the one file moved, no copy of it is left")
    }

    func testARecreatedOldNameLeavesBothNotes() async throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")
        // A new note at the old name, not yet in the history.
        write("A.md", "# A\nsomething new\n")

        let plan = await plan()
        XCTAssertTrue(plan.steps.isEmpty)
        XCTAssertEqual(plan.left, [.init(path: "A.md", reason: "a note is there again")])
        XCTAssertEqual(read("A.md"), "# A\nsomething new\n")
        XCTAssertEqual(read("B.md"), "# A\nfirst\n")
    }

    func testANoteMadeAtTheOldNameAfterThePlanKeepsBoth() async throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")

        let steps = await plannedSteps()
        write("A.md", "# A\nmade meanwhile\n")
        let outcome = SessionUndo.apply(steps, in: vault)
        XCTAssertEqual(outcome.left.map(\.path), ["A.md"])
        XCTAssertTrue(outcome.restored.isEmpty && outcome.trashed.isEmpty)
        XCTAssertEqual(read("A.md"), "# A\nmade meanwhile\n")
        XCTAssertEqual(read("B.md"), "# A\nfirst\n", "B is still there and readable")
    }

    func testAFailedWriteNeverTrashesTheRenamedNote() async throws {
        write("Old/A.md", "# A\nfirst\n")
        commit("Kore sync")
        git("mv", "Old/A.md", "B.md")
        commit("Move", agent: "Flow agent")
        // The old folder can't be written to.
        try FileManager.default.createDirectory(at: root.appending(path: "Old"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.appending(path: "Old").path)

        let steps = await plannedSteps()
        let outcome = SessionUndo.apply(steps, in: vault)
        XCTAssertEqual(outcome.left.map(\.path), ["Old/A.md"])
        XCTAssertTrue(outcome.trashed.isEmpty)
        XCTAssertEqual(read("B.md"), "# A\nfirst\n", "B is not trashed after the failed write")
    }

    func testAnEditAfterThePlanLeavesTheNote() async throws {
        write("A.md", "# A\nfirst\n")
        commit("Kore sync")
        write("A.md", "# A\nby the agent\n")
        commit("Edit", agent: "Flow agent")

        let steps = await plannedSteps()
        write("A.md", "# A\ntyped meanwhile\n")
        let outcome = SessionUndo.apply(steps, in: vault)
        XCTAssertEqual(outcome.left.map(\.reason), ["changed while undoing"])
        XCTAssertEqual(read("A.md"), "# A\ntyped meanwhile\n")
    }

    func testCaseOnlyRenameIsRenamedBackNotTrashed() async throws {
        write("note.md", "# note\nfirst\n")
        commit("Kore sync")
        git("mv", "note.md", "Note.md")
        commit("Rename", agent: "Flow agent")

        let steps = await plannedSteps()
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps[0].action, .renameBack(to: "note.md", "# note\nfirst\n"))
        let outcome = SessionUndo.apply(steps, in: vault)
        XCTAssertEqual(outcome.left, [])
        XCTAssertTrue(outcome.trashed.isEmpty, "the one file is renamed back, never trashed")
        XCTAssertEqual(outcome.departures.map(\.movedTo), outcome.restored, "and its page goes with it")
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".md") }
        XCTAssertTrue(names.contains("note.md"), "\(names)")
        XCTAssertFalse(names.contains("Note.md"), "\(names)")
        XCTAssertEqual(read("note.md"), "# note\nfirst\n")
    }

    func testUndoingAnAddedNoteTrashesIt() async throws {
        write("New.md", "# New\n")
        commit("Add", agent: "Flow agent")

        let steps = await plannedSteps()
        let outcome = SessionUndo.apply(steps, in: vault)
        XCTAssertEqual(outcome.left, [])
        XCTAssertEqual(outcome.trashed, ["New.md": ".trash/New.md"])
        XCTAssertEqual(outcome.departures, [Departure(path: "New.md")])
        XCTAssertNil(read("New.md"))
    }

    // MARK: What was written since

    func testOneNoteChangedSinceNoLongerHoldsBackTheOthersAndKeepsItsLines() async {
        write("A.md", "# A\none\ntwo\n")
        write("B.md", "# B\nold\n")
        commit("Kore sync")
        write("A.md", "# A\nONE\nTWO\n")
        write("B.md", "# B\nnew\n")
        write("C.md", "# C\n")
        commit("Edit", agent: "Flow agent")
        write("A.md", "# A\nONE\nTWO, mine\nadded\n")

        let plan = await plan()
        let outcome = SessionUndo.apply(plan.steps, in: vault)
        XCTAssertEqual(outcome.stayed, 2)
        XCTAssertEqual(plan.left + outcome.left, [])
        XCTAssertEqual(read("A.md"), "# A\none\nTWO, mine\nadded\n")
        XCTAssertEqual(read("B.md"), "# B\nold\n")
        XCTAssertNil(read("C.md"))
    }

    func testARenamedNoteEditedSinceGoesBackWithTheEdit() async {
        write("A.md", "# A\none\ntwo\nthree\nfour\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")
        write("B.md", "# A\none\ntwo\nthree\nfour\nmine\n")

        let steps = await plannedSteps()
        XCTAssertEqual(SessionUndo.apply(steps, in: vault).left, [])
        XCTAssertEqual(read("A.md"), "# A\none\ntwo\nthree\nfour\nmine\n")
        XCTAssertNil(read("B.md"))
    }

    func testNotesMadeAgainOrAddedToAreLeftAndTheRestGoesBack() async {
        write("Gone.md", "# Gone\n")
        write("Lost/Deep.md", "# Deep\n")
        commit("Kore sync")
        try? FileManager.default.removeItem(at: root.appending(path: "Gone.md"))
        try? FileManager.default.removeItem(at: root.appending(path: "Lost"))
        write("New.md", "# New\n")
        commit("Work", agent: "Flow agent")
        write("Gone.md", "# Mine\n")
        write("New.md", "# New\nmine\n")

        let plan = await plan()
        XCTAssertEqual(Set(plan.left.map(\.path)), ["Gone.md", "New.md"])
        XCTAssertEqual(SessionUndo.apply(plan.steps, in: vault).restored, ["Lost/Deep.md"])
        XCTAssertEqual(read("Gone.md"), "# Mine\n")
        XCTAssertEqual(read("New.md"), "# New\nmine\n")
        XCTAssertEqual(read("Lost/Deep.md"), "# Deep\n")
    }

    // MARK: Several changes in one sitting

    func testANoteEditedThenRenamedIsOneNote() async {
        write("A.md", "# A\none\ntwo\nthree\n")
        commit("Kore sync")
        write("A.md", "# A\none\ntwo\nthree\nagent\n")
        commit("Edit", agent: "Flow agent")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")

        let steps = await plannedSteps()
        XCTAssertEqual(SessionUndo.apply(steps, in: vault).left, [])
        XCTAssertEqual(read("A.md"), "# A\none\ntwo\nthree\n")
        XCTAssertNil(read("B.md"))
    }

    func testANoteRenamedThenEditedGoesBackToItsName() async {
        write("A.md", "# A\none\ntwo\nthree\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")
        write("B.md", "# A\none\ntwo\nthree\nagent\n")
        commit("Edit", agent: "Flow agent")

        let steps = await plannedSteps()
        XCTAssertEqual(SessionUndo.apply(steps, in: vault).left, [])
        XCTAssertEqual(read("A.md"), "# A\none\ntwo\nthree\n")
        XCTAssertNil(read("B.md"))
    }

    func testANoteRenamedThenDeletedComesBackAtItsName() async {
        write("A.md", "# A\none\ntwo\nthree\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")
        git("rm", "-q", "B.md")
        commit("Delete", agent: "Flow agent")

        let steps = await plannedSteps()
        XCTAssertEqual(SessionUndo.apply(steps, in: vault).left, [])
        XCTAssertEqual(read("A.md"), "# A\none\ntwo\nthree\n")
    }

    func testANoteDeletedThenMadeAgainByTheAgentGetsItsTextBack() async {
        write("A.md", "# A\nold\n")
        commit("Kore sync")
        git("rm", "-q", "A.md")
        commit("Delete", agent: "Flow agent")
        write("A.md", "# A\nagent\n")
        commit("Add", agent: "Flow agent")

        let steps = await plannedSteps()
        XCTAssertEqual(SessionUndo.apply(steps, in: vault).left, [])
        XCTAssertEqual(read("A.md"), "# A\nold\n")
    }

    func testANoteRewrittenWithItsNameInAnotherCaseIsOneNote() async {
        write("note.md", "# note\nfirst\n")
        commit("Kore sync")
        git("rm", "-q", "note.md")
        write("Note.md", "something else altogether, longer than before\n")
        commit("Rewrite", agent: "Flow agent")

        let steps = await plannedSteps()
        XCTAssertEqual(steps.map(\.action), [.renameBack(to: "note.md", "# note\nfirst\n")])
    }

    // MARK: Whose, and why

    func testTheHistoryKeepsTheOwnersWorkApartAndSaysWhyAnAgentWrote() async throws {
        write("A.md", "# A\none\n")
        git("add", "-A")
        git("commit", "-q", "-m", "Work", "-m", "Kore-Agent: Flow agent\nKore-Why: Prepared the review")
        write("Mine.md", "# Mine\n")
        commit("Kore sync")
        git("mv", "A.md", "B.md")
        commit("Rename", agent: "Flow agent")

        let agents = await sessions(), owner = await sessions(ofOwner: true)
        XCTAssertEqual(agents.map { $0.title { $0 } }, ["Prepared the review"])
        XCTAssertEqual(agents[0].notes.map(\.kind), [.added])
        XCTAssertEqual(agents[0].notes.map(\.path), ["B.md"])
        XCTAssertEqual(owner.map { $0.notes.map(\.path) }, [["Mine.md", "Seed.md"]])
    }

    // MARK: Helpers

    private func sessions(ofOwner: Bool = false) async -> [ActivitySession] {
        ActivitySession.sessions(of: (try? await GitActivity(root: root)?.page(ofOwner: ofOwner, after: nil).writes) ?? [])
    }

    private func plan() async -> SessionUndo.Plan {
        guard let session = await sessions().first(where: { $0.author == .agent("Flow agent") }),
              let texts = try? await GitActivity(root: root)?.texts(of: session.writes) else { return .init() }
        return SessionUndo.plan(session.notes.compactMap { SessionNoteDetail($0, texts: texts, now: nil).change }, root: root)
    }

    private func plannedSteps(file: StaticString = #filePath, line: UInt = #line) async -> [SessionUndo.Step] {
        let plan = await plan()
        XCTAssertFalse(plan.steps.isEmpty, "the agent's sitting is planned", file: file, line: line)
        XCTAssertEqual(plan.left, [], file: file, line: line)
        return plan.steps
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
