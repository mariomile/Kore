import AppKit
import XCTest
@testable import Kore_Native

/// Writing inside an open page (or any zoomed list item): whatever is typed,
/// pasted or joined stays under the page's line in the file, and the page
/// keeps its `^page-…` id. Losing either would take words out of the page.
final class ZoomedItemTests: XCTestCase {
    private func open(_ note: String, _ line: String) throws -> (ZoomedItem, NSString) {
        let text = note as NSString
        let zoom = BlockModel.zoomRange(in: text, at: text.range(of: line).location)
        return (try XCTUnwrap(ZoomedItem(zoom, in: text)), text)
    }

    private func apply(_ edit: ZoomedItem.Edit, _ text: NSString) -> String {
        let out = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        return out.replacingCharacters(in: NSRange(location: edit.caret, length: 0), with: "|")
    }

    func testReturnAtTheEndOfAPageTitleStartsItsFirstBullet() throws {
        let (page, text) = try open("- Trip ^page-ab12cd\n- Next\n", "- Trip")
        // The caret stands before the hidden id, or past it (the session steps over it).
        for at in [6, 19] {
            let edit = try XCTUnwrap(page.split(NSRange(location: at, length: 0), in: text))
            XCTAssertEqual(apply(edit, text), "- Trip ^page-ab12cd\n  - |\n- Next\n")
        }
    }

    func testReturnInTheMiddleOfATitleKeepsTheIdOnTheTitle() throws {
        let (page, text) = try open("- Trip plan ^page-ab12cd\n\t- Old\n", "- Trip")
        let edit = try XCTUnwrap(page.split(NSRange(location: 6, length: 0), in: text))
        XCTAssertEqual(apply(edit, text), "- Trip ^page-ab12cd\n\t- |plan\n\t- Old\n")
    }

    func testReturnInAnEmptyPageAndInAZoomedTask() throws {
        let (page, empty) = try open("- ^page-ab12cd\n", "- ^page")
        XCTAssertEqual(apply(try XCTUnwrap(page.split(NSRange(location: 2, length: 0), in: empty)), empty), "- ^page-ab12cd\n  - |\n")
        let (task, text) = try open("- [ ] Ship", "- [ ]")
        XCTAssertEqual(apply(try XCTUnwrap(task.split(NSRange(location: 10, length: 0), in: text)), text), "- [ ] Ship\n  - |")
    }

    func testReturnUnderTheTitleIsNotTheTitles() throws {
        let (page, text) = try open("- Trip ^page-ab12cd\n  - One\n", "- Trip")
        XCTAssertNil(page.split(NSRange(location: 27, length: 0), in: text))
    }

    func testAZoomedSectionIsNoItem() {
        let text = "## Plan\nwords\n" as NSString
        XCTAssertNil(ZoomedItem(BlockModel.zoomRange(in: text, at: 0), in: text))
        XCTAssertNil(ZoomedItem(nil, in: text))
    }

    func testTheWhitespaceThatNestsALineIsItsLead() throws {
        let (page, text) = try open("  - Trip ^page-ab12cd\n    - One\n      - Two\n    ## Head\n", "- Trip")
        let lead = { (line: String) in page.lead(of: text.lineRange(for: text.range(of: line)), in: text) }
        XCTAssertEqual(lead("- Trip"), 0)
        XCTAssertEqual(lead("- One"), 4)
        XCTAssertEqual(lead("- Two"), 4, "its own two spaces nest it inside the page")
        XCTAssertEqual(lead("## Head"), 4)
    }

    private func settled(_ note: String, _ line: String, zoom length: Int? = nil) throws -> String {
        let text = note as NSString
        let zoom = NSRange(location: text.range(of: line).location, length: length ?? text.length - text.range(of: line).location)
        let page = try XCTUnwrap(ZoomedItem(text.lineRange(for: zoom).union(zoom), in: text))
        var out = text
        for edit in page.strays(in: text, fences: BlockModel.fences(in: text)).reversed() {
            out = out.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        }
        return out as String
    }

    func testLinesWrittenAtTheMarginGoBackUnderThePage() throws {
        XCTAssertEqual(try settled("- Trip ^page-ab12cd\n  - One\n## Hotels\nwords\n", "- Trip"),
                       "- Trip ^page-ab12cd\n  - One\n  ## Hotels\n  words\n")
        XCTAssertEqual(try settled("- Trip ^page-ab12cd\n```swift\nlet a = 1\n  let b = 2\n```\n", "- Trip"),
                       "- Trip ^page-ab12cd\n  ```swift\n  let a = 1\n    let b = 2\n  ```\n", "code keeps its own indents")
        XCTAssertEqual(try settled("- Trip ^page-ab12cd\n  - One\n\n  words\n", "- Trip"),
                       "- Trip ^page-ab12cd\n  - One\n\n  words\n", "in place already")
    }

