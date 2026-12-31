import XCTest
@testable import Kore_Native

/// What bold, the other marks and a link make of a selection, whatever it
/// covers: `‹` and `›` stand at its ends.
final class InlineMarksTests: XCTestCase {
    private func selected(_ marked: String) -> (text: NSString, selection: NSRange) {
        let open = (marked as NSString).range(of: "‹").location, close = (marked as NSString).range(of: "›").location
        let text = marked.replacingOccurrences(of: "‹", with: "").replacingOccurrences(of: "›", with: "") as NSString
        return (text, NSRange(location: open, length: close - open - 1))
    }

    private func written(_ edit: InlineFormat.Edit, in text: NSString) -> String {
        let out = text.replacingCharacters(in: edit.range, with: edit.text) as NSString
        let end = NSMaxRange(edit.selection)
        return out.substring(to: edit.selection.location) + "‹" + out.substring(with: edit.selection) + "›" + out.substring(from: end)
    }

    private func check(_ kind: InlineFormat, _ rows: [(String, String)], line: UInt = #line) {
        for (before, after) in rows {
            let (text, selection) = selected(before)
            XCTAssertEqual(kind.toggle(in: text, selection: selection).map { written($0, in: text) } ?? before, after, before, line: line)
        }
    }

    func testEachLineTakesItsOwnMarks() {
        check(.bold, [
            ("‹one\n\ntwo›\n", "**‹one**\n\n**two›**\n"),
            ("o‹ne\n\ntw›o\n", "o**‹ne**\n\n**tw›**o\n"),
            ("‹- one\n- two\n›", "- **‹one**\n- **two›**\n"),
            ("‹# Title\n\n1. one\n2. two›", "# **‹Title**\n\n1. **one**\n2. **two›**"),
            ("‹- [ ] one\n  - [x] two›", "- [ ] **‹one**\n  - [x] **two›**"),
            ("‹> one\n> two›", "> **‹one**\n> **two›**"),
            ("‹> [!note] One\n> two›", "> [!note] **‹One**\n> **two›**"),
            ("‹[^1]: one\ntwo›", "[^1]: **‹one**\n**two›**"),
            ("‹one ^ab12cd\ntwo›", "**‹one** ^ab12cd\n**two›**"),
            ("‹one\r\ntwo›\r\n", "**‹one**\r\n**two›**\r\n"),
        ])
    }

    /// The rows both editors run on their real text views (NoteKeysEditorTests).
    func testTheRowsOfBothEditors() {
        for row in NoteKeyCase.marks {
            let (text, selection) = NoteKeyCase.parse(row.start), note = text as NSString
            let edit = row.kind.toggle(in: note, selection: selection)
            XCTAssertEqual(edit.map { note.replacingCharacters(in: $0.range, with: $0.text) }, row.gives, row.start)
        }
    }

    /// A delete takes the marks with the last of their words, leaves the others
    /// against theirs, and makes one of two that meet (`InlineMark`).
    func testADeleteLeavesMarksAgainstTheirWords() {
        for (before, after) in [
            ("a **bold ‹word›** b", "a **bold** ‸ b"), ("a **‹bold› word** b", "a ‸ **word** b"), ("a ‹**word**› b", "a ‸ b"), ("a **‹word›** b", "a ‸ b"),
            ("**one**‹ and ›**two**", "**one‸two**"), ("**one**‹ and ›*two*", "**one**‸*two*"), ("[one ‹two›](https://example.com)", "[one](https://example.com) ‸"),
            ("**one ‹two** three› four", "**one** ‸ four"), ("[[Note|a ‹name›]]", "[[Note|a]] ‸"), ("o‹n›e", "o‸e"), ("**one ‹two**› four", "**one** ‸ four"), ("**on‹e**› four", "**on**‸ four"),
        ] {
            let (text, asked) = selected(before), pairs = InlinePairs(in: NSRange(location: 0, length: text.length), of: text)
            let edit = pairs.deleting(asked, in: text)
            XCTAssertEqual(edit.map { NoteKeyCase.mark(text.replacingCharacters(in: $0.range, with: $0.text), NSRange(location: $0.caret, length: 0)) }, after, before)
        }
        let (text, mark) = selected("‹**›one**")
        XCTAssertNil(InlinePairs(in: NSRange(location: 0, length: text.length), of: text).deleting(mark, in: text), "no letter")
    }

