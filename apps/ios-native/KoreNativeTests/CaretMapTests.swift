import XCTest
@testable import Kore_Native

/// Where an arrow leaves the caret, line by line: `‸` is where it comes from,
/// `⟦ ⟧` a selection, `^` where the key alone would put it.
final class CaretMapTests: XCTestCase {
    private func map(_ text: NSString, shown: NSRange? = nil, fold: NSRange? = nil) -> CaretMap {
        let fences = BlockModel.fences(in: text)
        return CaretMap(text: text, fences: fences, shown: shown ?? NSRange(location: 0, length: text.length),
                        thing: { line in fences.contains { NSLocationInRange(line.location, $0) } ? nil : .drawn(line, in: text) },
                        fold: { place in fold.flatMap { NSLocationInRange(place, $0) ? $0 : nil } })
    }

    /// The stops from the note's first line down, then from its last one up.
    private func stops(_ note: String, forward: Bool, shown: NSRange? = nil, fold: NSRange? = nil) -> [String] {
        let text = note as NSString, map = map(text, shown: shown, fold: fold), whole = shown ?? NSRange(location: 0, length: text.length)
        var at = NSRange(location: forward ? whole.location : NSMaxRange(whole), length: 0), found: [String] = []
        while let stop = map.stop(beyond: at, forward: forward), found.count < 20 {
            found.append(stop.isThing ? "⟦\(text.substring(with: stop.range))⟧" : text.substring(with: stop.range))
            at = stop.range
        }
        return found
    }

    func testBreaksAndClosingMarksArePassed() {
        let note = "one\n\n- two\n- three\n\n```\ncode\n```\n\n| a | b |\n| - | - |\n| c | d |\n\nlast\n"
        XCTAssertEqual(stops(note, forward: true), ["- two", "- three", "```", "code", "| a | b |", "| c | d |", "last", ""])
        XCTAssertEqual(stops(note, forward: false), ["last", "| c | d |", "| a | b |", "code", "```", "- three", "- two", "one"])
    }

    func testAnEmptyLineOfItsOwnIsAPlace() {
        XCTAssertEqual(stops("one\n\n\n\ntwo", forward: true), ["", "", "two"])
    }

    func testThingsAreTakenWhole() {
        let note = "one\n\n---\n\n![[a.png]] ![](b.png)\n\nhttps://example.com/a\n\ntwo"
        XCTAssertEqual(stops(note, forward: true), ["⟦---⟧", "⟦![[a.png]]⟧", "⟦https://example.com/a⟧", "two"])
        XCTAssertEqual(stops(note, forward: false), ["⟦https://example.com/a⟧", "⟦![](b.png)⟧", "⟦---⟧", "one"])
    }

    func testPicturesOnOneLineAreTakenOneByOne() {
        let note = "one\n\n![[a.png]] ![](b.png)\n\ntwo"
        XCTAssertEqual(landing(note, from: "![[a.png]]", at: "![[", forward: true), "⟦![](b.png)⟧")
        XCTAssertEqual(landing(note, from: "![](b.png)", at: "![[", forward: false), "⟦![[a.png]]⟧")
        XCTAssertEqual(landing(note, from: "![](b.png)", at: "two", forward: true), "two")
    }

    func testAPostIsPassedOver() {
        let note = "one\n\npost a\n\npost b\n\ntwo" as NSString
        func closed(_ note: NSString) -> CaretMap {
            CaretMap(text: note, fences: [], shown: NSRange(location: 0, length: note.length), thing: { line in
                note.substring(with: line).hasPrefix("post") ? .closed(ImageAtoms.content(of: line, in: note)) : nil
            })
        }
        let map = closed(note), first = note.range(of: "post a"), second = note.range(of: "post b")
        let between = CaretMap.Stop(range: NSRange(location: NSMaxRange(first) + 1, length: 0), isThing: false)
        XCTAssertEqual(map.stop(at: first.location, from: NSRange(location: 3, length: 0), forward: true), between, "the one place to write between two posts")
        XCTAssertNil(map.stop(at: between.range.location, from: NSRange(), forward: true))
        XCTAssertEqual(map.stop(beyond: between.range, forward: true)?.range, note.range(of: "two"))
        XCTAssertEqual(map.stop(pressedAt: NSMaxRange(second) + 1)?.range, note.range(of: "two"), "a press under a post goes to the words under it")
        XCTAssertEqual(map.stop(pressedAt: first.location - 1)?.range, note.range(of: "one"))
        XCTAssertEqual(map.stop(pressedAt: second.location), .init(range: second, isThing: true), "a press on a post selects it")
        let last = closed("one\n\npost a")
        XCTAssertEqual(last.stop(at: 4, from: NSRange(location: 3, length: 0), forward: true), .init(range: NSRange(location: 5, length: 6), isThing: true), "with nothing past it, it is selected")
    }

