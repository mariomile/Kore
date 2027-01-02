import XCTest
@testable import Kore_Native

/// Blocks taken out of their note, as Delete, a move to another note or a drag asks.
final class BlockRemovalTests: XCTestCase {
    /// `text` without the lines of `words`, and what is selected then of `selected`.
    private func taking(_ words: String..., from text: String, selected: String) throws -> (text: String, selected: NSRange) {
        let note = text as NSString
        let removal = try XCTUnwrap(BlockRemoval(words.map { note.lineRange(for: note.range(of: $0)) }, in: note))
        let left = [removal.edits, removal.numbers].reduce(note) { text, edits in
            edits.reversed().reduce(text) { $0.replacingCharacters(in: $1.range, with: $1.replacement) as NSString }
        }
        return (left as String, removal.place(note.range(of: selected)))
    }

    func testEachListLeftCountsFromTheNumberItHad() throws {
        XCTAssertEqual(try taking("a", from: "3. a\n4. b\n", selected: "b").text, "3. b\n")
        XCTAssertEqual(try taking("a", "6. d", from: "1. a\n2. b\n\nWords\n\n5. c\n6. d\n7. e\n", selected: "e").text, "1. b\n\nWords\n\n5. c\n6. e\n")
        // The list under what went is not the one it was in.
        XCTAssertEqual(try taking("a", "Words", from: "1. a\n\nWords\n\n7. c\n", selected: "c").text, "7. c\n")
    }

    /// Words selected stay selected, also past a number that has a digit less;
    /// those that went leave the caret at what took their place.
    func testTheSelectionStaysWithItsWords() throws {
        let list = (1...10).map { "\($0). item\($0)\n" }.joined() + "\nEnd\n"
        let after = try taking("item3", from: list, selected: "End")
        XCTAssertEqual((after.text as NSString).substring(with: after.selected), "End")
        let gone = try taking("item3", from: list, selected: "item3")
        XCTAssertEqual(gone.selected, NSRange(location: (gone.text as NSString).range(of: "3. item4").location, length: 0))
    }

    func testNothingToTakeIsNoRemoval() {
        XCTAssertNil(BlockRemoval([], in: "a\n"))
    }
}
