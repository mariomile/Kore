import XCTest
@testable import Kore_Native

/// An X post as a closed block (PostBlock): the rules both editors call.
/// `P` in a case stands for a saved post, `^` for the caret.
final class PostBlockTests: XCTestCase {
    private static let byline = "- ![|40](assets/face.png) **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n"
    private static let post = byline + "  > First words.\n  >\n  > More words."
    private let photo = byline + "  > Words.\n  >\n  > ![](assets/a.png)\n  >\n  > Under the photo."

    private func parse(_ marked: String) -> (text: NSString, caret: NSRange) {
        let full = marked.replacingOccurrences(of: "P", with: Self.post) as NSString
        let caret = full.range(of: "^")
        let bar = NSRange(location: caret.location, length: 0)
        return (full.replacingCharacters(in: caret, with: "") as NSString, bar)
    }

    private func caret(_ at: Int) -> NSRange { NSRange(location: at, length: 0) }

    private func post(_ index: Int = 0, in text: NSString) -> NSRange {
        var from = 0, found = NSRange()
        for _ in 0...index {
            found = text.range(of: Self.post, range: NSRange(location: from, length: text.length - from))
            from = NSMaxRange(found)
        }
        return found
    }

    // MARK: What is closed

    func testThePostEndsWithItsQuoteAndHisWordsStayOut() throws {
        let text = "A\n\(Self.post)\n\n  My own thought.\n\nB" as NSString
        let found = try XCTUnwrap(PostBlock.at(post(in: text).location + 4, in: text))
        XCTAssertEqual(found.range, post(in: text))
        XCTAssertEqual(text.substring(from: NSMaxRange(found.item)), "\nB", "the item holds the thought")
        XCTAssertNil(PostBlock.at(text.range(of: "My own").location, in: text))
        XCTAssertEqual(PostBlock.at(NSMaxRange(found.range), in: text)?.range, found.range, "its last place is the post's")
        XCTAssertNil(PostBlock.at(NSMaxRange(found.range) + 1, in: text))
        XCTAssertNil(PostBlock.at(0, in: text))
    }

    func testALastEmptyLineIsNotThePost() {
        let text = Self.post + "\n" as NSString
        XCTAssertNil(PostBlock.at(text.length, in: text))
        XCTAssertNil(PostBlock.at(2, in: "- [@ada](https://x.com/ada/status/1)\nwords" as NSString), "a link with no quote is a plain line")
    }

    // MARK: The caret

    func testArrowsPassOverAPost() {
        let (text, _) = parse("Above\nP\nBelow^"), one = post(in: text)
        let above = one.location - 1, below = NSMaxRange(one) + 1
        for inside in [one.location, one.location + 30, NSMaxRange(one)] {
            XCTAssertEqual(PostBlock.snap(caret(inside), previous: caret(above), in: text), caret(below), "down or right, at \(inside)")
            XCTAssertEqual(PostBlock.snap(caret(inside), previous: caret(below), in: text), caret(above), "up or left, at \(inside)")
        }
        XCTAssertEqual(PostBlock.snap(caret(below), previous: caret(above), in: text), caret(below))
    }

    func testArrowsPassOverPostsInARow() {
        let (text, _) = parse("Above\nP\nP\nBelow^"), one = post(in: text), two = post(1, in: text)
        XCTAssertEqual(PostBlock.snap(caret(one.location), previous: caret(one.location - 1), in: text), caret(NSMaxRange(two) + 1))
        XCTAssertEqual(PostBlock.snap(caret(NSMaxRange(two)), previous: caret(NSMaxRange(two) + 1), in: text), caret(one.location - 1))
    }

    func testAPostWithNothingBesideItIsSelected() {
        let (text, _) = parse("P^"), one = post(in: text)
        XCTAssertEqual(PostBlock.snap(caret(0), previous: caret(0), in: text), one)
        let (last, _) = parse("Above\nP^")
        XCTAssertEqual(PostBlock.snap(caret(6), previous: caret(5), in: last), post(in: last), "no line below")
        let (first, _) = parse("P\nBelow^")
        XCTAssertEqual(PostBlock.snap(caret(NSMaxRange(post(in: first))), previous: caret(NSMaxRange(post(in: first)) + 1), in: first), post(in: first), "no line above")
    }

