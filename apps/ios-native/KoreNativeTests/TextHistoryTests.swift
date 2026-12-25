import XCTest
@testable import Kore_Native

/// The note's Undo, on a text with no text view: every change is told to
/// it as the storage tells it, whoever made it.
final class TextHistoryTests: XCTestCase {
    /// A text, its caret, and the keys, corrections and app edits that change it.
    private final class Page {
        let storage: NSMutableString
        var text: String { storage as String }
        var selection: NSRange
        let history: TextHistory
        var isComposing = false
        /// Every text the page has had at the end of an event.
        private(set) var had: Set<String> = []

        init(_ marked: String) {
            let caret = (marked as NSString).range(of: "|")
            storage = NSMutableString(string: marked.replacingOccurrences(of: "|", with: ""))
            selection = NSRange(location: caret.location, length: 0)
            history = TextHistory(storage)
            had = [text]
        }

        var marked: String {
            let shown = NSMutableString(string: text)
            shown.insert("|", at: NSMaxRange(selection))
            if selection.length > 0 { shown.insert("|", at: selection.location) }
            return shown as String
        }

        /// The storage's own report: `wide` names the whole paragraph, as TextKit can.
        func write(_ range: NSRange, _ string: String, wide: Bool = false) {
            let delta = (string as NSString).length - range.length
            storage.replaceCharacters(in: range, with: string)
            var edited = NSRange(location: range.location, length: (string as NSString).length)
            if wide { edited = storage.paragraphRange(for: edited) }
            history.changed(to: storage, edited: edited, delta: delta)
        }

        func endTurn() {
            history.endTurn(selection: selection, isComposing: isComposing)
            had.insert(text)
        }

        func key(_ string: String, over range: NSRange? = nil, wide: Bool = false) {
            let range = range ?? selection
            history.willType(string, over: range, selection: selection, isComposing: isComposing)
            write(range, string, wide: wide)
            selection = NSRange(location: range.location + (string as NSString).length, length: 0)
        }

        func type(_ words: String, wide: Bool = false) { for letter in words { key(String(letter), wide: wide); endTurn() } }

        func backspace(_ count: Int = 1) {
            for _ in 0..<count {
                let range = selection.length > 0 ? selection : storage.rangeOfComposedCharacterSequence(at: selection.location - 1)
                key("", over: range)
                endTurn()
            }
        }

        /// An edit of the app's own: Return in a list, a picked link, the toolbar.
        /// `over` is what the key itself goes over: Backspace, the letter before the caret.
        func edit(_ range: NSRange, _ string: String, key: String? = nil, over: NSRange? = nil, caret: Int) {
            if let key { history.willType(key, over: over ?? NSRange(location: selection.location - (key.isEmpty ? 1 : 0), length: key.isEmpty ? 1 : 0), selection: selection, isComposing: false) } else { history.willEdit(selection: selection) }
            write(range, string)
            selection = NSRange(location: caret, length: 0)
            endTurn()
        }

        func compose(_ stages: [String]) {
            var marked = NSRange(location: selection.location, length: 0)
            isComposing = true
            for stage in stages {
                write(marked, stage)
                marked.length = (stage as NSString).length
                selection = NSRange(location: NSMaxRange(marked), length: 0)
                endTurn()
            }
            isComposing = false
            endTurn()
        }

        func undo() { endTurn(); history.undo(write: write, settle: { self.selection = $0 }) }
        func redo() { endTurn(); history.redo(write: write, settle: { self.selection = $0 }) }
        private func write(_ change: TextHistory.Change) { write(change.range, change.string) }
    }

    /// Typed, corrected, deleted letter by letter: Undo gives the words back.
    func testWordsCorrectedAndDeletedComeBack() {
        let page = Page("a|\n\nMore words below.")
        page.edit(NSRange(location: 1, length: 0), "\n\n", key: "\n", caret: 3)
        // The first letter of an empty line, written by the app with its break.
        page.edit(NSRange(location: 3, length: 0), "t\n", key: "t", caret: 4)
        page.type("eh")
        // The keyboard corrects the word as the space is typed.
        page.key("the", over: NSRange(location: 3, length: 3))
        page.key(" ")
        page.endTurn()
        page.type("gatto ")
        let whole = page.marked
        page.backspace(9)
        page.edit(NSRange(location: 3, length: 2), "", key: "", caret: 3)
        XCTAssertEqual(page.marked, "a\n\n|\n\nMore words below.")
        page.undo()
        XCTAssertEqual(page.marked, whole, "all the letters deleted, in one step")
        page.undo()
        XCTAssertEqual(page.marked, "a\n\nthe|\n\n\nMore words below.")
        page.undo()
        XCTAssertEqual(page.marked, "a\n\nteh|\n\n\nMore words below.", "the correction, on its own")
        page.undo()
        XCTAssertEqual(page.marked, "a\n\n|\n\nMore words below.", "the word, its first letter too")
        page.undo()
        XCTAssertEqual(page.marked, "a|\n\nMore words below.", "then Return")
        XCTAssertFalse(page.history.canUndo)
        for _ in 0..<5 { page.redo() }
        XCTAssertEqual(page.marked, "a\n\n|\n\nMore words below.")
        XCTAssertFalse(page.history.canRedo)
    }

