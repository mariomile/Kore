import XCTest
@testable import Kore_Native

/// Kore's own tools, called by a CLI, read as the chat's own steps.
final class KoreToolsTests: XCTestCase {
    private func step(_ tool: String, _ input: [String: Any] = [:]) -> ToolActivity? {
        KoreTools.step(tool, input: input) { $0 == "Notes/Atlas.md" || $0 == "Atlas" ? "Notes/Atlas.md" : nil }
    }

    func testAReadNoteIsSaidByItsNameAndGetsItsCard() throws {
        let read = try XCTUnwrap(step("mcp__kore__read_note", ["note": "Notes/Atlas.md"]))
        XCTAssertEqual(read.summary, "Read Atlas")
        XCTAssertEqual(AnswerNote.opened(in: [read]), ["Notes/Atlas.md"])
        let many = try XCTUnwrap(step("mcp__kore__read_notes", ["notes": ["Notes/Atlas.md", "A title"]]))
        XCTAssertEqual(many.summary, "Read 2 notes")
        XCTAssertEqual(many.paths, ["Notes/Atlas.md"], "a title is no path: its card would say the note is gone")
    }

    func testAChangeCountsOnItsNote() throws {
        let edit = try XCTUnwrap(step("mcp__kore_cloud__edit_note", ["note": "Atlas", "oldText": "a", "newText": "b"]))
        XCTAssertEqual(ActivityRuns.changed([edit]).map(\.path), ["Notes/Atlas.md"])
        XCTAssertEqual(step("mcp__kore__capture", ["text": "Call Ada"])?.tool, "add_to_today")
        XCTAssertEqual(step("mcp__kore__capture", ["text": "Call Ada", "to": "Atlas"])?.summary, "Added to Atlas")
    }

    /// Every tool the `kore` CLI has, but the ones for its own upkeep.
    func testEveryToolHasWordsBeforeAndAfter() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../cli/src/mcp/tools.rs").standardized
        let names = try String(contentsOf: source, encoding: .utf8).matches(of: #/^            name: "(\w+)"/#.anchorsMatchLineEndings()).map { String($0.1) }
        XCTAssertGreaterThan(names.count, 30)
        for name in names {
            let step = try XCTUnwrap(step("mcp__kore__\(name)"), name)
            XCTAssertFalse(step.summary.hasPrefix("Used"), name)
            XCTAssertTrue(ActivityRuns.tools.contains(step.tool), "\(name) is told as \(step.tool)")
        }
    }

    func testSomebodyElsesToolIsNotKores() {
        XCTAssertNil(step("mcp__linear__list_issues"))
        XCTAssertNil(step("Read"))
    }
}
