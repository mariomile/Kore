import XCTest
@testable import Kore_Native

/// 0.3.20 editor parity: the caret memory, the tag-membership paragraph.
@MainActor
final class EditorParityTests: XCTestCase {
    func testCaretMemoryKeepsTheLastCapNotes() {
        for i in 0..<(CaretMemory.cap + 5) { CaretMemory.remember(NSRange(location: i, length: 0), for: "parity/\(i).md") }
        XCTAssertNil(CaretMemory.saved("parity/0.md"))
        XCTAssertEqual(CaretMemory.saved("parity/\(CaretMemory.cap + 4).md"), NSRange(location: CaretMemory.cap + 4, length: 0))
    }

    func testCaretClampsToAShorterNote() {
        XCTAssertEqual(CaretMemory.clamped(NSRange(location: 50, length: 4), to: "ten units."), NSRange(location: 10, length: 0))
        XCTAssertEqual(CaretMemory.clamped(NSRange(location: 8, length: 4), to: "ten units."), NSRange(location: 8, length: 2))
        XCTAssertEqual(CaretMemory.clamped(NSRange(location: 3, length: 0), to: "ab\u{1F600}"), NSRange(location: 2, length: 0), "never inside an emoji")
    }

    func testTitleEndIsBeforeTheNewline() {
        let text = "# Title\nbody" as NSString
        XCTAssertEqual(CaretMemory.titleEnd(of: NSRange(location: 0, length: 8), in: text), 7)
    }

    func testTagOnlyParagraphs() {
        XCTAssertTrue(MarkdownStyler.isTagOnly("#a #b/c\n#d"))
        XCTAssertFalse(MarkdownStyler.isTagOnly("see #a later"))
        XCTAssertFalse(MarkdownStyler.isTagOnly("# heading"))
        XCTAssertFalse(MarkdownStyler.isTagOnly(""))
    }

    private func candidates(_ text: String) -> [String] {
        let styler = MarkdownStyler()
        let storage = NSTextStorage(string: text)
        styler.restyleAll(storage)
        let ns = text as NSString
        return styler.membershipParagraphs(ns).map { ns.substring(with: $0).trimmingCharacters(in: .newlines) }
    }

    func testMembershipSitsUnderTheTitleOrAtTheEnd() {
        XCTAssertEqual(candidates("# T\n\n#a #b\n\nbody\n\n#c\n"), ["#a #b", "#c"])
        XCTAssertEqual(candidates("#a\n\nbody"), ["#a"])
        XCTAssertEqual(candidates("# T\n\n#a"), ["#a"])
        XCTAssertEqual(candidates("# T\n\n#a\n#b\n\nbody\n#c\n"), ["#a\n#b"])
        XCTAssertEqual(candidates("# T\n\n#a\nwords\n"), [])
        XCTAssertEqual(candidates("# T\n" + String(repeating: "line\n", count: 5000) + "#z\n"), [])
    }
}

@MainActor
final class EditorParity2Tests: XCTestCase {
    func testTagLineBecomesANoteTitleAndALink() {
        let a = TagLineConversion.convert(line: "- [ ] Lunch with Sam #meeting", tag: "meeting")
        XCTAssertEqual(a.title, "Lunch with Sam")
        XCTAssertEqual(a.replacement, "- [ ] [[Lunch with Sam]] #meeting")
        XCTAssertEqual(TagLineConversion.convert(line: "#Meeting", tag: "meeting").title, "Untitled")
        XCTAssertEqual(TagLineConversion.convert(line: "see [[Sam|Samuel]] #x and #y", tag: "x").title, "see Samuel and #y")
    }

    func testCrumbsListTheSectionsAndItemsAbove() {
        let text = "# Note\n\n## Plan\n- a\n  - b\n    - c\n" as NSString
        let start = text.range(of: "    - c").location
        let crumbs = BlockZoomPath.crumbs(in: text, above: start, titleLine: NSRange(location: 0, length: 7))
        XCTAssertEqual(crumbs.map(\.label), ["Note", "Plan", "a", "b"])
        XCTAssertNil(crumbs[0].range)
    }

    func testZoomRangeOfAnItemTakesItsChildren() {
        let text = "- a\n  - b\n- c\n" as NSString
        XCTAssertEqual(BlockZoomPath.zoomRange(in: text, at: 0), NSRange(location: 0, length: 10))
    }

    func testTitleRenameFollowsTheVaultsRule() {
        XCTAssertEqual(TitleRename.title(of: "---\na: 1\n---\n# My idea\nbody"), "My idea")
        XCTAssertNil(TitleRename.title(of: "body\n# no"))
        XCTAssertEqual(TitleRename.stem(for: "My Idea", currentStem: "Untitled", byFileName: false, taken: { _ in false }), "my-idea")
        XCTAssertEqual(TitleRename.stem(for: "My Idea", currentStem: "Untitled", byFileName: true, taken: { _ in false }), "My Idea")
        XCTAssertNil(TitleRename.stem(for: "My Idea", currentStem: "my-idea", byFileName: false, taken: { _ in false }))
        XCTAssertEqual(TitleRename.stem(for: "My Idea", currentStem: "x", byFileName: false, taken: { $0 == "my-idea" }), "my-idea-2")
    }
}
