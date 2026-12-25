import XCTest
@testable import Kore_Native

/// Which blocks a selection of words goes over. `[` and `]` mark the words.
final class ReachedBlocksTests: XCTestCase {
    /// The blocks reached, each as its first line; nil when the words stay words.
    private func reached(_ marked: String, page: String? = nil) -> [String]? {
        let from = (marked as NSString).range(of: "[").location
        let rest = (marked as NSString).replacingCharacters(in: NSRange(location: from, length: 1), with: "") as NSString
        let to = rest.range(of: "]").location
        let text = rest.replacingCharacters(in: NSRange(location: to, length: 1), with: "") as NSString
        let zoomed = page.map { BlockModel.block(at: text.lineRange(for: text.range(of: $0)), in: text) }
        return BlockModel.reached(by: NSRange(location: from, length: to - from), in: text, page: zoomed)?.map {
            text.substring(with: text.lineRange(for: NSRange(location: $0.location, length: 0))).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func testWordsInOneBlockStayWords() {
        XCTAssertNil(reached("One [two] three\nFour"))
        XCTAssertNil(reached("[One two three\n]Four"), "a whole line and its end")
        XCTAssertNil(reached("[One\n\n]Four"), "the blank line after it is nobody's")
        XCTAssertNil(reached("```\none [two\nthree] four\n```\nFive"), "code is one block")
        XCTAssertNil(reached("| a | b |\n| - | - |\n| o[ne | t]wo |\n\nFive"), "so is a table")
    }

    func testWordsPastTheirBlockAreTheBlocksTheyReach() {
        XCTAssertEqual(reached("One [two\nTh]ree\nFour"), ["One two", "Three"])
        XCTAssertEqual(reached("- on[e\n\n- two\n- th]ree\n- four"), ["- one", "- two", "- three"])
        XCTAssertEqual(reached("Be[fore\n```\nco]de\n```\nafter"), ["Before", "```"])
    }

    func testAnItemCarriesTheOnesUnderIt() {
        XCTAssertEqual(reached("- pa[rent\n  - chi]ld\n- next"), ["- parent"])
        XCTAssertEqual(reached("- parent\n  - ch[ild\n- ne]xt"), ["- child", "- next"])
    }

    func testTheTitleAndThePropertiesAreNoBlocks() {
        XCTAssertEqual(reached("[---\ntags: a\n---\n# Title\n\nOne\nTwo]"), ["One", "Two"])
        XCTAssertNil(reached("[# Title\n\nOne]"), "one block is left")
    }

    func testAZoomedPageGivesOnlyItsOwnBlocks() {
        XCTAssertEqual(reached("[- before\n- page\n  - one\n  - two\n- after]", page: "- page"), ["- one", "- two"])
    }

    func testALineOutOfSightIsNoBlock() {
        let text = "One\n%%aside%%\nTwo" as NSString
        let aside = text.lineRange(for: text.range(of: "aside"))
        let blocks = BlockModel.reached(by: NSRange(location: 0, length: text.length), in: text) { $0 == aside }
        XCTAssertEqual(blocks?.map { text.substring(with: $0) }, ["One\n", "Two"])
    }
}