    func testArrowsLeaveASelectedPost() {
        let (text, _) = parse("Above\nP\nBelow^"), one = post(in: text)
        XCTAssertEqual(PostBlock.snap(caret(one.location), previous: one, in: text), caret(one.location - 1))
        XCTAssertEqual(PostBlock.snap(caret(NSMaxRange(one)), previous: one, in: text), caret(NSMaxRange(one) + 1))
        let (alone, _) = parse("P^")
        XCTAssertEqual(PostBlock.snap(caret(0), previous: post(in: alone), in: alone), post(in: alone), "with nowhere to go it stays")
    }

    func testTheCaretNeverEntersTheProperties() {
        let text = "---\ntags: a\n---\n\(Self.post)\nBelow" as NSString, one = post(in: text)
        XCTAssertEqual(PostBlock.snap(caret(NSMaxRange(one)), previous: caret(NSMaxRange(one) + 1), in: text), one)
    }

    func testASelectionTakesPostsWhole() {
        let (text, _) = parse("Above\nP\nBelow^"), one = post(in: text)
        let grown = NSRange(location: 2, length: one.location + 10 - 2)
        XCTAssertEqual(PostBlock.snap(grown, previous: NSRange(location: 2, length: 3), in: text), NSRange(location: 2, length: NSMaxRange(one) - 2))
        let upward = NSRange(location: NSMaxRange(one) - 5, length: 8), was = NSRange(location: NSMaxRange(one) + 1, length: 2)
        XCTAssertEqual(PostBlock.snap(upward, previous: was, in: text), NSRange(location: one.location, length: one.length + 3))
        // Taken back, the edge leaves the post whole too.
        let all = NSRange(location: 2, length: NSMaxRange(one) - 2)
        XCTAssertEqual(PostBlock.snap(NSRange(location: 2, length: all.length - 1), previous: all, in: text), NSRange(location: 2, length: one.location - 2))
        // A selection that is the post has nothing left to give.
        XCTAssertEqual(PostBlock.snap(NSRange(location: one.location, length: one.length - 1), previous: one, in: text), one)
    }

    // MARK: Backspace and Delete

    func testBackspaceUnderAPostSelectsIt() throws {
        let (text, at) = parse("P\n^Words"), one = post(in: text)
        XCTAssertEqual(PostBlock.backspace(at: at.location, in: text), .select(one, removing: nil))
        XCTAssertNil(PostBlock.backspace(at: at.location + 1, in: text))
    }

    /// What Backspace leaves of `note`, the post selected: the empty line goes,
    /// the block break over it and the note's last newline stay.
    func testBackspaceOnAnEmptyLineTakesThatLineAlone() throws {
        for (note, left) in [("P\n^\n- Next", "P\n- Next"), ("P\n^\n\nWords", "P\n\nWords"), ("P\n^\nWords", "P\n\nWords"), ("P\n^", "P\n"),
                             ("P\n^\n", "P\n"), ("P\n\n^", "P\n"), ("P\nP\n\n^", "P\nP\n"), ("P\n\n^\nP", "P\n\nP"), ("P\n\n^\n- Next", "P\n\n- Next"),
                             ("P\n\n^\nWords", "P\n\nWords"), ("P\n\n^\n\nWords", "P\n\n\nWords")] {
            let (text, at) = parse(note)
            XCTAssertEqual(try backspaced(text, at.location), left.replacingOccurrences(of: "P", with: Self.post), note)
        }
    }

