import AppKit
import XCTest
@testable import Kore_Native

/// A bullet folds shut like Tauri's (Meowdown's flat lists): the file marks it
/// `+ ` and the lines nested under it stay in the file, out of sight.
@MainActor final class BulletFoldTests: XCTestCase {
    static let note = """
    - Parent
      - Child one

      - Child two
    - Sibling
    """ as NSString

    private func line(_ prefix: String, _ text: NSString = note) -> NSRange {
        let at = text.range(of: prefix)
        return text.lineRange(for: NSRange(location: at.location, length: 0))
    }

    func testFoldWritesPlusAndOpenWritesDash() throws {
        let fold = try XCTUnwrap(MacMarkdownStyler.bulletFoldEdit(line("- Parent"), Self.note, open: nil))
        XCTAssertEqual(fold.range, NSRange(location: 0, length: 1))
        XCTAssertEqual(fold.marker, "+")
        let shut = Self.note.replacingCharacters(in: fold.range, with: "+") as NSString
        let open = try XCTUnwrap(MacMarkdownStyler.bulletFoldEdit(line("+ Parent", shut), shut, open: nil))
        XCTAssertEqual(open.marker, "-")
        XCTAssertNil(MacMarkdownStyler.bulletFoldEdit(line("+ Parent", shut), shut, open: false), "already shut")
    }

    func testOnlyBulletsWithNestedLinesFold() {
        XCTAssertNil(MacMarkdownStyler.bulletFoldEdit(line("- Sibling"), Self.note, open: nil), "nothing under it")
        let tasks = "- [ ] Task\n  - Under it\n" as NSString
        XCTAssertNil(MacMarkdownStyler.bulletFoldEdit(line("- [ ] Task", tasks), tasks, open: nil), "tasks keep their box")
    }

    func testFoldedBulletHidesItsNestedLinesOnly() {
        let shut = Self.note.replacingCharacters(in: NSRange(location: 0, length: 1), with: "+") as NSString
        let ranges = MacMarkdownStyler.bulletFoldRanges(shut, fences: [])
        XCTAssertEqual(ranges.count, 1)
        let hidden = shut.substring(with: ranges[0])
        XCTAssertTrue(hidden.contains("Child one") && hidden.contains("Child two"), hidden)
        XCTAssertFalse(hidden.contains("Sibling"), hidden)
    }

    func testIndentedFoldedBulletAndCode() {
        let text = "- Top\n  + Mid\n    - Deep\n- Next\n```\n+ not a list\n  x\n```\n" as NSString
        let ranges = MacMarkdownStyler.bulletFoldRanges(text, fences: BlockModel.fences(in: text))
        XCTAssertEqual(ranges.map { text.substring(with: $0) }, ["    - Deep\n"])
    }
}
