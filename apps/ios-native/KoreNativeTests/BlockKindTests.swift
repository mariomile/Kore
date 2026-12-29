import XCTest
@testable import Kore_Native

/// Turn into on several blocks at once, for the iPhone's sheet and the Mac's
/// block menu.
final class BlockKindTests: XCTestCase {
    /// `text` with every block that starts at the margin turned into `kind`.
    private func turned(_ text: String, into kind: BlockKind) -> String {
        let note = text as NSString, fences = BlockModel.fences(in: note)
        let blocks = BlockModel.blocks(in: NSRange(location: 0, length: note.length), of: note) { line in
            BlockModel.isBlank(note.substring(with: line)) ? nil : BlockModel.block(at: line, in: note, fences: fences)
        }
        guard let edit = BlockOps.merged(BlockOps.turned(blocks, into: kind, in: note, fences: fences), in: note) else { return text }
        return note.replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testEveryBlockTakesTheKind() {
        let note = "## Trip\n\nRome first\n\n- Hotel\n  - Two nights\n"
        XCTAssertEqual(turned(note, into: .bullet), "- Trip\n\n- Rome first\n\n- Hotel\n  - Two nights\n")
        XCTAssertEqual(turned(note, into: .task), "- [ ] Trip\n\n- [ ] Rome first\n\n- [ ] Hotel\n  - Two nights\n")
        XCTAssertEqual(turned(note, into: .quote), "> Trip\n\n> Rome first\n\n> Hotel\n  - Two nights\n")
        XCTAssertEqual(turned(note, into: .code), "```\nTrip\n\nRome first\n\nHotel\nTwo nights\n```\n")
    }

    /// A table stays; code opens back into its lines, and only as text.
    func testWhatCannotBeThatKindStays() {
        let note = "One\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n```\n- x\n```\n"
        XCTAssertEqual(turned(note, into: .text), "One\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n- x\n")
        XCTAssertEqual(turned(note, into: .heading(2)), "## One\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n```\n- x\n```\n")
    }

    /// A page alone becomes code without its mark; among others it stays a page.
    func testAPageTurnsIntoCodeAlone() {
        let page = "- Trip ^page-ab12cd\n  - Hotel\n"
        XCTAssertEqual(turned(page, into: .code), "```\nTrip\nHotel\n```\n")
        XCTAssertEqual(turned("Before\n\n" + page, into: .code), "```\nBefore\n```\n\n" + page)
    }
}