    /// The Backspace key as the editor asks it, the character before the caret
    /// to go: the note after it, with the post over the caret selected.
    private func backspaced(_ text: NSString, _ caret: Int, opened: PostBlock.Opened? = nil) throws -> String {
        let key = NSRange(location: caret - 1, length: 1), here = NSRange(location: caret, length: 0)
        guard case .select(let selected, let gone)? = PostBlock.change(key, typing: "", caret: here, opened: opened, in: text) else {
            XCTFail("no post selected")
            return text as String
        }
        let left = gone.map { text.replacingCharacters(in: $0, with: "") } ?? text as String
        XCTAssertNotNil(PostBlock.selected(selected, in: left as NSString), "the post is still there, whole")
        if let gone { XCTAssertGreaterThan(gone.location, NSMaxRange(selected) - 1, "the post itself is left alone") }
        return left
    }

    func testDeleteAtTheEndOfTheLineAboveSelectsThePost() {
        let (text, at) = parse("Above^\nP")
        XCTAssertEqual(PostBlock.forwardDelete(at: at.location, in: text), .select(post(in: text), removing: nil))
        XCTAssertNil(PostBlock.forwardDelete(at: at.location - 1, in: text))
    }

    func testBackspaceBeforeWordsUnderTheBreak() throws {
        // The break before words stays: they would read as the post's.
        let (words, at) = parse("P\n\n^Words")
        XCTAssertEqual(PostBlock.backspace(at: at.location, in: words), .select(post(in: words), removing: nil))
        let (item, start) = parse("P\n\n^- Item")
        XCTAssertNil(PostBlock.backspace(at: start.location, in: item))
    }

    /// A line asked for under a post, words typed on it or not, then deleted:
    /// Backspace leaves the note as it was, to the last newline.
    func testTheLineMadeUnderAPostLeavesNothing() throws {
        for note in ["^P", "^P\n", "^P\nP", "^P\n\nP", "^P\n- Next", "^P\n\n- Next", "^P\n\n\n- Next", "^P\n\nWords", "^P\n\n\n\nWords\n"] {
            let (text, at) = parse(note), found = try XCTUnwrap(PostBlock.at(at.location, in: text))
            let edit = PostBlock.writing("", under: found, in: text), opened = PostBlock.Opened(edit, under: found, in: text)
            let line = text.replacingCharacters(in: edit.range, with: edit.text) as NSString
            XCTAssertEqual(opened.line, edit.caret, note)
            XCTAssertEqual(try backspaced(line, edit.caret, opened: opened), text as String, note)
        }
    }

    func testWordsRightUnderAPostGetABreak() {
        let (text, at) = parse("P\n^")
        let edit = PostBlock.Edit(range: at, text: "\nH", caret: at.location + 2)
        XCTAssertEqual(PostBlock.change(at, typing: "H", caret: at, in: text), .edit(edit))
        XCTAssertNil(PostBlock.change(at, typing: "\n", caret: at, in: text))
        for (note, lines) in [("P\n^\nmore", "\nH\n"), ("P\n^\n- one", "\nH"), ("P\n^\n\nmore", "\nH\n")] {
            let (tight, line) = parse(note)
            XCTAssertEqual(PostBlock.change(line, typing: "H", caret: line, in: tight), .edit(.init(range: line, text: lines, caret: line.location + 2)), "what is under it: \(note)")
        }
        let (under, bar) = parse("P\n\n^")
        XCTAssertNil(PostBlock.change(bar, typing: "H", caret: bar, in: under), "a break is there")
    }

    func testADeletionNeverCutsAPost() {
        let (text, bar) = parse("Above\nP\nBelow^"), one = post(in: text), end = NSMaxRange(one)
        let change = { (range: NSRange) in PostBlock.change(range, typing: "", caret: bar, in: text) }
        XCTAssertEqual(change(NSRange(location: end - 4, length: 7)), .select(one, removing: nil), "a word deleted from the line under it")
        XCTAssertNil(change(NSRange(location: 2, length: end - 1)), "taken whole it goes")
        XCTAssertNil(change(NSRange(location: 0, length: 4)))
        let over = NSRange(location: end - 4, length: 7)
        XCTAssertEqual(PostBlock.change(over, typing: "Hi", caret: over, in: text), .edit(PostBlock.writing("Hi", under: PostBlock.at(end, in: text)!, in: text)), "words written over a part of it are kept")
    }