    /// ⌘B inside a word marks all of it, and the caret stays at its letter.
    func testACaretInsideAWordStaysAtItsLetter() {
        for (before, after) in [("some wo‹›rds", "some **wo‹›rds**"), ("**foo**ba‹›r", "**fooba‹›r**"), ("**one *two* th‹›ree**", "**one *two*** th‹›ree")] {
            let (text, caret) = selected(before), word = InlineFormat.word(in: text, around: caret.location)
            let edit = word.flatMap { InlineFormat.bold.toggle(in: text, selection: $0, keeping: caret) }
            XCTAssertEqual(edit.map { written($0, in: text) }, after, before)
        }
        XCTAssertNil(InlineFormat.word(in: "some words", around: 5), "beside a word")
    }

    /// Marks come off when all the words have them, else the rest take them.
    func testMarksComeOffWhenAllHaveThem() {
        check(.bold, [
            ("‹**one**\n\n**two**›", "‹one\n\ntwo›"),
            ("**‹one**\n\n**two›**", "‹one\n\ntwo›"),
            ("‹**one**\n\ntwo›", "‹**one**\n\n**two›**"),
            ("‹- **one** and **two**\n- three›", "- **‹one and two**\n- **three›**"),
        ])
        check(.highlight, [("‹- ==one==\n- ==two==›", "- ‹one\n- two›")])
        check(.code, [("‹`one`\n`two`›", "‹one\ntwo›")])
    }