    /// `helo` made `hello` changes one letter, yet it is a correction.
    func testACorrectionThatOnlyAddsALetterIsAStepOfItsOwn() {
        let page = Page("|")
        page.type("helo")
        page.key("hello", over: NSRange(location: 0, length: 4))
        page.type(" cat")
        page.undo()
        XCTAssertEqual(page.marked, "hello|")
        page.undo()
        XCTAssertEqual(page.marked, "helo|")
        page.undo()
        XCTAssertEqual(page.marked, "|")
    }

    func testAListItemGoesAfterItsWords() {
        let page = Page("- one|")
        page.edit(NSRange(location: 5, length: 0), "\n- ", key: "\n", caret: 8)
        page.type("two")
        page.undo()
        XCTAssertEqual(page.marked, "- one\n- |")
        page.undo()
        XCTAssertEqual(page.marked, "- one|")
    }

    func testAPickGoesBackToTheTypedWords() {
        let page = Page("|")
        page.type("/todo")
        page.edit(NSRange(location: 0, length: 5), "- [ ] ", caret: 6)
        page.undo()
        XCTAssertEqual(page.marked, "/todo|")
        page.undo()
        XCTAssertEqual(page.marked, "|")
    }

    /// `->` and a space become an arrow: Undo gives back what was typed.
    func testASubstitutionGoesBackToTheTypedKeys() {
        let page = Page("a |")
        page.type("->")
        page.edit(NSRange(location: 2, length: 2), "\u{2192} ", key: " ", caret: 4)
        page.type("b")
        page.undo()
        XCTAssertEqual(page.marked, "a \u{2192} |")
        page.undo()
        XCTAssertEqual(page.marked, "a ->|")
    }

    func testEditsOfOneTurnAreOneStep() {
        let page = Page("- [ ] a|\n")
        page.history.willEdit(selection: page.selection)
        page.write(NSRange(location: 3, length: 1), "x")
        page.write(NSRange(location: 8, length: 0), "+ [ ] a\n")
        page.endTurn()
        page.undo()
        XCTAssertEqual(page.marked, "- [ ] a|\n")
        page.redo()
        XCTAssertEqual(page.text, "- [x] a\n+ [ ] a\n")
    }

    func testTypingGoesOnOnlyWhereItStopped() {
        let page = Page("ab|")
        page.type("cd")
        page.selection = NSRange(location: 0, length: 0)
        page.type("x")
        page.undo()
        XCTAssertEqual(page.marked, "|abcd")
        page.undo()
        XCTAssertEqual(page.marked, "ab|")
        page.type("y")
        page.type("z")
        page.undo()
        XCTAssertEqual(page.marked, "ab|", "typed after an Undo: a step of its own")
        XCTAssertFalse(page.history.canUndo)
    }

    /// The text view can tell of a letter before it moves the caret past it.
    func testAWordIsOneStepWhenTheCaretMovesLate() {
        let page = Page("ab |")
        for letter in ["w", "o", "r", "d"] {
            let at = page.selection
            page.history.willType(letter, over: at, selection: at, isComposing: false)
            page.write(at, letter)
            page.endTurn()
            page.selection.location += 1
        }
        page.undo()
        XCTAssertEqual(page.marked, "ab |")
        page.redo()
        XCTAssertEqual(page.marked, "ab word|")
    }

    /// Backspace takes a bullet off, then joins the line to the one above.
    func testABulletTakenOffIsAStepOfItsOwn() {
        let page = Page("# Title\n- |one")
        page.edit(NSRange(location: 8, length: 2), "", key: "", over: NSRange(location: 9, length: 1), caret: 8)
        page.backspace()
        XCTAssertEqual(page.marked, "# Title|one")
        page.undo()
        XCTAssertEqual(page.marked, "# Title\n|one")
        page.undo()
        XCTAssertEqual(page.marked, "# Title\n- |one")
        XCTAssertFalse(page.history.canUndo)
    }

    func testLettersOverASelectionGiveItBack() {
        let page = Page("a word b|")
        page.selection = NSRange(location: 2, length: 4)
        page.type("one")
        XCTAssertEqual(page.marked, "a one| b")
        page.undo()
        XCTAssertEqual(page.marked, "a |word| b")
    }

    func testAPasteIsAStepOfItsOwn() {
        let page = Page("|")
        page.type("a")
        page.history.seal()
        page.key("pasted")
        page.endTurn()
        page.history.seal()
        page.type("b")
        page.undo()
        XCTAssertEqual(page.marked, "apasted|")
        page.undo()
        XCTAssertEqual(page.marked, "a|")
    }

    func testAComposedWordIsOneStep() {
        let page = Page("- a|")
        page.compose(["\u{306B}", "\u{306B}\u{307B}", "\u{65E5}\u{672C}"])
        page.type("b")
        page.undo()
        XCTAssertEqual(page.marked, "- a\u{65E5}\u{672C}|")
        page.undo()
        XCTAssertEqual(page.marked, "- a|")
    }