    func testATitleTypedIntoAnEmptyPageKeepsItsId() throws {
        XCTAssertEqual(try settled("- T^page-ab12cd\n", "- T"), "- T ^page-ab12cd\n")
    }

    private func joined(_ note: String, _ line: String, lead: Int, code: Bool = false) -> String? {
        let text = note as NSString
        return ZoomedItem.joined(text.lineRange(for: text.range(of: line)), lead: lead, code: code, in: text).map { apply($0, text) }
    }

    func testJoiningALineIntoATitleKeepsThePageAPage() {
        XCTAssertEqual(joined("- Trip ^page-ab12cd\n  plan\n  - One\n", "  plan", lead: 2), "- Trip|plan ^page-ab12cd\n  - One\n")
        XCTAssertEqual(joined("- ^page-ab12cd\n  Trip\n", "  Trip", lead: 2), "- |Trip ^page-ab12cd\n")
        XCTAssertEqual(joined("- Trip ^page-ab12cd\n  plan ^x1y2z3\n", "  plan", lead: 2), "- Trip|plan ^page-ab12cd\n")
    }

    func testJoiningOtherLinesTakesTheirLeadAway() {
        XCTAssertEqual(joined("- Trip\n  one\n  two\n", "  two", lead: 2), "- Trip\n  one|two\n")
        XCTAssertEqual(joined("- Trip\n  one\n\n  two\n", "  two", lead: 2), "- Trip\n  one\n  |two\n")
        XCTAssertNil(joined("one\ntwo\n", "two", lead: 0), "the key's own delete does it")
    }

    func testAListItemJoinsWithoutItsMarker() {
        XCTAssertEqual(joined("- Trip ^page-ab12cd\n  - One\n", "  - One", lead: 2), "- Trip|One ^page-ab12cd\n")
        XCTAssertEqual(joined("- Trip\n  - One\n  - [ ] Two\n", "  - [ ] Two", lead: 2), "- Trip\n  - One|Two\n")
    }

    func testReplacingTheWholeItemKeepsIt() throws {
        let note = "- Trip ^page-ab12cd\n  - One\n\nAfter\n" as NSString
        let item = try XCTUnwrap(ZoomedItem(NSRange(location: 0, length: 28), in: note))
        func over(_ range: NSRange, _ typed: String) -> String? { item.replaced(range, with: typed, in: note).map { apply($0, note) } }
        XCTAssertEqual(over(NSRange(location: 0, length: 28), ""), "- |^page-ab12cd\n\nAfter\n", "⌘A, Delete")
        XCTAssertEqual(over(NSRange(location: 0, length: 27), "New"), "- New| ^page-ab12cd\n\nAfter\n")
        XCTAssertEqual(over(NSRange(location: 0, length: 28), "New\n- a\n"), "- New ^page-ab12cd\n- a|\n\nAfter\n")
        XCTAssertNil(over(NSRange(location: 2, length: 4), ""), "words of the title")
    }

    func testCodeLinesJoinAsTheyAreWritten() {
        XCTAssertEqual(joined("- Trip\n  ```\n  a:\n  - b\n  ```\n", "  - b", lead: 2, code: true), "- Trip\n  ```\n  a:|- b\n  ```\n")
        XCTAssertNil(joined("```\na:\n- b\n```\n", "- b", lead: 0, code: true), "the key's own delete does it")
    }

    func testLinesPastedIntoATitleLeaveItsIdThere() throws {
        let text = "- Trip plan ^page-ab12cd\n  - One\n" as NSString
        let edit = try XCTUnwrap(ZoomedItem.pasted("A\n  B", over: NSRange(location: 7, length: 0), in: text))
        XCTAssertEqual(apply(edit, text), "- Trip A ^page-ab12cd\n  B|plan\n  - One\n")
        XCTAssertNil(ZoomedItem.pasted("A", over: NSRange(location: 7, length: 0), in: text), "one line")
        XCTAssertNil(ZoomedItem.pasted("A\nB", over: NSRange(location: 31, length: 0), in: text), "a line with no id")
    }

    func testTheCaretStopsBeforeAnIdAndAfterTheMarker() {
        XCTAssertEqual(BlockIds.tail(of: "- Trip ^page-ab12cd")?.location, 6)
        XCTAssertEqual(BlockIds.tail(of: "- ^page-ab12cd")?.location, 2)
        XCTAssertNil(BlockIds.tail(of: "^ab12cd"))
    }
}
