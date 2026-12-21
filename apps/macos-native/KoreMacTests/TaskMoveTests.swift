import XCTest
@testable import Kore_Native

/// Move to… (core task-move.ts): the task travels with its subtasks, lands
/// at the end of a section, and a lost section comes back as a heading.
final class TaskMoveTests: XCTestCase {
    func testCutTakesTheNestedItemsAndDedents() {
        let note = "# Day\n- [ ] keep\n  - [ ] call Andrea\n    - [ ] book room\n- [ ] after\n"
        let offset = (note as NSString).range(of: "[ ] call").location
        let cut = TaskMove.cut(note, at: offset)
        XCTAssertEqual(cut.lines, ["- [ ] call Andrea", "  - [ ] book room"])
        XCTAssertEqual(cut.source, "# Day\n- [ ] keep\n- [ ] after\n")
    }

    func testPasteLandsAtTheEndOfItsSection() {
        let project = "# Kore\n\n## Next\n- [ ] a\n\n## Later\n- [ ] b\n"
        XCTAssertEqual(TaskMove.sections(in: project), ["Next", "Later"])
        XCTAssertEqual(TaskMove.paste(["- [ ] c"], into: project, section: "Next"),
                       "# Kore\n\n## Next\n- [ ] a\n- [ ] c\n\n## Later\n- [ ] b\n")
        XCTAssertEqual(TaskMove.paste(["- [ ] c"], into: project, section: "Gone"),
                       "# Kore\n\n## Next\n- [ ] a\n\n## Later\n- [ ] b\n\n## Gone\n\n- [ ] c\n")
    }
}
