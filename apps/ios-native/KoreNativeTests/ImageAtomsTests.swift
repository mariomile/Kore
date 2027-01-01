import XCTest
@testable import Kore_Native

/// Pictures as solid blocks (ImageAtoms): the rules the Mac editor
/// calls. Each case is a note, a selection before and a
/// move, and where the selection must land.
final class ImageAtomsTests: XCTestCase {
    private let two = "### Linear\n\n![[a.png]]![[b.png]]\n![[c.png]]\nwords"

    private func range(_ text: String, _ needle: String) -> NSRange { (text as NSString).range(of: needle) }
    private func caret(_ at: Int) -> NSRange { NSRange(location: at, length: 0) }

    func testTwoPicturesOnOneLineAreTwoAtomsOfAPictureLine() {
        let text = two as NSString
        let line = range(two, "![[a.png]]![[b.png]]")
        let atoms = ImageAtoms.pictureLine(line, in: text)
        XCTAssertEqual(atoms?.map(\.source), ["a.png", "b.png"])
        XCTAssertEqual(atoms?.first?.range, range(two, "![[a.png]]"))
    }

    func testNoteEmbedsWordsAndWebVideosAreNotPictures() {
        let text = "![[Some note]] and ![](https://youtu.be/x) ![[doc.pdf]]" as NSString
        XCTAssertTrue(ImageAtoms.atoms(in: text, range: NSRange(location: 0, length: text.length)).isEmpty)
        let mixed = "see ![[a.png]] here" as NSString
        XCTAssertNil(ImageAtoms.pictureLine(NSRange(location: 0, length: mixed.length), in: mixed))
        XCTAssertEqual(ImageAtoms.atoms(in: mixed, range: NSRange(location: 0, length: mixed.length)).count, 1)
    }

    func testMarkdownPicturesWithEscapesAndIndentCount() {
        let text = "  ![](assets/Screenme%202026.png)\n![300](x.jpg)" as NSString
        let first = ImageAtoms.content(of: text.paragraphRange(for: NSRange(location: 0, length: 0)), in: text)
        XCTAssertEqual(ImageAtoms.pictureLine(first, in: text)?.first?.source, "assets/Screenme%202026.png")
        XCTAssertEqual(ImageAtoms.pictureLine(at: text.length, in: text)?.atoms.first?.width, 300)
    }

    func testAClickOrArrowLandingInsideAPictureLineGoesToTheStopAfterIt() {
        let text = two as NSString
        let line = range(two, "![[a.png]]![[b.png]]")
        // ↓ from the heading lands somewhere in the line: the stop after the pictures.
        XCTAssertEqual(ImageAtoms.snap(caret(line.location + 3), previous: caret(2), in: text), caret(NSMaxRange(line)))
        XCTAssertEqual(ImageAtoms.snap(caret(NSMaxRange(line)), previous: caret(0), in: text), caret(NSMaxRange(line)))
    }

    func testLeftFromTheStopSelectsEachPictureThenLeavesTheLine() {
        let text = two as NSString
        let line = range(two, "![[a.png]]![[b.png]]")
        let a = range(two, "![[a.png]]"), b = range(two, "![[b.png]]")
        let end = caret(NSMaxRange(line))
        XCTAssertEqual(ImageAtoms.snap(caret(end.location - 1), previous: end, in: text), b)
        // NSTextView collapses a selection to its start on ←.
        XCTAssertEqual(ImageAtoms.snap(caret(b.location), previous: b, in: text), a)
        XCTAssertEqual(ImageAtoms.snap(caret(a.location), previous: a, in: text), caret(line.location - 1))
    }

    func testRightFromTheLineAboveSelectsEachPictureThenTheStop() {
        let text = two as NSString
        let line = range(two, "![[a.png]]![[b.png]]")
        let a = range(two, "![[a.png]]"), b = range(two, "![[b.png]]")
        XCTAssertEqual(ImageAtoms.snap(caret(line.location), previous: caret(line.location - 1), in: text), a)
        XCTAssertEqual(ImageAtoms.snap(caret(NSMaxRange(a)), previous: a, in: text), b)
        XCTAssertEqual(ImageAtoms.snap(caret(NSMaxRange(b)), previous: b, in: text), caret(NSMaxRange(line)))
    }

