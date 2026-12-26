import XCTest
@testable import Kore_Native

/// Move to… (core task-move.ts): the task travels with its subtasks, lands
/// at the end of a section, and a lost section comes back as a heading.
final class TaskMoveTests: XCTestCase {
    func testCutTakesTheNestedItemsAndDedents() {
        let note = "# Day\n- [ ] keep\n  - [ ] call Andrea\n    - [ ] book room\n- [ ] after\n"
        let offset = (note as NSString).range(of: "[ ] call").location
        let cut = TaskMove.cut(note, at: [offset])
        XCTAssertEqual(cut.blocks[offset], ["- [ ] call Andrea", "  - [ ] book room"])
        XCTAssertEqual(cut.source, "# Day\n- [ ] keep\n- [ ] after\n")
    }

    /// A nested task's tab-indented subtask and its paragraph after a blank
    /// line travel; headings inside code are no section.
    func testCutFollowsTheEditorsBlockAndSectionsSkipCode() {
        let note = "- [ ] call\r\n\t- [ ] book\r\n\r\n  why it matters\r\nnext\r\n"
        let cut = TaskMove.cut(note, at: [2])
        XCTAssertEqual(cut.blocks[2], ["- [ ] call", "\t- [ ] book", "", "  why it matters"])
        XCTAssertEqual(cut.source, "next\r\n")
        XCTAssertEqual(TaskMove.sections(in: "---\ntags: a\n---\n# T\n## Next\n```\n## not one\n```\n- a\n  ## nor this\n"), ["Next"])
    }

    /// Both halves come back, or neither: with the project edited since, the
    /// task must not return to its note and stay in the project too.
    func testUndoIsRefusedWholeWhenOneNoteWasEditedSince() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        func write(_ text: String, _ path: String) throws { try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        try write("- [ ] keep\n- [ ] call\n", "Day.md")
        try write("# Kore\n", "Kore.md")
        let task = TaskItem(notePath: "Day.md", offset: 13, raw: "[ ] call", text: "call", noteTitle: "Day", noteModified: Date())
        let target = TaskMove.Target(notePath: "Kore.md", section: nil)

        try vault.undo(vault.moveTasks([task], to: target))
        XCTAssertEqual(try vault.read("Day.md"), "- [ ] keep\n- [ ] call\n")
        XCTAssertEqual(try vault.read("Kore.md"), "# Kore\n")

        let moved = try vault.moveTasks([task], to: target)
        try write("# Kore\n- [ ] call\nmore\n", "Kore.md")
        XCTAssertThrowsError(try vault.undo(moved))
        XCTAssertEqual(try vault.read("Day.md"), "- [ ] keep\n", "the task stays only where it went")
    }

    func testPasteLandsAtTheEndOfItsSection() {
        let project = "# Kore\n\n## Next\n- [ ] a\n\n## Later\n- [ ] b\n"
        XCTAssertEqual(TaskMove.sections(in: project), ["Next", "Later"])
        XCTAssertEqual(TaskMove.paste(["- [ ] c"], into: project, section: "Next"),
                       "# Kore\n\n## Next\n- [ ] a\n- [ ] c\n\n## Later\n- [ ] b\n")
        XCTAssertEqual(TaskMove.paste(["- [ ] c"], into: project, section: "Gone"),
                       "# Kore\n\n## Next\n- [ ] a\n\n## Later\n- [ ] b\n\n## Gone\n\n- [ ] c\n")
    }

    /// Several at once: each note is written once, in the order asked for, a
    /// subtask picked with its parent travels inside it, and tasks with the
    /// same words are told apart by their place.
    func testSeveralTasksMoveTogetherAndComeBackTogether() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        let day = "- [ ] call\n  - [ ] book\n- [ ] keep\n- [ ] call\n", project = "# Kore\n\n## Next\n- [ ] own\n\n## Later\n"
        try day.write(to: root.appendingPathComponent("Day.md"), atomically: true, encoding: .utf8)
        try project.write(to: root.appendingPathComponent("Kore.md"), atomically: true, encoding: .utf8)
        func task(_ path: String, _ offset: Int, _ words: String) -> TaskItem {
            TaskItem(notePath: path, offset: offset, raw: "[ ] " + words, text: words, noteTitle: "", noteModified: Date())
        }
        let own = (project as NSString).range(of: "[ ] own").location
        let last = (day as NSString).range(of: "[ ] call", options: .backwards).location
        let picked = [task("Kore.md", own, "own"), task("Day.md", last, "call"), task("Day.md", 2, "call"),
                      task("Day.md", (day as NSString).range(of: "[ ] book").location, "book")]

        let moved = try vault.moveTasks(picked, to: .init(notePath: "Kore.md", section: "Later"))
        XCTAssertEqual(try vault.read("Day.md"), "- [ ] keep\n")
        XCTAssertEqual(try vault.read("Kore.md"), "# Kore\n\n## Next\n\n## Later\n- [ ] own\n- [ ] call\n- [ ] call\n  - [ ] book\n")
        XCTAssertEqual(moved.map(\.path), ["Kore.md", "Day.md"])
        try vault.undo(moved)
        XCTAssertEqual(try vault.read("Day.md"), day)
        XCTAssertEqual(try vault.read("Kore.md"), project)
    }
}
