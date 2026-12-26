import XCTest
@testable import Kore_Native

/// What a key may change of a note whose properties are not drawn.
final class KeepingPropertiesTests: XCTestCase {
    private let fields = "---\nstatus: active\n---\n"

    private func kept(_ text: String, _ range: NSRange, _ typed: String) -> (range: NSRange, typed: String)? {
        BlockModel.frontmatter(text as NSString).flatMap { BlockModel.keepingProperties(range, typed, in: text as NSString, start: NSMaxRange($0)) }
    }

    /// `text` after a key replaced `range` with `typed`, held to the text.
    private func after(_ text: String, _ range: NSRange, _ typed: String) -> String {
        let edit = kept(text, range, typed) ?? (range, typed)
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.typed)
    }

    func testADeleteStopsAtTheText() {
        let text = fields + "# Harbour plan", start = (fields as NSString).length
        XCTAssertEqual(after(text, NSRange(location: start - 1, length: 1), ""), text)
        XCTAssertEqual(after(text, NSRange(location: 4, length: 6), ""), text)
        XCTAssertEqual(after(text, NSRange(location: start - 4, length: 6), ""), fields + "Harbour plan")
        XCTAssertEqual(after(text, NSRange(location: 0, length: (text as NSString).length), "Tide"), fields + "Tide")
    }

    func testWordsTypedAboveTheTextGoAtItsStart() {
        let text = fields + "Words"
        XCTAssertEqual(after(text, NSRange(location: 3, length: 0), "x"), fields + "xWords")
        XCTAssertEqual(after(text, NSRange(location: 4, length: 6), "x"), fields + "xWords")
    }

    /// A note that opens with a divider has no properties.
    func testADividerOpensNoProperties() {
        XCTAssertNil(BlockModel.frontmatter("---\n\nWords\n```\ncode\n```\n"))
        XCTAssertEqual(BlockModel.fences(in: "---\n\nWords\n```\ncode\n```\n").count, 1)
        XCTAssertEqual(BlockModel.frontmatter("---\na: 1\n---"), NSRange(location: 0, length: 12))
    }

    func testAnEditOfTheTextIsLeftAlone() {
        let text = fields + "Words", start = (fields as NSString).length, end = (text as NSString).length
        XCTAssertNil(kept(text, NSRange(location: start, length: 5), ""))
        XCTAssertNil(kept(text, NSRange(location: end, length: 0), "x"))
        XCTAssertNil(kept("---\n\nA divider, then words.", NSRange(location: 0, length: 3), ""))
        XCTAssertNil(kept("---", NSRange(location: 3, length: 0), "x"))
    }

    func testWordsAfterAClosingFenceGoOnTheirOwnLine() {
        let text = "---\nstatus: active\n---", end = NSRange(location: (text as NSString).length, length: 0)
        XCTAssertEqual(after(text, end, "H"), text + "\nH")
        XCTAssertEqual(after(text, end, "\n"), text + "\n")
        XCTAssertEqual(after(text, NSRange(location: 0, length: end.location), "H"), text + "\nH")
    }

    /// Move up and Move down stop under the properties and the title: a line
    /// right under the closing `---` swapped with it and became a property.
    func testNoBlockTradesPlacesWithThePropertiesOrTheTitle() {
        let moved = { (text: String, word: String, up: Bool) -> String? in
            let note = text as NSString
            return BlockOps.move(at: note.range(of: word).location, up: up, in: note).map { note.replacingCharacters(in: $0.range, with: $0.replacement) }
        }
        XCTAssertNil(moved(fields + "Words\nMore\n", "Words", true))
        XCTAssertNil(moved(fields + "Words", "Words", true))
        XCTAssertNil(moved(fields + "Words\n", "status", false))
        XCTAssertNil(moved(fields + "# Harbour plan\nWords\n", "Words", true))
        XCTAssertNil(moved(fields + "# Harbour plan\nWords\n", "# Harbour", false))
        XCTAssertNil(moved("# Harbour plan\nWords\n", "Words", true))
        XCTAssertEqual(moved(fields + "Words\nMore\n", "More", true), fields + "More\nWords\n")
        XCTAssertEqual(moved(fields + "# Harbour plan\nWords\nMore\n", "More", true), fields + "# Harbour plan\nMore\nWords\n")
        XCTAssertEqual(moved("## Morning\nWords\n", "Words", true), "Words\n## Morning\n")
    }
}