    func testWordsNeverJoinThePostBesideThem() {
        let (text, bar) = parse("Above\nP\nBelow^"), one = post(in: text), end = NSMaxRange(one)
        let spared = { (range: NSRange, typed: String) -> NSRange? in
            guard case .edit(let edit) = PostBlock.change(range, typing: typed, caret: bar, in: text) else { return nil }
            return edit.range
        }
        let upTo = NSRange(location: 2, length: one.location - 2)
        XCTAssertEqual(spared(upTo, ""), NSRange(location: 2, length: 3), "its byline keeps a line of its own")
        XCTAssertNil(spared(upTo, "x\n"))
        let line = NSRange(location: 0, length: one.location)
        XCTAssertNil(spared(line, ""), "a whole line above it goes")
        XCTAssertEqual(spared(line, "x"), NSRange(location: 0, length: 5))
        XCTAssertEqual(spared(NSRange(location: end, length: 3), ""), NSRange(location: end + 1, length: 2), "nor do the words under it")
    }

    func testABlockWrittenOverRightAboveAPostKeepsItsMarker() {
        let text = parse("- one\nP^").text, line = NSRange(location: 0, length: post(in: text).location)
        XCTAssertEqual(PostBlock.change(line, typing: "x", caret: line, in: text), .edit(.init(range: NSRange(location: 2, length: 3), text: "x", caret: 3)))
    }

    func testTheCaretStaysInTheZoom() {
        let (text, _) = parse("Above\nP\nBelow^"), one = post(in: text)
        let zoom = NSRange(location: one.location, length: one.length + 1)
        XCTAssertEqual(PostBlock.snap(caret(one.location + 3), previous: caret(0), in: text, zoom: zoom), one)
        XCTAssertEqual(PostBlock.snap(caret(one.location + 3), previous: caret(0), in: text), caret(NSMaxRange(one) + 1))
    }

    func testTheGapUnderHisWords() {
        let text = "\(Self.post)\n\n  My own.\n\(Self.post)" as NSString
        let above = PostBlock.card(at: text.range(of: "My own").location, in: text), under = PostBlock.card(at: text.length - 2, in: text)
        XCTAssertNotNil(above)
        XCTAssertEqual(PostBlock.gap(from: above, to: under), above)
        XCTAssertNil(PostBlock.gap(from: above, to: above))
        XCTAssertEqual(PostBlock.last(in: text), under)
    }

    func testDeletingAPostLeavesTheNoteAroundIt() throws {
        for (note, left) in [("Above\nP\nBelow", "Above\n|Below"), ("Above\nP", "Above\n|"), ("P", "|"), ("A\n\nP\n\nB", "A\n\n|\nB")] {
            let text = note.replacingOccurrences(of: "P", with: Self.post) as NSString
            let edit = PostBlock.deletion(of: try XCTUnwrap(PostBlock.at(post(in: text).location, in: text)), in: text)
            let after = text.replacingCharacters(in: edit.range, with: edit.text) as NSString
            XCTAssertEqual(after.replacingCharacters(in: caret(edit.caret), with: "|"), left)
        }
    }

    func testHisWordsUnderADeletedPostStay() throws {
        let text = "A\n\(Self.post)\n\n  My thought.\n  - and why\n\nB" as NSString
        let edit = PostBlock.deletion(of: try XCTUnwrap(PostBlock.at(post(in: text).location, in: text)), in: text)
        XCTAssertEqual(text.replacingCharacters(in: edit.range, with: edit.text), "A\nMy thought.\n- and why\n\nB")
    }

    // MARK: Writing under it