    /// One emoji for another that shares half its code: never half a letter.
    func testAnEmojiIsNeverCutInTwo() {
        let page = Page("\u{1F600}|")
        page.edit(NSRange(location: 0, length: 2), "\u{1F603}", caret: 2)
        page.undo()
        XCTAssertEqual(page.text, "\u{1F600}")
        page.redo()
        XCTAssertEqual(page.text, "\u{1F603}")
    }

    // Off Apple's systems an NSString can't hold half an emoji.
    #if canImport(ObjectiveC)
    /// An edit inside an emoji leaves two halves: Undo makes it whole again,
    /// also when one was written over or copied in between.
    func testAnEmojiCutInTwoIsMadeWholeAgain() {
        let start = "a \u{1F600} b\nnext"
        for letters in ["\n", "x", "\u{1F603}"] {
            let page = Page(start + "|")
            page.edit(NSRange(location: 3, length: 0), letters, caret: 3)
            let cut = Array(page.text.utf16)
            // One half replaced, in one edit: that is what Undo must hold.
            page.edit(NSRange(location: 2, length: 1), "yz", caret: 4)
            // The line with the other half, again at the end of the note.
            let line = page.storage.lineRange(for: NSRange(location: page.storage.length - 7, length: 0))
            let words = page.storage.substring(with: line)
            page.edit(NSRange(location: page.storage.length, length: 0), words, caret: 0)
            while page.history.canUndo { page.undo() }
            XCTAssertEqual(Array(page.text.utf16), Array(start.utf16), "after \(letters.debugDescription)")
            page.redo()
            XCTAssertEqual(Array(page.text.utf16), cut, "Redo cuts it as before")
        }
    }
    #endif

    /// TextKit can name the whole paragraph for one letter.
    func testALetterReportedAsItsParagraphIsOneLetter() {
        let page = Page("one tw| three\nnext")
        page.type("o o", wide: true)
        page.undo()
        XCTAssertEqual(page.marked, "one tw| three\nnext")
        XCTAssertFalse(page.history.canUndo)
    }

    /// What the page writes by itself after an Undo goes with it.
    func testWhatAnUndoSetsOffIsRedoneAndUndoneWithIt() {
        let page = Page("1. a\n2. b|")
        page.edit(NSRange(location: 0, length: 9), "1. b", caret: 4)
        page.endTurn()
        page.history.undo(write: { page.write($0.range, $0.string) }, settle: { page.selection = $0; page.write(NSRange(location: 0, length: 1), "5") })
        XCTAssertEqual(page.text, "5. a\n2. b")
        page.redo()
        XCTAssertEqual(page.text, "1. b")
        page.undo()
        XCTAssertEqual(page.text, "5. a\n2. b")
    }

    func testATextItWasNotToldOfStartsOver() {
        let page = Page("a|")
        page.type("b")
        page.storage.append(" from elsewhere")
        page.type("c")
        XCTAssertFalse(page.history.canUndo, "its places no longer fit")
        page.type("d")
        page.undo()
        XCTAssertEqual(page.marked, "abc| from elsewhere")
    }

    /// Any mix: Undo, all the way, is the note as it was, Redo what it became,
    /// and every stop on the way back is a text the note had.
    func testAnyMixIsUndoneExactly() {
        var random = Seeded(state: 53)
        let pieces = ["a", " ", "\n", "\u{1F600}", "e\u{301}", "\r\n", "- ", "word", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"]
        for round in 0..<3_000 {
            let start = (0..<Int.random(in: 0...6, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            let page = Page(start + "|")
            for _ in 0..<Int.random(in: 1...25, using: &random) {
                let length = page.storage.length
                func place() -> NSRange {
                    guard length > 0 else { return NSRange(location: 0, length: 0) }
                    let from = Int.random(in: 0..<length, using: &random)
                    return page.storage.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: Int.random(in: 0...min(4, length - from), using: &random)))
                }
                let piece = pieces.randomElement(using: &random)!
                switch Int.random(in: 0..<9, using: &random) {
                case 0...2: page.type(piece, wide: Bool.random(using: &random))
                case 3: if page.selection.location > 0 { page.backspace() }
                case 4: page.selection = place()
                case 5: let range = place(); page.edit(range, piece, caret: range.location)
                case 6: page.write(place(), piece); page.selection = NSRange(location: 0, length: 0); page.endTurn()
                case 7: page.compose([piece, piece + "b"])
                default: Bool.random(using: &random) ? page.undo() : page.redo()
                }
            }
            while page.history.canRedo { page.redo() }
            let end = page.text
            while page.history.canUndo {
                page.undo()
                XCTAssertTrue(page.had.contains(page.text), "round \(round): \(page.text.debugDescription) was never the note")
            }
            XCTAssertEqual(Array(page.text.utf16), Array(start.utf16), "round \(round)")
            while page.history.canRedo { page.redo() }
            XCTAssertEqual(Array(page.text.utf16), Array(end.utf16), "round \(round)")
        }
    }

    /// SplitMix64: the same seed, the same choices.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }
}