    func testACellTakesItsOwnMarks() {
        check(.bold, [
            ("‹| a | b |\n| --- | --- |\n| c | d |›\n", "| **‹a** | **b** |\n| --- | --- |\n| **c** | **d›** |\n"),
            ("| a | b |\n| --- | --- |\n| ‹c | d› |\n", "| a | b |\n| --- | --- |\n| **‹c** | **d›** |\n"),
            ("| a | b |\n| --- | --- |\n| **‹c** |  |  **d›** |\n", "| a | b |\n| --- | --- |\n| ‹c |  |  d› |\n"),
            (#"‹one\#n\#n| a\|b | c |\#n| - | - |›"#, #"**‹one**\#n\#n| **a\|b** | **c›** |\#n| - | - |"#),
        ])
    }

    /// Code, properties, rules, pictures and cards hold no words to mark.
    func testWhatIsNoWordsStaysAsItIs() {
        check(.bold, [
            ("‹one\n\n```swift\nlet x = 1\n```\n\ntwo›", "**‹one**\n\n```swift\nlet x = 1\n```\n\n**two›**"),
            ("‹---\ntags: [a]\n---\n\none›", "---\ntags: [a]\n---\n\n**‹one›**"),
            ("‹one\n\n---\n\ntwo›", "**‹one**\n\n---\n\n**two›**"),
            ("‹one\n\n![[photo.png]]\n\ntwo›", "**‹one**\n\n![[photo.png]]\n\n**two›**"),
            ("‹one\n\nhttps://example.com\n\ntwo›", "**‹one**\n\nhttps://example.com\n\n**two›**"),
            ("‹one\n\n%%hidden%%\n\ntwo›", "**‹one**\n\n%%hidden%%\n\n**two›**"),
            ("‹one\n\n- Page ^page-ab12\n  - inside\n\ntwo›", "**‹one**\n\n- Page ^page-ab12\n  - inside\n\n**two›**"),
            ("```\n‹let x›\n```", "```\n‹let x›\n```"),
            ("one\n‹\n›two", "one\n‹\n›two"),
            ("‹- ›one", "‹- ›one"),
        ])
    }

    /// A saved post is closed; the person's own words under it, in its item, are theirs.
    func testTheWordsUnderAPostAreWords() {
        let post = "- ![|40](assets/face.png) **Ada** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/2001) [[X posts]]\n\n  > First words.\n  >\n  > More words."
        check(.bold, [("‹one\n\(post)\n\n  My thought.\n\ntwo›", "**‹one**\n\(post)\n\n  **My thought.**\n\n**two›**")])
    }

    /// Every word of a page that is open, its title too, full size or where it is.
    func testAnOpenPageGivesItsWords() {
        let (text, selection) = selected("one\n\n‹- Page ^page-ab12\n  - inside›\n")
        let zoom = NSRange(location: selection.location, length: selection.length + 1)
        for open in [PageBlocks.Open(zoom: zoom), PageBlocks.Open(inPlace: ["page-ab12"])] {
            XCTAssertEqual(InlineFormat.bold.toggle(in: text, selection: selection, open: open).map { written($0, in: text) },
                           "one\n\n- **‹Page** ^page-ab12\n  - **inside›**\n")
        }
    }

    /// Part of a line, beside or inside the same marks: never a pair in a pair.
    func testMarksJoinAndPart() {
        check(.bold, [
            ("a **b** ‹c›", "a **b** **‹c›**"),
            ("a **b**‹c›", "a **b‹c›**"),
            ("‹a **b** c›", "**‹a b c›**"),
            ("a ‹x **b› c** d", "a **‹x b› c** d"),
            ("**one ‹two› three**", "**one** ‹two› **three**"),
            ("**‹one› two**", "‹one› **two**"),
            ("**one ‹two›**", "**one** ‹two›"),
            ("__one ‹two›__", "**one** ‹two›"),
            ("‹__one__ two›", "**‹one two›**"),
        ])
    }

    /// Another mark, a link or code is never cut in two.
    func testNoOtherPairIsCut() {
        check(.bold, [
            ("*a ‹b* c›", "**‹*a b* c›**"),
            ("*a ‹b› c*", "*a **‹b›** c*"),
            ("**a *b ‹c› d* e**", "**a** ‹*b c d*› **e**"),
            ("see [[No‹te]] now›", "see **‹[[Note]] now›**"),
            ("see [the ‹docs›](https://example.com/a_b)", "see [the **‹docs›**](https://example.com/a_b)"),
            ("see [the ‹docs](https://example.com) now›", "see **‹[the docs](https://example.com) now›**"),
            ("a `x ‹y› z` b", "a **‹`x y z`›** b"),
            ("a `**` ‹b›", "a `**` **‹b›**"),
        ])
        check(.italic, [("‹**a** b›", "*‹**a** b›*"), ("***‹a›***", "**‹a›**")])
    }

    /// The second press takes off what the first one put, where the page reads
    /// no pair too: in a word, around the mark's own characters.
    func testTwiceGivesTheWordsBack() {
        let rows: [(InlineFormat, String, String)] = [
            (.italic, "o‹n›e", "o*‹n›*e"), (.italic, "‹one›s", "*‹one›*s"), (.italic, "‹2 * 3›", "*‹2 * 3›*"),
            (.italic, "o‹ne\ntw›o", "o*‹ne*\n*tw›*o"), (.italic, "**‹n›**e", "***‹n›***e"),
            (.highlight, "‹if a==b then c›", "==‹if a==b then c›=="), (.bold, "‹2**3›", "**‹2**3›**"),
            (.strike, "‹a~~b›", "~~‹a~~b›~~"), (.code, "‹don`t›", "`‹don`t›`"),
            (.bold, "‹one\u{2028}two›", "**‹one**\u{2028}**two›**"),
        ]
        for (kind, plain, marked) in rows { check(kind, [(plain, marked), (marked, plain)]) }
        check(.highlight, [("==a==‹b›==c==", "==a‹b›c==")])
    }

    /// Every marker a line starts with stays outside, an empty item's too.
    func testNoMarkerIsWrapped() {
        check(.bold, [
            ("‹1) one\n2) two›", "1) **‹one**\n2) **two›**"), ("‹> # Title›", "> # **‹Title›**"), ("‹- # Title›", "- # **‹Title›**"),
            ("‹- > q›", "- > **‹q›**"), ("‹- - one›", "- - **‹one›**"), ("‹# 1. One›", "# **‹1. One›**"),
            ("‹one\n- [ ]\n-\n#\n1.\ntwo›", "**‹one**\n- [ ]\n-\n#\n1.\n**two›**"),
        ])
    }

    /// An address between angles, an escaped sign: one piece each.
    func testNoPieceIsCut() {
        check(.bold, [
            ("<https://exa‹mple.com> now›", "**‹<https://example.com> now›**"),
            ("| ‹a\\›|b | c |\n| - | - |", "| **‹a\\|›**b | c |\n| - | - |"),
            ("‹a\\›*b", "**‹a\\*›**b"),
        ])
    }

    /// What shows no words of its own doesn't keep a mark on.
    func testHiddenSyntaxIsNoWord() {
        check(.bold, [
            ("‹[**docs**](https://x.com)›", "‹[docs](https://x.com)›"), ("‹**one**[^1]›", "‹one[^1]›"),
            ("‹**one** %%hid%%›", "‹one %%hid%%›"),
        ])
    }

    func testOnReadsTheWords() {
        let rows: [(String, Set<InlineFormat>)] = [
            ("**‹one**\n\n**two›**", [.bold]), ("‹**one**\n\ntwo›", []), ("**one ‹two›**", [.bold]),
            ("***‹one›***", [.bold, .italic]), ("‹- `one`\n- `two`›", [.code]), ("one\n‹\n›two", []), ("‹›**one**", []),
        ]
        for (marked, on) in rows {
            let (text, selection) = selected(marked)
            XCTAssertEqual(InlineFormat.applied(in: text, selection: selection), on, marked)
        }
    }

    // MARK: Links

    func testEachLineTakesItsOwnLink() {
        let rows: [(String, String?)] = [
            ("‹one\n\ntwo› three", "[one](u)\n\n[two](u)‹› three"),
            ("‹- one\n- two›", "- [one](u)\n- [two](u)‹›"),
            ("‹# One›", "# [One](u)‹›"),
            ("‹| a | b |\n| - | - |›", "| [a](u) | [b](u)‹› |\n| - | - |"),
            ("‹one\n\nsee [[Note]]›", "[one](u)‹›\n\nsee [[Note]]"),
            ("‹see [[Note]]›", nil), ("‹see <https://x.com> ok›", nil), ("```\n‹let x›\n```", nil), ("one\n‹\n›two", nil),
            ("**a ‹b** c›", "[**a b** c](u)‹›"),
        ]
        for (marked, after) in rows {
            let (text, selection) = selected(marked)
            let edit = WordsToLink(in: text, selection: selection, open: .init())?.edit(in: text) { "[\($0)](u)" }
            XCTAssertEqual(edit.map { written($0, in: text) }, after, marked)
        }
    }

    /// The pipe of a link with other words would end its cell.
    func testALinkInACellKeepsItsPipe() {
        let (text, selection) = selected("| ‹a› | b |\n| - | - |")
        let edit = WordsToLink(in: text, selection: selection, open: .init())?.edit(in: text) { "[[Note|\($0)]]" }
        XCTAssertEqual(edit.map { written($0, in: text) }, #"| [[Note\|a]]‹› | b |\#n| - | - |"#)
    }

    /// Bold twice gives the note back, whatever it held when no bold was in it.
    func testBoldTwiceGivesTheNoteBack() {
        let note = "# Title\n\nWords with *some* `code` and [[Links|links]].\n\n- one\n  - two ^ab12cd\n\n| a | b |\n| - | - |\n| c | |\n\n> said\n"
        let text = note as NSString
        for start in 0..<text.length {
            for end in start + 1...text.length {
                guard let once = InlineFormat.bold.toggle(in: text, selection: NSRange(location: start, length: end - start)) else { continue }
                let bold = text.replacingCharacters(in: once.range, with: once.text) as NSString
                guard let twice = InlineFormat.bold.toggle(in: bold, selection: once.selection) else { return XCTFail("\(start)..<\(end): stuck") }
                let back = bold.replacingCharacters(in: twice.range, with: twice.text)
                if back != note { return XCTFail("\(start)..<\(end): \(bold) then \(back)") }
            }
        }
    }

    /// Any mark over any words: they all take it or all lose it, and every
    /// other word keeps the marks it had.
    func testAnyMarkOverAnyWords() {
        var random = SeededKeys(seed: 7)
        let words = ["one", "two", "x", "`code`", "[[Note]]", "[a link](https://example.com/a_b)", "2", "end."]
        var bad: [String] = []
        for _ in 0..<4_000 {
            var line = (0..<Int.random(in: 1...6, using: &random)).map { _ in words.randomElement(using: &random)! }.joined(separator: " ") as NSString
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                let kind = InlineFormat.allCases.filter { $0 != .code }.randomElement(using: &random)!
                let starts = (0..<line.length).filter { $0 == 0 || line.character(at: $0 - 1) == 32 }, start = starts.randomElement(using: &random)!
                let ends = (start + 1...line.length).filter { $0 == line.length || line.character(at: $0) == 32 }, end = ends.randomElement(using: &random)!
                let selection = NSRange(location: start, length: end - start), wasOn = InlineFormat.applied(in: line, selection: selection).contains(kind)
                guard let edit = kind.toggle(in: line, selection: selection) else { bad.append("none: \(selection) of \(line)"); continue }
                let after = line.replacingCharacters(in: edit.range, with: edit.text) as NSString
                let step = "\(kind) \(selection) of \(line) gives \(after)"
                if InlineFormat.applied(in: after, selection: edit.selection).contains(kind) == wasOn { bad.append("not turned: " + step) }
                let old = Self.read(line, without: kind), new = Self.read(after, without: kind)
                if old != new { bad.append("others: " + step) }
                line = after
            }
        }
        XCTAssertEqual(bad.count, 0, bad.prefix(12).joined(separator: "\n"))
    }

    /// Each letter with the marks it reads in, `kind` aside.
    private static func read(_ line: NSString, without kind: InlineFormat) -> [String] {
        let marks = InlinePairs(in: NSRange(location: 0, length: line.length), of: line).marks
        return (0..<line.length).compactMap { at in
            var on: [String] = []
            for (mark, pairs) in marks {
                for pair in pairs where NSLocationInRange(at, pair.whole) {
                    guard NSLocationInRange(at, pair.words) else { return nil }
                    if mark != kind { on.append(mark.title) }
                }
            }
            return line.substring(with: NSRange(location: at, length: 1)) + on.sorted().joined()
        }
    }
}