    func testAPictureAmongWordsIsSteppedOverWhole() {
        let s = "see ![[a.png]] here"
        let text = s as NSString
        let a = range(s, "![[a.png]]")
        XCTAssertEqual(ImageAtoms.snap(caret(a.location + 4), previous: caret(a.location), in: text), a)
        XCTAssertEqual(ImageAtoms.snap(caret(a.location), previous: a, in: text), caret(a.location))
        XCTAssertEqual(ImageAtoms.snap(caret(5), previous: caret(1), in: text), a)
    }

    func testADragTakesEveryPictureItCutsWhole() {
        let text = two as NSString
        let a = range(two, "![[a.png]]"), c = range(two, "![[c.png]]")
        let drag = NSRange(location: a.location + 3, length: c.location + 2 - (a.location + 3))
        XCTAssertEqual(ImageAtoms.snap(drag, previous: caret(0), in: text), NSRange(location: a.location, length: NSMaxRange(c) - a.location))
        XCTAssertEqual(ImageAtoms.snap(a, previous: caret(0), in: text), a)
    }

    func testBackspaceSelectsThePictureBeforeDeletingIt() {
        let text = two as NSString
        let b = range(two, "![[b.png]]"), c = range(two, "![[c.png]]"), words = range(two, "words")
        XCTAssertEqual(ImageAtoms.backspace(at: NSMaxRange(b), in: text), b)
        // At the start of the line after a picture line: its last picture.
        XCTAssertEqual(ImageAtoms.backspace(at: c.location, in: text), b)
        XCTAssertEqual(ImageAtoms.backspace(at: words.location, in: text), c)
        XCTAssertNil(ImageAtoms.backspace(at: words.location + 2, in: text))
        XCTAssertNil(ImageAtoms.backspace(at: 3, in: text))
        // An empty line after the pictures just goes, the pictures stay.
        let empty = "![[a.png]]\n\nwords" as NSString
        XCTAssertNil(ImageAtoms.backspace(at: 11, in: empty))
        XCTAssertNil(ImageAtoms.backspace(at: 11, in: "![[a.png]]\n" as NSString))
    }

    func testDeleteSelectsThePictureAfterTheCaret() {
        let text = two as NSString, a = range(two, "![[a.png]]"), c = range(two, "![[c.png]]")
        XCTAssertEqual(ImageAtoms.forwardDelete(at: a.location, in: text), a)
        XCTAssertEqual(ImageAtoms.forwardDelete(at: c.location - 1, in: text), c, "from the end of the pictures over it")
        let under = "words\n\n![[a.png]]" as NSString
        XCTAssertEqual(ImageAtoms.forwardDelete(at: 5, in: under), under.range(of: "![[a.png]]"))
        XCTAssertNil(ImageAtoms.forwardDelete(at: 2, in: under), "a letter goes as ever")
        XCTAssertNil(ImageAtoms.forwardDelete(at: 0, in: "\n![[a.png]]"), "an empty line just goes")
        XCTAssertNil(ImageAtoms.forwardDelete(at: 5, in: "words\nmore"))
    }

    func testTypingAfterAPictureLineStartsANewLine() {
        let text = two as NSString
        let line = range(two, "![[a.png]]![[b.png]]")
        XCTAssertEqual(ImageAtoms.typingPrefix(at: NSMaxRange(line), in: text), "\n")
        XCTAssertNil(ImageAtoms.typingPrefix(at: 2, in: text))
        XCTAssertEqual(ImageAtoms.selected(range(two, "![[b.png]]"), in: text)?.source, "b.png")
        XCTAssertNil(ImageAtoms.selected(caret(3), in: text))
    }
}