    func testAPressGoesBackToTheWordsAbove() {
        let text = "one\n\n```\nx\n```\n\ntwo" as NSString
        XCTAssertEqual(map(text).stop(pressedAt: 4)?.range, text.range(of: "one"))
        XCTAssertEqual(map(text).stop(pressedAt: text.range(of: "```\n\ntwo").location)?.range, text.range(of: "x"))
        let last = "```\nx\n```" as NSString
        XCTAssertEqual(map(last).stop(pressedAt: 7)?.range, NSRange(location: 9, length: 0))
        let table = "| a |\n| - |\n| c |" as NSString
        XCTAssertEqual(map(table).stop(pressedAt: 8)?.range, table.range(of: "| a |"), "a table's dashes")
    }

    func testDashesInCodeAreWords() {
        XCTAssertEqual(stops("```\n---\n```\n\ntwo", forward: true), ["---", "two"])
    }

    func testWhatIsFoldedIsPassed() {
        let note = "## A\n\nin\n\nit\n\n## B" as NSString
        let body = NSRange(location: note.range(of: "\nin").location, length: note.range(of: "## B").location - note.range(of: "\nin").location)
        XCTAssertEqual(stops(note as String, forward: true, fold: body), ["## B"])
        XCTAssertEqual(stops(note as String, forward: false, fold: body), ["## A"])
    }

    func testNoStepLeavesWhatIsShown() {
        let note = "out\n\n- in\n\n- out" as NSString
        XCTAssertEqual(stops(note as String, forward: false, shown: note.range(of: "- in")), [])
        XCTAssertEqual(stops(note as String, forward: true, shown: note.range(of: "- in\n")), [])
    }

    func testAThingPastWhatIsShownIsNotTaken() {
        let note = "- in\n\n---\n\nout" as NSString, shown = note.range(of: "- in\n\n")
        XCTAssertEqual(map(note, shown: shown).stop(at: shown.length, from: NSRange(location: 4, length: 0), forward: true)?.range, note.range(of: "- in"))
    }

    /// The empty line after the last newline is no part of the fold.
    func testAFoldThatEndsTheNoteTurnsBack() {
        for (note, end) in [("## A\n\nin", NSRange(location: 0, length: 4)), ("## A\n\nin\n", NSRange(location: 9, length: 0))] as [(NSString, NSRange)] {
            let map = map(note, fold: NSRange(location: 5, length: note.length - 5))
            XCTAssertEqual(map.stop(at: 5, from: NSRange(location: 4, length: 0), forward: true)?.range, end)
            XCTAssertEqual(map.stop(pressedAt: 7)?.range, note.range(of: "## A"))
        }
    }

    private func landing(_ note: String, from: String, at: String, forward: Bool) -> String? {
        let text = note as NSString, from = text.range(of: from), at = text.range(of: at).location
        let caret = map(text).line(at: from.location) == .words ? NSRange(location: NSMaxRange(from), length: 0) : from
        return map(text).stop(at: at, from: caret, forward: forward).map { $0.isThing ? "⟦\(text.substring(with: $0.range))⟧" : text.substring(with: $0.range) }
    }

    func testAnArrowGoesOnFromWhereItMayNotStop() {
        let note = "one\n\n---\n\ntwo"
        XCTAssertNil(landing(note, from: "one", at: "two", forward: true), "words take it")
        XCTAssertEqual(landing(note, from: "one", at: "\n---", forward: true), "⟦---⟧", "the break, then the divider")
        XCTAssertEqual(landing(note, from: "---", at: "---", forward: true), "two", "a selected thing lets go")
        XCTAssertEqual(landing(note, from: "---", at: "---", forward: false), "one")
    }

    func testWithNowhereToGoItStays() {
        XCTAssertEqual(landing("one\n\n---", from: "---", at: "---", forward: true), "⟦---⟧")
        XCTAssertEqual(landing("---\n\none", from: "---", at: "---", forward: false), "⟦---⟧")
    }

    /// Past code that ends the note a letter starts a line under it.
    func testTheEndOfTheLastCodeBlockIsAPlace() {
        let text = "```\nx\n```" as NSString
        XCTAssertEqual(map(text).stop(at: 6, from: NSRange(location: 5, length: 0), forward: true), .init(range: NSRange(location: 9, length: 0), isThing: false))
        XCTAssertEqual(map(text).stop(beyond: NSRange(location: 5, length: 0), forward: true)?.range, NSRange(location: 9, length: 0), "down from the last line of code")
    }
}
