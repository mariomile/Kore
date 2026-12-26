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
        let ranges = MacMarkdownStyler.bulletFolds(in: shut, fences: []).map(\.body)
        XCTAssertEqual(ranges.count, 1)
        let hidden = shut.substring(with: ranges[0])
        XCTAssertTrue(hidden.contains("Child one") && hidden.contains("Child two"), hidden)
        XCTAssertFalse(hidden.contains("Sibling"), hidden)
    }

    func testIndentedFoldedBulletAndCode() {
        let text = "- Top\n  + Mid\n    - Deep\n- Next\n```\n+ not a list\n  x\n```\n" as NSString
        let ranges = MacMarkdownStyler.bulletFolds(in: text, fences: BlockModel.fences(in: text)).map(\.body)
        XCTAssertEqual(ranges.map { text.substring(with: $0) }, ["    - Deep\n"])
    }

    private func hidden(_ storage: NSTextStorage, _ prefix: String) -> Bool {
        let at = (storage.string as NSString).range(of: prefix).location
        let style = storage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
        return (style?.maximumLineHeight ?? 0) > 0 && (style?.maximumLineHeight ?? 0) < 1
    }

    /// Mario's video (2026-12-20): the marker turned `+` with the caret on
    /// the bullet's own line, and the lines under it stayed drawn.
    func testTheMarkerTurningHidesAndShowsTheLinesUnderIt() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage(string: Self.note as String)
        storage.delegate = styler
        styler.restyleAll(storage)
        XCTAssertFalse(hidden(storage, "Child one"))
        storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "+")
        XCTAssertTrue(hidden(storage, "Child one"), "folded: hidden")
        XCTAssertTrue(hidden(storage, "Child two"), "folded: hidden past the blank line")
        XCTAssertFalse(hidden(storage, "Sibling"))
        storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "-")
        XCTAssertFalse(hidden(storage, "Child one"), "opened: back")
        XCTAssertFalse(hidden(storage, "Child two"), "opened: back")
    }

    /// Zoomed into a folded bullet, the page is that bullet: its lines show.
    func testZoomIntoAFoldedBulletShowsItsLines() {
        let styler = MacMarkdownStyler()
        let shut = Self.note.replacingCharacters(in: NSRange(location: 0, length: 1), with: "+")
        let storage = NSTextStorage(string: shut)
        storage.delegate = styler
        styler.restyleAll(storage)
        XCTAssertTrue(hidden(storage, "Child one"))
        let text = storage.string as NSString
        let block = BlockModel.block(at: text.lineRange(for: NSRange(location: 0, length: 0)), in: text, fences: [])
        styler.setZoom(block, in: storage)
        XCTAssertFalse(hidden(storage, "Child one"), "zoomed in, the folded lines show")
        XCTAssertTrue(hidden(storage, "Sibling"), "outside the zoom")
        styler.setZoom(nil, in: storage)
        XCTAssertTrue(hidden(storage, "Child one"), "zoomed out, folded again")
    }

    /// Zoomed into a line inside a folded bullet, the page is not blank.
    func testZoomInsideAFoldedBulletShowsTheBlock() {
        let styler = MacMarkdownStyler()
        let storage = NSTextStorage(string: Self.note.replacingCharacters(in: NSRange(location: 0, length: 1), with: "+"))
        storage.delegate = styler
        styler.restyleAll(storage)
        let text = storage.string as NSString
        styler.setZoom(text.lineRange(for: text.range(of: "Child one")), in: storage)
        XCTAssertFalse(hidden(storage, "Child one"), "its words show, the bullet around it folded or not")
        XCTAssertTrue(hidden(storage, "Sibling"), "outside the zoom")
    }
}