    func testWhatIsTypedOnASelectedPostGoesUnderIt() throws {
        for (note, after) in [("P", "P\n\n|"), ("P\n", "P\n\n|"), ("P\nP", "P\n\n|\nP"), ("P\n\nWords", "P\n\n|\n\nWords"), ("P\n\n\nWords", "P\n\n|\nWords"),
                              ("- In\n  P\n- B", "- In\n  P\n  - |\n- B")] {
            let nested = Self.post.components(separatedBy: "\n").joined(separator: "\n  ").replacingOccurrences(of: "\n  \n", with: "\n\n")
            let full = { (marked: String) in marked.replacingOccurrences(of: "P", with: marked.hasPrefix("- In") ? nested : Self.post) }
            let text = full(note) as NSString
            let found = try XCTUnwrap(PostBlock.at(text.range(of: "![|40]").location, in: text))
            let edit = PostBlock.lineUnder(found, in: text)
            let out = text.replacingCharacters(in: edit.range, with: edit.text) as NSString
            XCTAssertEqual(out.replacingCharacters(in: caret(edit.caret), with: "|"), full(after), note)
            XCTAssertGreaterThanOrEqual(edit.range.location, NSMaxRange(found.item), "the post itself is left alone")
        }
    }

    func testTheLineUnderAPostIsUnderHisWordsToo() throws {
        let text = Self.post + "\n\n  My thought.\n- Next" as NSString
        let edit = PostBlock.lineUnder(try XCTUnwrap(PostBlock.at(0, in: text)), in: text)
        XCTAssertEqual(text.replacingCharacters(in: edit.range, with: edit.text), Self.post + "\n\n  My thought.\n\n\n- Next")
    }

    // MARK: Its address and words

    func testThePostKnowsItsAddress() throws {
        let text = "A\n\(Self.post)" as NSString
        XCTAssertEqual(PostBlock.address(of: try XCTUnwrap(PostBlock.at(5, in: text)), in: text), "https://x.com/ada/status/2001")
    }

    func testItsWordsAreTheLinesBetweenItsPictures() throws {
        let text = photo as NSString, found = try XCTUnwrap(PostBlock.at(0, in: text))
        XCTAssertEqual(PostBlock.words(of: found, in: text).map(\.text), ["Words.", "Under the photo."])
        let one = try XCTUnwrap(PostBlock.at(0, in: Self.post as NSString))
        XCTAssertEqual(PostBlock.words(of: one, in: Self.post as NSString).map(\.text), ["First words.\n\nMore words."])
    }

    func testChangedWordsAreWrittenBackAsTheQuote() throws {
        let text = photo as NSString, found = try XCTUnwrap(PostBlock.at(0, in: text))
        let edit = try XCTUnwrap(PostBlock.rewording(PostBlock.words(of: found, in: text), as: ["New.\n\nLines. ", "Under the photo."], in: text))
        XCTAssertEqual(text.replacingCharacters(in: edit.range, with: edit.text), photo.replacingOccurrences(of: "  > Words.", with: "  > New.\n  >\n  > Lines."))
    }

    func testWordsLeftEmptyOrAsTheyWereChangeNothing() throws {
        let text = photo as NSString, words = PostBlock.words(of: try XCTUnwrap(PostBlock.at(0, in: text)), in: text)
        XCTAssertNil(PostBlock.rewording(words, as: words.map(\.text), in: text))
        XCTAssertNil(PostBlock.rewording(words, as: [" \n", "Under the photo."], in: text))
    }

    func testASelectedPostStaysSelectedWhenItsWordsChange() {
        let edit = PostBlock.Edit(range: NSRange(location: 20, length: 5), text: "longer words", caret: 0)
        XCTAssertEqual(edit.moved(NSRange(location: 4, length: 21)), NSRange(location: 4, length: 28), "the selection holds the edit")
        XCTAssertEqual(edit.moved(NSRange(location: 30, length: 0)), NSRange(location: 37, length: 0), "a caret under it follows")
        XCTAssertEqual(edit.moved(NSRange(location: 2, length: 0)), NSRange(location: 2, length: 0), "one above it stays")
    }
}
