import Foundation
import XCTest
@testable import Kore_Native

/// Where the lines of a list stand on the page: one table for both apps, on
/// the real, laid out editor. A row of a note is written `start words|line`,
/// in steps from the page's edge: where its mark starts, and its words. A
/// line with no mark has one place; `·` is not looked at.
@MainActor
struct ListLook {
    static let notes = [
        """
        0 1|- Bread
        1 2|  1. Flour
        2|     Sifted twice
        ·|
        2|     Kept dry
        1 2|  2. Water
        2 3|     - [ ] Warm
        3 4|       - Not hot
        0 1|- Soup
        ·|
        1|  Words of its own
        ·|
        0|After it
        """,
        "0 1|- a\n1 2|\t- b\n2 3|\t\t1. c\n·|\n3|\t\t\td\n1|\te",
        "0 1|1. a\n1 2|   - b\n1|   c\n0 1|2. d",
        "0 1|- [ ] a\n1 2|    - b\n1|    c",
        "0 1|- a\n·|  ```\n1|  let words = 1\n·|  ```\n1|  after",
        // It ends in plain words: the caret can be left there, and a title's line shows its hashes to it.
        "0 1|- item\n·|\n1|  ## Inside\n·|\n1|  under it\n·|\n0 1|- ## Plan\n·|\n1|  held\n·|\n0|## After\n·|\n0|its words",
        "0|Steps\n·|\n0 1|1. ## First\n·|\n1|   its words",
        "0 1|1) a\n1 2|   - b\n1 2|   - c\n0 1|2) d",
        "0 1|1. [ ] call\n0 1|2. b",
        "0 1|-   a\n0 1|-\tb\n0 1|- [ ]  c\n·|-\n0 1|- d",
        "0 1|1.  a\n0 1|2.\tb\n1 2|\t1)\tc",
    ]

    /// From a mark to its words: 26 points on the iPhone, 31 on the Mac.
    let step: CGFloat
    /// How far in its panel code is.
    let codeInset: CGFloat
    /// From the page's edge to the left of the letter at a place in the note.
    let letter: (_ at: Int) throws -> CGFloat
    /// From the page's edge to the left of the dot or box on the line there.
    let mark: (_ line: NSRange) -> CGFloat?

    /// `note` as the editor opens it.
    static func text(_ note: String) -> String { rows(note).map(\.line).joined(separator: "\n") }

    private static func rows(_ note: String) -> [(places: [CGFloat], line: String)] {
        note.components(separatedBy: "\n").map { row in
            let parts = row.components(separatedBy: "|")
            return (parts[0].split(separator: " ").compactMap { Double($0).map { CGFloat($0) } }, parts[1])
        }
    }

    /// Every line of `note`, open in `text`, stands where its row says.
    func check(_ note: String, in text: NSString, file: StaticString = #filePath, line caller: UInt = #line) throws {
        let code = BlockModel.fences(in: text)
        var location = 0
        for (places, words) in Self.rows(note) {
            let line = NSRange(location: location, length: (words as NSString).length)
            location = NSMaxRange(line) + 1
            guard let last = places.last else { continue }
            let marks = NoteLine.onPage(line, in: text), first = line.location + words.prefix { $0 == " " || $0 == "\t" }.utf16.count
            let inset = code.contains { NSLocationInRange(line.location, $0) } ? codeInset : 0
            // A title's words come after its hashes, which take no room.
            let shown = marks.heading.map(NSMaxRange) ?? max(first, marks.words)
            XCTAssertEqual(try letter(shown), last * step + inset, accuracy: 1, "the words of \(words.debugDescription)", file: file, line: caller)
            guard places.count == 2 else { continue }
            let start = places[0] * step
            switch marks.item?.kind {
            case .number: XCTAssertEqual(try letter(first), start, accuracy: 1, "the number of \(words.debugDescription)", file: file, line: caller)
            // A dot is a hair in, where a round thing looks flush with letters.
            case .bullet: XCTAssertEqual(try XCTUnwrap(mark(line), words), start + 3, accuracy: 0.5, "the dot of \(words.debugDescription)", file: file, line: caller)
            default: XCTAssertEqual(try XCTUnwrap(mark(line), words), start, accuracy: 0.5, "the box of \(words.debugDescription)", file: file, line: caller)
            }
        }
    }
}
