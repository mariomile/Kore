import XCTest
import UIKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit
@testable import Kore_Native

/// Matrix rows (bench/editor-use-cases.md) of the content areas, run on a
/// real hosted editor: Markdown round trip (MD), hidden and malformed syntax
/// (SYN), paste, copy and cut (PST), undo (UND), pickers and the format bar
/// (PCK), disk and save races (CON), content shapes (SHP), text (TXT),
/// lifecycle (LIF) and agent ink (AGT). The expected text is the spec
/// (Tauri, Craft where silent), not what native does today.
@MainActor
final class EditorContentTests: XCTestCase {
    // MARK: Helpers

    /// A note opened from `content` exactly as the file holds it (the
    /// harness text parser would eat the `|` and `[` `]` of Markdown).
    private func opened(_ content: String, page: Bool = false) -> EditorHarness {
        let h = EditorHarness("x", page: page)
        try? content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        return h
    }

    private func openedData(_ data: Data) -> EditorHarness {
        let h = EditorHarness("x")
        try? data.write(to: h.root.appendingPathComponent(h.path))
        h.reopen()
        return h
    }

    /// Leaving the note: the flush the page does, and the write it starts.
    private func settle(_ h: EditorHarness) {
        h.coordinator.flush()
        h.landed()
        EditorHarness.spin(0.15)
    }

    private func bytesEqual(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    private func at(_ h: EditorHarness, _ needle: String) -> Int {
        (h.text as NSString).range(of: needle).location
    }

    private func font(_ h: EditorHarness, _ i: Int) -> UIFont? {
        guard i >= 0, i < h.view.textStorage.length else { return nil }
        return h.view.textStorage.attribute(.font, at: i, effectiveRange: nil) as? UIFont
    }

    /// Hidden syntax is collapsed: a near-zero font, or a clear colour with a negative kern.
    private func hidden(_ h: EditorHarness, _ i: Int) -> Bool {
        guard i >= 0, i < h.view.textStorage.length else { return false }
        let attrs = h.view.textStorage.attributes(at: i, effectiveRange: nil)
        let clear = (attrs[.foregroundColor] as? UIColor).map { $0.cgColor.alpha == 0 } ?? false
        let kern = (attrs[.kern] as? CGFloat) ?? 0
        return (font(h, i)?.pointSize ?? 99) < 1 || (clear && kern < 0)
    }

    private func mono(_ h: EditorHarness, _ i: Int) -> Bool {
        font(h, i)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) ?? false
    }

    private func withPref(startWithBullet: Bool, _ body: () -> Void) {
        let key = "editor.defaultBullet"
        let old = UserDefaults.standard.object(forKey: key)
        EditorPrefs.startWithBullet = startWithBullet
        defer { if let old { UserDefaults.standard.set(old, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        body()
    }

    private func html(_ s: String) -> NSAttributedString {
        try! NSAttributedString(data: Data(s.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
    }

    private func richPasteboard(html: String, plain: String) {
        UIPasteboard.general.setItems([[UTType.html.identifier: Data(html.utf8), UTType.utf8PlainText.identifier: plain]])
    }

    private func markdownOnBoard() -> String? {
        UIPasteboard.general.data(forPasteboardType: RichText.markdownType).map { String(decoding: $0, as: UTF8.self) }
    }

    private func png() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    private func slashRow(_ h: EditorHarness, _ id: String) -> UIControl? {
        func walk(_ v: UIView) -> UIControl? {
            if let c = v as? UIControl, let found = c.accessibilityIdentifier, found == id || (id.hasSuffix("*") && found.hasPrefix(String(id.dropLast()))) { return c }
            for s in v.subviews { if let f = walk(s) { return f } }
            return nil
        }
        return walk(h.window)
    }

    private func slashPick(_ h: EditorHarness, _ id: String, _ row: String) {
        guard let control = slashRow(h, id) else { XCTFail("\(row): the slash menu has no row \(id)"); return }
        control.sendActions(for: .touchUpInside)
        EditorHarness.spin(0.02)
    }

    private func slashMenuShown(_ h: EditorHarness) -> Bool {
        h.window.subviews.contains { $0 is SlashMenu && $0.alpha > 0 }
    }

    private func note(_ path: String, _ title: String) -> NoteSummary {
        NoteSummary(path: path, title: title, preview: "", modified: .now, folder: (path as NSString).deletingLastPathComponent)
    }

    // MARK: MD: round trip

    private let everyBlock = "---\ntags: [a]\n---\n# One\n## Two\n### Three\n#### Four\n##### Five\n###### Six\nPlain paragraph\n\n- bullet\n- [ ] task\n- [x] done\n1. one\n2. two\n> quote\n> [!note] Title\n> body\n```swift\nlet a = 1\n```\n| a | b |\n|---|---|\n| 1 | 2 |\n---\n![](assets/a.png)\n![[Other]]\n"

    func testMD01_openAndCloseWritesNothing() {
        let content = "# Title\n\nbody\n- a\n"
        let h = opened(content)
        defer { h.tearDown() }
        let before = (try? FileManager.default.attributesOfItem(atPath: h.root.appendingPathComponent(h.path).path)[.modificationDate]) as? Date
        EditorHarness.spin(0.6)
        settle(h)
        let after = (try? FileManager.default.attributesOfItem(atPath: h.root.appendingPathComponent(h.path).path)[.modificationDate]) as? Date
        XCTAssertTrue(bytesEqual(h.file, content), "MD-01: file bytes unchanged, got \(h.file.debugDescription)")
        XCTAssertEqual(before, after, "MD-01: mtime untouched by a flush with no edit")
    }

    func testMD02_everyBlockRoundTripsAfterAKeystrokeAndItsUndo() {
        let h = opened(everyBlock)
        defer { h.tearDown() }
        XCTAssertTrue(bytesEqual(h.text, everyBlock), "MD-02: opens as written, got \(h.text.debugDescription)")
        h.caret(at(h, "Plain paragraph") + 5)
        h.type("x")
        XCTAssertTrue(h.text.contains("Plainx paragraph"), "MD-02: the keystroke landed")
        h.undo()
        settle(h)
        XCTAssertTrue(bytesEqual(h.text, everyBlock), "MD-02: the text after the keystroke and its undo, got \(h.text.debugDescription)")
        XCTAssertTrue(bytesEqual(h.file, everyBlock), "MD-02: the file after the keystroke and its undo, got \(h.file.debugDescription)")
    }

    func testMD03_aCharAndItsBackspaceLeaveTheFileIdentical() {
        let content = "Hello world\n\n- a\n- b\n"
        let h = opened(content)
        defer { h.tearDown() }
        h.caret(11)
        h.type("x")
        h.backspace()
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, content), "MD-03: file identical, got \(h.file.debugDescription)")
    }

    func testMD04_anEmptyFileStaysEmpty() {
        for bullet in [true, false] {
            withPref(startWithBullet: bullet) {
                let h = opened("")
                settle(h)
                XCTAssertEqual(h.file, "", "MD-04: empty stays empty (start with bullet \(bullet)), got \(h.file.debugDescription)")
                h.tearDown()
            }
        }
    }

    func testMD05_noTrailingNewlineIsKept() {
        let h = opened("a")
        defer { h.tearDown() }
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, "a"), "MD-05: opened and closed, no newline invented, got \(h.file.debugDescription)")
        h.caret(1)
        h.type("b")
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, "ab"), "MD-05: after an edit at the end the absence is kept, got \(h.file.debugDescription)")
    }

    func testMD06_crlfIsKeptAndNeverMixed() {
        let content = "a\r\nb\r\n"
        let h = opened(content)
        defer { h.tearDown() }
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, content), "MD-06: opened without an edit keeps CRLF, got \(h.file.debugDescription)")
        h.caret((h.text as NSString).length)
        h.type("c")
        h.ret()
        h.type("d")
        settle(h)
        let bare = h.file.utf8.enumerated().contains { i, byte in
            byte == 10 && (i == 0 || Array(h.file.utf8)[i - 1] != 13)
        }
        XCTAssertFalse(bare, "MD-06: a Return in a CRLF note must not mix line endings, got \(h.file.debugDescription)")
    }

    func testMD07_tabsAndSpacesAreKeptAndNewNestingUsesTheNotesUnit() {
        let tabs = "- a\n\t- b\n\t- c"
        let h = opened(tabs)
        XCTAssertTrue(bytesEqual(h.text, tabs), "MD-07: tab note opens as written")
        h.caret((h.text as NSString).length)
        h.command(.indent)
        XCTAssertEqual(h.text, "- a\n\t- b\n\t\t- c", "MD-07: a tab note nests with a tab")
        h.tearDown()
        let spaces = "- a\n    - b\n    - c"
        let g = opened(spaces)
        XCTAssertTrue(bytesEqual(g.text, spaces), "MD-07: four-space note opens as written")
        g.caret((g.text as NSString).length)
        g.command(.indent)
        XCTAssertEqual(g.text, "- a\n    - b\n        - c", "MD-07: a four-space note nests with four spaces")
        g.tearDown()
    }

    func testMD08_frontmatterOnlyWritesNothing() {
        let content = "---\ntags: [a]\n---\n"
        let h = opened(content)
        defer { h.tearDown() }
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, content), "MD-08: the seeded bullet is not saved, got \(h.file.debugDescription)")
    }

    func testMD09_crlfFrontmatterPropertyEditRewritesOnlyThatKey() {
        let content = "---\r\ntags: [a]\r\ntitle: X\r\n---\r\nbody\r\n"
        let h = opened(content)
        defer { h.tearDown() }
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, content), "MD-09: CRLF frontmatter bytes preserved on open")
        h.coordinator.transformText { NoteText.settingFrontmatter($0, key: "title", value: "Y") }
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, "---\r\ntags: [a]\r\ntitle: Y\r\n---\r\nbody\r\n"), "MD-09: only the changed key is rewritten, got \(h.file.debugDescription)")
    }

    func testMD10_oneCharacterNote() {
        let h = opened("a")
        defer { h.tearDown() }
        h.caret(0)
        h.ret()
        XCTAssertEqual(h.text, "\na", "MD-10: Return at 0 of a one-character note")
        h.undo()
        h.caret(1)
        h.backspace()
        XCTAssertEqual(h.text, "", "MD-10: Backspace to empty")
        h.type("b")
        settle(h)
        XCTAssertEqual(h.file, "b", "MD-10: retyped and saved, got \(h.file.debugDescription)")
    }

    func testMD15_16_17_18_20_unusualMarkdownIsNeverRewritten() {
        let fixtures: [(String, String, String)] = [
            ("MD-15", "- a\n* b\n+ c\n", "mixed list markers"),
            ("MD-16", "- a\n\n- b\n", "a loose list"),
            ("MD-17", "<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> branch\n", "git conflict markers"),
            ("MD-18", "{{template}} and a footnote[^1]\n\n<div>html</div>\n\n[^1]: note\n", "unknown syntax"),
            ("MD-20", "See [[Note#Head|Alias]] now\n\n| a |\n|---|\n| [[Note#Head\\|Alias]] |\n", "wikilinks with alias and heading"),
        ]
        for (id, content, what) in fixtures {
            let h = opened(content)
            XCTAssertTrue(bytesEqual(h.text, content), "\(id): \(what) opens as written, got \(h.text.debugDescription)")
            h.caret(1)
            h.type("x")
            h.backspace()
            settle(h)
            XCTAssertTrue(bytesEqual(h.file, content), "\(id): \(what) saved untouched after an unrelated edit, got \(h.file.debugDescription)")
            h.tearDown()
        }
    }

    // MARK: SYN: malformed and adjacent syntax

    func testSYN10_anUnclosedBoldIsPlainUntilClosed() {
        let h = opened("**a b\n\nplain")
        defer { h.tearDown() }
        h.caret(9)
        let base = font(h, 9)?.fontName
        XCTAssertEqual(font(h, 2)?.fontName, base, "SYN-10: an unclosed ** does not bold the text")
        XCTAssertEqual(font(h, 9)?.fontName, base, "SYN-10: no run-away bold to the end of the note")
        XCTAssertFalse(hidden(h, 0), "SYN-10: the lone stars stay visible text")
        h.caret(5)
        h.type("**")
        h.caret((h.text as NSString).length)
        XCTAssertNotEqual(font(h, 2)?.fontName, base, "SYN-10: typing the closing ** bolds it")
        XCTAssertEqual(font(h, 11)?.fontName, base, "SYN-10: the next paragraph stays plain")
    }

    func testSYN11_anUnclosedWikiLinkIsPlainAndAcceptingClosesThePair() {
        let h = opened("see [[Li")
        defer { h.tearDown() }
        h.caret(8)
        XCTAssertFalse(hidden(h, 4), "SYN-11: the open [[ is plain text, not hidden syntax")
        h.coordinator.complete(with: note("notes/Linus.md", "Linus"))
        XCTAssertEqual(h.marked, "see [[Linus]]|", "SYN-11: accepting writes the name and closes the pair")
    }

    func testSYN12_emptyAndLoneBracketsArePlainText() {
        let h = opened("a ]] b\n\n[[]] c\n\nx")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        for i in [2, 3] { XCTAssertFalse(hidden(h, i), "SYN-12: a lone ]] stays visible (index \(i))") }
        let empty = at(h, "[[]]")
        for i in empty..<(empty + 4) { XCTAssertFalse(hidden(h, i), "SYN-12: [[]] is not a link, its brackets stay visible (index \(i))") }
    }

    func testSYN13_aLoneBacktickIsPlain() {
        let h = opened("a ` b\n\nnext paragraph")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        XCTAssertFalse(mono(h, at(h, "b")), "SYN-13: text after a lone backtick is not code")
        XCTAssertFalse(mono(h, at(h, "next")), "SYN-13: code styling does not bleed to the next paragraph")
        XCTAssertFalse(hidden(h, 2), "SYN-13: the backtick stays visible")
    }

    func testSYN14_anUnterminatedFenceCodesTheRestAndEditingTheOpenerUpdatesIt() {
        let h = opened("```\ncode\nmore")
        defer { h.tearDown() }
        h.caret(0)
        XCTAssertTrue(mono(h, at(h, "more")), "SYN-14: an unterminated fence codes everything to the end")
        h.select(NSRange(location: 0, length: 3))
        h.backspace()
        XCTAssertEqual(h.text, "\ncode\nmore", "SYN-14: the opener is gone")
        XCTAssertFalse(mono(h, at(h, "more")), "SYN-14: the rest stops looking like code at once")
    }

    func testSYN15_adjacentMarksKeepTheirOwnHiddenSyntax() {
        let h = opened("**a***b*\n\nx")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        for i in [0, 1, 3, 4, 5, 7] { XCTAssertTrue(hidden(h, i), "SYN-15: star at \(i) of **a***b* is hidden") }
        for i in [2, 6] { XCTAssertFalse(hidden(h, i), "SYN-15: the words stay visible (\(i))") }
        let g = opened("**a**==b==")
        defer { g.tearDown() }
        g.select(NSRange(location: 2, length: 1))
        g.command(.format(.bold))
        XCTAssertEqual(g.text, "a==b==", "SYN-15: toggling bold does not strip the highlight next to it")
    }

    func testSYN19_boldInsideALinkTextResolvesWithoutDoubleHiding() {
        let h = opened("[**a** b](u)\n\nx")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        for i in [0, 1, 2, 4, 5, 8, 9, 10, 11] { XCTAssertTrue(hidden(h, i), "SYN-19: syntax char \(i) of [**a** b](u) is hidden") }
        XCTAssertFalse(hidden(h, 3), "SYN-19: the bold word shows")
        XCTAssertFalse(hidden(h, 6), "SYN-19: the rest of the link text shows")
        XCTAssertNotEqual(font(h, 3)?.fontName, font(h, 7)?.fontName, "SYN-19: the bold mark resolves inside the link text")
    }

    func testSYN20_aUrlWithBalancedParenthesesIsTheWholeDestination() {
        let line = "[w](https://en.wikipedia.org/wiki/Kore_(film))"
        let spot = LinkLooks.spot(in: line as NSString, at: 1)
        XCTAssertEqual(spot?.url, "https://en.wikipedia.org/wiki/Kore_(film)", "SYN-20: balanced parentheses stay in the destination")
        XCTAssertEqual(spot.map { NSMaxRange($0.range) }, (line as NSString).length, "SYN-20: the link takes the trailing ), none left as text")
    }

    func testSYN21_aBareUrlWithParenthesesIsLinkedToTheBalancedParen() {
        let line = "see https://x.io/a_(b) now."
        let spot = LinkLooks.spot(in: line as NSString, at: 8)
        XCTAssertEqual(spot?.url, "https://x.io/a_(b)", "SYN-21: linkified up to the balanced )")
        let trailing = "see https://x.io/a, and https://x.io/b."
        XCTAssertEqual(LinkLooks.spot(in: trailing as NSString, at: 8)?.url, "https://x.io/a", "SYN-21: a trailing comma is excluded")
        XCTAssertEqual(LinkLooks.spot(in: trailing as NSString, at: 28)?.url, "https://x.io/b", "SYN-21: a trailing period is excluded")
    }

    func testSYN23_escapesAreKeptOnDiskAndDoNotStyle() {
        let content = "\\*not bold\\* and \\*\\*not\\*\\*\n\nx"
        let h = opened(content)
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let base = font(h, (h.text as NSString).length - 1)?.fontName
        XCTAssertEqual(font(h, 3)?.fontName, base, "SYN-23: an escaped star does not make italic")
        XCTAssertEqual(font(h, at(h, "not\\*\\*") + 1)?.fontName, base, "SYN-23: escaped double stars do not make bold")
        h.caret(0)
        h.type("y")
        h.backspace()
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, content), "SYN-23: text unchanged on disk")
    }

    func testSYN24_anHtmlCommentNeverSwallowsFollowingText() {
        let h = opened("a <!-- x --> b\n\nafter\n\n<!--\nmulti\n-->\nlast")
        defer { h.tearDown() }
        h.caret(0)
        let base = font(h, at(h, "after"))?.fontName
        XCTAssertEqual(font(h, at(h, " b")).map { $0.fontName }, base, "SYN-24: text after the comment keeps its style")
        XCTAssertFalse(hidden(h, at(h, "after")), "SYN-24: the next paragraph is visible")
        XCTAssertFalse(hidden(h, at(h, "last")), "SYN-24: text after a multi-line comment is visible")
        XCTAssertEqual(font(h, at(h, "last"))?.fontName, base, "SYN-24: and plain")
    }

    // MARK: PST: paste, copy, cut

    func testPST01_pastePlainTextMidParagraph() {
        let h = EditorHarness("a|c")
        defer { h.tearDown() }
        h.paste("b")
        XCTAssertEqual(h.marked, "ab|c", "PST-01: pasted mid-paragraph")
        h.undo()
        XCTAssertEqual(h.text, "ac", "PST-01: one undo step takes the whole paste")
    }

    func testPST02_linesPastedInAListItemStayInIt() {
        for (start, pasted, want) in [
            ("- a|", "x\ny\nz", "- ax\n  y\n  z|"),
            ("- |", "x\ny", "- x\n  y|"),
            ("- a|b", "x\ny\n", "- ax\n  y|b"),
            ("- [ ] a|", "x\ny", "- [ ] ax\n  y|"),
            ("1. a|\n2. b", "x\ny", "1. ax\n   y|\n2. b"),
            ("- a\n  - b|", "x\ny", "- a\n  - bx\n    y|"),
            ("- a|", "x\n\ny", "- ax\n\n  y|"),
            ("- |", "- x\n  more\n- y", "- x\n  more\n- y|"),
        ] {
            let h = EditorHarness(start)
            h.paste(pasted)
            XCTAssertEqual(h.marked, want, "PST-02: \(pasted.debugDescription) on \(start.debugDescription)")
            h.undo()
            XCTAssertEqual(h.marked, start, "PST-02: one undo takes the whole paste")
            h.tearDown()
        }
        XCTAssertNil(TypingRules.pasteInItem("x\ny", line: "a", caret: 1), "PST-02: only on a list item")
        XCTAssertNil(TypingRules.pasteInItem("x\n", line: "- a", caret: 3), "PST-02: one line pastes as it is")
        XCTAssertNil(TypingRules.pasteInItem("x\ny", line: "- a", caret: 0), "PST-02: before the marker the item keeps it")
    }

    func testPST03_pasteAMarkdownListStylesAtOnce() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.paste("- a\n- b")
        XCTAssertEqual(h.text, "intro\n- a\n- b", "PST-03: the text lands as written")
        h.caret(2)
        XCTAssertTrue(hidden(h, at(h, "- a")), "PST-03: the pasted list is styled at once (marker hidden away from the caret)")
    }

    func testPST04_pasteAListIntoAnIndentedBulletKeepsTheIndent() {
        let h = opened("- a\n\t- ")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        h.paste("- x\n- y")
        XCTAssertEqual(h.text, "- a\n\t- x\n\t- y", "PST-04: the pasted lines are re-indented under the item")
    }

    func testPST05_aUrlPastedOnAnEmptyLineTakesTheSitesLook() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.paste("https://example.com/a")
        XCTAssertEqual(h.text, "intro\nhttps://example.com/a", "PST-05: a bare URL on its own line (a card)")
        XCTAssertEqual(EditorSyntax.cardURL("https://example.com/a"), "https://example.com/a", "PST-05: and that line reads as a card")
    }

    /// Right under words `---` makes a heading of them, in any Markdown app.
    func testPST05b_whatIsPastedAboveADividerStaysApartFromIt() {
        for pasted in ["words", "https://example.com/a"] {
            let h = EditorHarness("a\n\n|\n---\n")
            defer { h.tearDown() }
            h.paste(pasted)
            XCTAssertEqual(h.text, "a\n\n\(pasted)\n\n---\n", "PST-05b: a blank line stays between them")
            h.undo()
            XCTAssertEqual(h.text, "a\n\n\n---\n", "PST-05b: and one Undo takes both back")
        }
    }

    /// The format bar and a picture write on the empty line too.
    func testPST05c_whatTheBarWritesAboveADividerStaysApartFromIt() {
        let writes: [(name: String, text: String, act: (EditorHarness) -> Void)] = [
            ("link", "[[x]]", { $0.bar(.link); $0.key("x") }),
            ("bold", "**x**", { $0.bar(.bold); $0.key("x") }),
        ]
        for (note, before, after) in [("a\n\n|\n---\n", "a\n\n", "\n\n---\n"), ("- a\n|", "- a\n\n", "")] {
            for write in writes {
                let h = EditorHarness(note)
                defer { h.tearDown() }
                write.act(h)
                XCTAssertEqual(h.text, before + write.text + after, "PST-05c: \(write.name)")
            }
        }
        let h = EditorHarness("a\n\n|\n---\n")
        defer { h.tearDown() }
        h.coordinator.embedImage(Data([1]), extension: "png", in: h.view)
        XCTAssertTrue(h.text.hasPrefix("a\n\n![](") && h.text.hasSuffix(")\n\n---\n"), "PST-05c: a picture, \(h.text)")
    }

    func testPST06_aUrlPastedMidParagraphStaysPlainText() {
        let h = EditorHarness("see | now")
        defer { h.tearDown() }
        h.paste("https://example.com/a")
        XCTAssertEqual(h.text, "see https://example.com/a now", "PST-06: plain URL text, no card, no link syntax")
    }

    func testPST08_aUrlOverASelectionThatSpansLinesOrHasABracketIsPlain() {
        let h = EditorHarness("[a\nb] c")
        h.paste("https://x.io")
        XCTAssertEqual(h.text, "https://x.io c", "PST-08: a selection across lines is replaced by the URL text, no link written")
        h.tearDown()
        let g = opened("a]b c")
        g.select(NSRange(location: 0, length: 3))
        g.paste("https://x.io")
        XCTAssertEqual(g.text, "https://x.io c", "PST-08: a selection holding ] is replaced by the URL text, no link written")
        g.tearDown()
    }

    func testPST13_aWebTablePastesAsRowsNotAsCells() {
        // The board's HTML is the seam: the attributed reader has no tables on iOS.
        let md = RichText.markdown(html: "<table><tr><th>a</th><th>b</th></tr><tr><td>1</td><td>2</td></tr></table>") ?? ""
        XCTAssertFalse(md.contains("<"), "PST-13: no markup blob, got \(md.debugDescription)")
        XCTAssertTrue(md.contains("| a | b |") || md.contains("a\tb"), "PST-13: a GFM table or tab-separated rows, got \(md.debugDescription)")
        XCTAssertTrue(md.contains("| 1 | 2 |") || md.contains("1\t2"), "PST-13: the second row stays a row, got \(md.debugDescription)")
    }

    func testPST14_aWebCodeSnippetPastesAsAFencedBlock() {
        let md = RichText.markdown(from: html("<pre><code>let a = 1\nlet b = 2</code></pre>"))
        XCTAssertEqual(md, "```\nlet a = 1\nlet b = 2\n```", "PST-14: a pre block becomes a fenced block")
    }

    func testPST17_anImagePastedMidLineGetsItsOwnLine() {
        let h = EditorHarness("ab|cd")
        defer { h.tearDown() }
        UIPasteboard.general.image = UIImage(data: png())
        h.view.paste(nil)
        EditorHarness.spin(0.05)
        let ok = h.text.range(of: #"^ab\n!\[\]\(assets/pasted-\d+\.png\)\ncd$"#, options: .regularExpression) != nil
        XCTAssertTrue(ok, "PST-17: the embed sits on its own line and the text stays whole, got \(h.text.debugDescription)")
    }

    func testPST18_anAssetPathWithSpacesIsStoredWithPercent20() {
        let h = EditorHarness("|")
        defer { h.tearDown() }
        try? FileManager.default.createDirectory(at: h.root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        try? "{\"attachmentFolderPath\": \"my files\"}".write(to: h.root.appendingPathComponent(".obsidian/app.json"), atomically: true, encoding: .utf8)
        h.caret(0)
        h.select(NSRange(location: 0, length: h.view.textStorage.length))
        h.backspace()
        UIPasteboard.general.image = UIImage(data: png())
        h.view.paste(nil)
        EditorHarness.spin(0.05)
        XCTAssertTrue(h.text.contains("![](my%20files/pasted-"), "PST-18: the path is stored with %20, got \(h.text.debugDescription)")
    }

    func testPST19_aFailedAssetWriteLeavesTheTextAlone() {
        let h = EditorHarness("ab|cd")
        defer { h.tearDown() }
        try? "in the way".write(to: h.root.appendingPathComponent("assets"), atomically: true, encoding: .utf8)
        UIPasteboard.general.image = UIImage(data: png())
        h.view.paste(nil)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.marked, "ab|cd", "PST-19: text unchanged, no ![]() stub")
    }

    func testPST23_aCopiedItemWithChildrenPastesWithItsNesting() {
        let h = opened("- a\n\t- b\n- c\n")
        defer { h.tearDown() }
        h.select(NSRange(location: 0, length: 9))
        h.copy()
        XCTAssertEqual(markdownOnBoard(), "- a\n\t- b\n", "PST-23: the clipboard has the item and its child with their indent")
        h.caret((h.text as NSString).length)
        h.view.paste(nil)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "- a\n\t- b\n- c\n- a\n\t- b\n", "PST-23: pasted elsewhere it keeps the nesting")
    }

    func testPST24_cutRemovesCopiesAndUndoesInOneStep() {
        let h = EditorHarness("a [b] c")
        defer { h.tearDown() }
        h.cut()
        XCTAssertEqual(h.text, "a  c", "PST-24: the text is removed")
        XCTAssertEqual(h.pasteboard, "b", "PST-24: the clipboard holds it")
        h.undo()
        XCTAssertEqual(h.marked, "a [b] c", "PST-24: one undo restores it with its selection")
    }

    func testPST25_cutAcrossHiddenSyntaxPutsTheMarkdownOnTheClipboard() {
        let h = opened("[a **b** c]")
        defer { h.tearDown() }
        h.select(NSRange(location: 0, length: (h.text as NSString).length))
        h.cut()
        XCTAssertEqual(markdownOnBoard(), "[a **b** c]", "PST-25: the clipboard holds the Markdown with its stars")
    }

    func testPST26_cuttingTheLastLineAddsNoBlankLines() {
        let h = EditorHarness("a\n[b]")
        defer { h.tearDown() }
        h.cut()
        XCTAssertTrue(h.text == "a" || h.text == "a\n", "PST-26: no trailing blank growth, got \(h.text.debugDescription)")
        XCTAssertEqual(h.view.selectedRange.location, (h.text as NSString).length, "PST-26: the caret ends at the end of the text")
    }

    func testPST27_pasteIntoACodeFenceIsPlainText() {
        let h = opened("```\n\n```")
        defer { h.tearDown() }
        h.caret(4)
        richPasteboard(html: "<p><b>bold</b> <i>text</i></p>", plain: "bold text")
        h.view.paste(nil)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "```\nbold text\n```", "PST-27: plain text in code, no rich-text Markdown conversion")
    }

    /// The caret never stands in the hidden properties, so a paste there goes
    /// where the note's text starts, and one undo takes it back.
    func testPST28_aPasteNeverEntersTheProperties() {
        for (note, pasted, want) in [
            ("---\na: 1\n|\n---\nbody", "---", "---\na: 1\n\n---\n---|body"),
            ("---\ntags:\n  - a|\n---\nBody\n", "b\nc", "---\ntags:\n  - a\n---\nb\nc|Body\n"),
        ] {
            let h = EditorHarness(note)
            defer { h.tearDown() }
            let before = h.text
            h.paste(pasted)
            XCTAssertEqual(h.marked, want, "PST-28: the text starts with it")
            XCTAssertEqual(h.coordinator.styler.needsFullRestyle, false, "PST-28: the blocks below were restyled for the new line")
            h.undo()
            XCTAssertEqual(h.text, before, "PST-28: one undo takes the whole paste")
        }
    }

    // MARK: UND

    func testUND03_undoAfterLeavingAnEmptyBullet() {
        let h = EditorHarness("- |")
        defer { h.tearDown() }
        h.ret()
        XCTAssertEqual(h.marked, "|", "UND-03: Return on an empty bullet leaves the list")
        h.undo()
        XCTAssertEqual(h.marked, "- |", "UND-03: undo restores the empty bullet")
    }

    func testUND04_undoAfterBackspaceRemovedAListMarker() {
        let h = EditorHarness("- |a")
        defer { h.tearDown() }
        h.backspace()
        XCTAssertEqual(h.marked, "|a", "UND-04: Backspace removes the marker")
        h.undo()
        XCTAssertEqual(h.marked, "- |a", "UND-04: the marker is back, caret where it was")
    }

    func testUND05_undoAfterIndentTakesTheChildrenBackToo() {
        let h = EditorHarness("- a\n- b|\n\t- c")
        defer { h.tearDown() }
        h.command(.indent)
        XCTAssertEqual(h.text, "- a\n\t- b\n\t\t- c", "UND-05: indent moves the item and its children")
        h.undo()
        XCTAssertEqual(h.marked, "- a\n- b|\n\t- c", "UND-05: undo restores both and the caret")
    }

    func testUND06_undoAfterABlockMoveIsOneStep() {
        let h = EditorHarness("- a\n- b|")
        defer { h.tearDown() }
        h.command(.moveUp)
        XCTAssertEqual(h.text, "- b\n- a", "UND-06: the item moved up")
        h.undo()
        XCTAssertEqual(h.text, "- a\n- b", "UND-06: one undo puts it back")
    }

    func testUND10_undoAfterATagPickGoesBackToTheTypedQuery() {
        let h = EditorHarness("#at|")
        defer { h.tearDown() }
        h.coordinator.completeTag("atlas")
        XCTAssertEqual(h.text, "#atlas ", "UND-10: the tag is written")
        h.undo()
        XCTAssertEqual(h.marked, "#at|", "UND-10: back to the typed query")
    }

    func testUND11_undoAfterTheBarsBoldRestoresTheSelection() {
        let h = EditorHarness("a [word] b")
        defer { h.tearDown() }
        h.bar(.bold)
        XCTAssertEqual(h.text, "a **word** b", "UND-11: bold written")
        h.undo()
        XCTAssertEqual(h.marked, "a [word] b", "UND-11: stars removed, selection restored")
    }

    func testUND14_undoAfterARichPasteRemovesItInOneStep() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        richPasteboard(html: "<h2>Packing</h2><ul><li><b>Passport</b></li><li>Charger</li></ul>", plain: "Packing")
        h.view.paste(nil)
        EditorHarness.spin(0.05)
        XCTAssertTrue(h.text.contains("## Packing"), "UND-14: the rich paste became Markdown, got \(h.text.debugDescription)")
        h.undo()
        XCTAssertEqual(h.text, "intro\n", "UND-14: the whole paste is gone in one undo")
    }

    func testUND15_undoAfterPastingAnImageRemovesTheEmbedLine() {
        let h = EditorHarness("ab|cd")
        defer { h.tearDown() }
        UIPasteboard.general.image = UIImage(data: png())
        h.view.paste(nil)
        EditorHarness.spin(0.05)
        XCTAssertTrue(h.text.contains("!["), "UND-15: embedded")
        h.undo()
        XCTAssertEqual(h.text, "abcd", "UND-15: the embed line is removed")
    }

    func testUND17_undoAfterCutBringsTheTextBackWithItsSelection() {
        let h = EditorHarness("a [b] c")
        defer { h.tearDown() }
        h.cut()
        h.undo()
        XCTAssertEqual(h.marked, "a [b] c", "UND-17: text back with the selection")
    }

    func testUND19_undoAfterAnExternalReloadDoesNothing() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.type("b")
        h.save()
        h.diskChange("another writer\n")
        XCTAssertEqual(h.text, "another writer\n", "UND-19: the reload showed the new text")
        h.undo()
        XCTAssertEqual(h.text, "another writer\n", "UND-19: the stack was cleared, undo does nothing")
    }

    func testUND20_21_redoReappliesAndANewEditClearsIt() {
        let h = EditorHarness("- a|")
        defer { h.tearDown() }
        h.ret()
        XCTAssertEqual(h.marked, "- a\n- |", "UND-20: Return continued the list")
        h.undo()
        XCTAssertEqual(h.marked, "- a|", "UND-20: undone")
        h.redo()
        XCTAssertEqual(h.marked, "- a\n- |", "UND-20: redo reapplies exactly, caret at the redo target")
        h.undo()
        h.type("x")
        h.redo()
        XCTAssertEqual(h.marked, "- ax|", "UND-21: a new edit clears redo, no stale list op")
    }

    // MARK: PCK

    func testPCK02_slashOpensAtAWordBoundaryOnly() {
        let h = EditorHarness("|")
        defer { h.tearDown() }
        h.type("a /")
        XCTAssertTrue(slashMenuShown(h), "PCK-02: a slash after a space opens the menu")
        let g = EditorHarness("|")
        defer { g.tearDown() }
        g.type("a/b")
        XCTAssertFalse(slashMenuShown(g), "PCK-02: a slash inside a word does not open it")
    }

    func testPCK05_aBlockCommandAfterTextAppliesToTheLine() {
        let h = EditorHarness("intro\nabc |")
        defer { h.tearDown() }
        h.type("/todo")
        slashPick(h, "slash.todo", "PCK-05")
        XCTAssertEqual(h.text.trimmingCharacters(in: .whitespaces), "intro\n- [ ] abc", "PCK-05: the prefix is applied to the line, /todo removed, text kept, got \(h.text.debugDescription)")
    }

    func testPCK06_slashNumberedUsesTheNextNumber() {
        let h = EditorHarness("1. a\n|")
        defer { h.tearDown() }
        h.type("/numbered")
        slashPick(h, "slash.numbered", "PCK-06")
        XCTAssertEqual(h.text, "1. a\n2. ", "PCK-06: the next number")
    }

    func testPCK07_slashCodeBlockOpensAFenceWithTheCaretInside() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.type("/code")
        slashPick(h, "slash.code", "PCK-07")
        XCTAssertEqual(h.text, "intro\n```\n\n```", "PCK-07: a fence with its closing fence")
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 10, length: 0), "PCK-07: the caret sits on the empty line inside")
    }

    func testPCK40_slashMathOpensAFormulaWithTheCaretInside() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.type("/math")
        slashPick(h, "slash.math", "PCK-40")
        XCTAssertEqual(h.marked, "intro\n```math\n|\n```", "PCK-40: a math fence, the caret on the empty line inside")
    }

    func testPCK41_slashAttachFileEmbedsTheFilesWhereTheSlashWas() throws {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.type("/attach")
        XCTAssertNotNil(slashRow(h, "slash.file"), "PCK-41: the menu offers Attach file")
        h.backspace(7)
        let picked = h.root.appendingPathComponent("picked", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        let urls = ["plan #2.pdf", "notes.zip"].map { picked.appendingPathComponent($0) }
        for url in urls { try Data("file".utf8).write(to: url) }
        h.coordinator.attach(urls)
        let deadline = Date().addingTimeInterval(2)
        while !h.text.contains("notes.zip"), Date() < deadline { EditorHarness.spin(0.01) }
        XCTAssertEqual(h.text, "intro\n![[plan -2.pdf]]\n![[notes.zip]]\n", "PCK-41: one embed a line, no name that breaks its link")
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.root.appendingPathComponent("assets/plan -2.pdf").path), "PCK-41: the file is in the vault")
        h.undo()
        XCTAssertEqual(h.text, "intro\n", "PCK-41: one undo takes them back")
    }

    /// Tauri's card titles a PDF with the words its line gives it.
    func testAPdfCardCarriesTheNameItsLineGivesIt() {
        let h = opened("intro\n\n![Spring works](docs/report.pdf)\n\n![[docs/plan.pdf]]\n")
        defer { h.tearDown() }
        h.caret(0)
        func title(_ needle: String) -> String? {
            guard case .pdf(let title, _, _)? = (h.view.textStorage.attribute(.koreBlock, at: at(h, needle), effectiveRange: nil) as? EmbedBlock)?.kind else { return nil }
            return title
        }
        XCTAssertEqual(title("![Spring"), "Spring works")
        XCTAssertEqual(title("![[docs"), "plan")
    }

    /// The formula's card, measured by KaTeX in its web view.
    func testSYN30_aMathFenceDrawsItsFormula() {
        let h = opened("intro\n\n```math\nx^2\n```\n\n```math\n```\n")
        defer { h.tearDown() }
        h.caret(0)
        let spec = (h.view.textStorage.attribute(.koreBlock, at: at(h, "```math"), effectiveRange: nil) as? EmbedBlock)?.web
        XCTAssertEqual(spec?.source, .math("x^2\n"), "SYN-30: the fence is a formula's card")
        let empty = (h.text as NSString).range(of: "```math", options: .backwards).location
        XCTAssertNil(h.view.textStorage.attribute(.koreBlock, at: empty, effectiveRange: nil), "SYN-30: an empty one keeps its source")
        XCTAssertNotNil(Bundle.main.url(forResource: "katex.min", withExtension: "js"), "SYN-30: KaTeX ships with the app")
        guard let key = spec?.key else { return }
        // A Mac under load can take 16 s to start the card's web process; it draws at once after that.
        let deadline = Date().addingTimeInterval(60)
        while WebEmbeds.heights[key] == nil, Date() < deadline { EditorHarness.spin(0.05) }
        XCTAssertGreaterThan(WebEmbeds.heights[key] ?? 0, 2 * Tokens.space3, "SYN-30: the card reports the drawn formula's height")
        h.caret(at(h, "x^2"))
        XCTAssertNil(h.view.textStorage.attribute(.koreBlock, at: at(h, "```math"), effectiveRange: nil), "SYN-30: only the source while it is written")
    }

    /// The card an ` ```embed ` fence's first line carries, as a placeholder row.
    private func embedRow(_ h: EditorHarness, _ needle: String) -> (icon: String, title: String, tap: EmbedBlock.Tap?)? {
        guard let block = h.view.textStorage.attribute(.koreBlock, at: at(h, needle), effectiveRange: nil) as? EmbedBlock,
              case .placeholder(let icon, let title, _, let tap) = block.kind else { return nil }
        return (icon, title, tap)
    }

    /// Tauri's embedded-media.tsx: nothing remote in a private note, a lock row instead.
    func testSYN31_aPrivateNoteLocksItsEmbedFences() {
        let h = opened("---\nprivate: true\n---\n# Secret\n\n```embed\n<div>widget</div>\n```\n\n```embed\nhttps://example.com/page\n```\n\nend\n")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let html = embedRow(h, "```embed\n<div>")
        XCTAssertEqual(html?.icon, "Lock", "SYN-31: the HTML fence is a lock row")
        XCTAssertNil(html?.tap, "SYN-31: with nothing to show")
        let url = embedRow(h, "```embed\nhttps")
        XCTAssertEqual(url?.icon, "Lock", "SYN-31: the link fence is a lock row too")
        XCTAssertNil(h.view.textStorage.attribute(.koreLinkCard, at: at(h, "```embed\nhttps"), effectiveRange: nil), "SYN-31: no page card")
    }

    /// Pasting an address, or an X post, into a private note sends nothing out.
    func testAPrivateNoteAsksTheWebNothingAboutAPastedAddress() {
        for (yaml, asks) in [("private: true", false), ("tags: x", true)] {
            let address = "https://nowhere.invalid/\(UUID().uuidString)"
            let h = opened("---\n\(yaml)\n---\nWords\n\n")
            defer { h.tearDown() }
            h.caret((h.text as NSString).length)
            h.paste(address)
            XCTAssertTrue(h.text.contains(address), h.text.debugDescription)
            XCTAssertEqual(LinkPreviews.shared.asked(address), asks, yaml)
        }
    }

    /// Tauri's EmbeddedLinkCard: until the page's preview arrives (or when it
    /// never does) the link fence is a compact row naming the address, never code.
    func testSYN32_aLinkFenceWithoutItsPreviewIsACompactRow() {
        let h = opened("intro\n\n```embed\nhttps://nowhere.invalid/some/page\n```\n\nend\n")
        defer { h.tearDown() }
        h.caret(0)
        let row = embedRow(h, "```embed")
        XCTAssertEqual(row?.icon, "Globe", "SYN-32: a compact row with the web glyph")
        XCTAssertEqual(row?.title, "nowhere.invalid/some/page", "SYN-32: the address, readable")
        XCTAssertEqual(row?.tap, .web("https://nowhere.invalid/some/page"), "SYN-32: a tap opens the page")
    }

    /// Make private in the note's menu, with the note open: a shown embed leaves the page.
    func testSYN33_aNoteMadePrivateWhileOpenLocksItsEmbeds() {
        let h = opened("---\nprivate: false\n---\n# Note\n\n```embed\n<div>widget</div>\n```\n\nend\n")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        guard case .show(let key) = embedRow(h, "```embed")?.tap else { return XCTFail("SYN-33: a row with Show") }
        h.coordinator.shown.insert(key)
        h.coordinator.restyleEmbeds()
        XCTAssertNil(embedRow(h, "```embed"), "SYN-33: shown, the row is its frame")
        h.view.edit((h.text as NSString).range(of: "false"), "true")
        h.coordinator.textViewDidChange(h.view)
        settle(h)
        XCTAssertEqual(embedRow(h, "```embed")?.icon, "Lock", "SYN-33: a lock row at once")
        h.view.edit((h.text as NSString).range(of: "true"), "false")
        h.coordinator.textViewDidChange(h.view)
        settle(h)
        XCTAssertEqual(embedRow(h, "```embed")?.tap, .show(key), "SYN-33: public again, it asks again")
    }

    /// Sync turns the note private and back: the embed asks again.
    func testSYN35_privacyFromDiskResetsShow() {
        let note = "# Note\n\n```embed\n<div>widget</div>\n```\n\nend\n"
        let h = opened(note)
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        guard case .show(let key) = embedRow(h, "```embed")?.tap else { return XCTFail("SYN-35: a row with Show") }
        h.coordinator.shown.insert(key)
        h.coordinator.restyleEmbeds()
        h.diskChange("---\nprivate: true\n---\n" + note)
        XCTAssertEqual(embedRow(h, "```embed")?.icon, "Lock", "SYN-35: locked")
        h.diskChange(note)
        XCTAssertEqual(embedRow(h, "```embed")?.tap, .show(key), "SYN-35: public again, it asks again")
    }

    func testSYN36_showOnOneOfTwoEqualFencesLeavesTheOther() {
        let fence = "```embed\n<div>widget</div>\n```"
        let h = opened("intro\n\n\(fence)\n\nbetween\n\n\(fence)\n\nend\n")
        defer { h.tearDown() }
        h.caret(0)
        guard case .show(let key) = embedRow(h, "```embed")?.tap else { return XCTFail("SYN-36: a row with Show") }
        h.coordinator.shown.insert(key)
        h.coordinator.restyleEmbeds()
        let last = (h.text as NSString).range(of: "```embed", options: .backwards).location
        let other = h.view.textStorage.attribute(.koreBlock, at: last, effectiveRange: nil) as? EmbedBlock
        XCTAssertNil(embedRow(h, "```embed"), "SYN-36: the first is its frame")
        XCTAssertNil(other?.web, "SYN-36: nothing loads in the second")
        XCTAssertEqual(other?.tap?.isShow, true, "SYN-36: it still asks")
    }

    /// A drawn card has a button over it: VoiceOver finds Show and presses it.
    func testSYN37_showCanBePressedWithoutAFinger() {
        let h = opened("intro\n\n```embed\n<div>widget</div>\n```\n\nend\n")
        defer { h.tearDown() }
        h.caret(0)
        func button() -> DrawnCardButton? {
            h.view.setNeedsLayout()
            h.view.layoutIfNeeded()
            return h.view.subviews.compactMap { $0 as? DrawnCardButton }.first
        }
        XCTAssertEqual(button()?.accessibilityLabel, "Show HTML embed", "SYN-37: Show has a name")
        XCTAssertEqual(button()?.accessibilityActivate(), true)
        XCTAssertNotNil((h.view.textStorage.attribute(.koreBlock, at: at(h, "```embed"), effectiveRange: nil) as? EmbedBlock)?.web, "SYN-37: the embed runs")
        XCTAssertNil(button(), "SYN-37: the button leaves with its row")
    }

    /// A page shows its bullet under the caret: no button over the words being written.
    func testSYN38_aCardsButtonLeavesWhileItsSourceIsWritten() {
        let h = opened("intro\n\n- A page ^page-abc123\n\nend\n")
        defer { h.tearDown() }
        func labels() -> [String?] {
            h.view.setNeedsLayout()
            h.view.layoutIfNeeded()
            return h.view.subviews.compactMap { ($0 as? DrawnCardButton)?.accessibilityLabel }
        }
        h.caret(0)
        XCTAssertEqual(labels(), ["A page"], "SYN-38")
        h.caret(at(h, "A page") + 2)
        XCTAssertEqual(labels(), [], "SYN-38: its source is on the page")
        h.caret(0)
        XCTAssertEqual(labels(), ["A page"], "SYN-38: the card is back")
    }

    /// Tauri's iframe card: Show loads the pasted page in a frame it can't leave.
    func testAPastedIframesPageRunsInASandbox() throws {
        let h = opened("intro\n\n<iframe src=\"https://nowhere.invalid/map\" title=\"Harbour map\"></iframe>\n\nend\n")
        defer { h.tearDown() }
        h.caret(0)
        h.view.layoutIfNeeded()
        let show = try XCTUnwrap(h.view.subviews.compactMap { $0 as? DrawnCardButton }.first, "a row with Show")
        XCTAssertFalse(h.view.subviews.contains { $0 is WebCard }, "nothing loads before Show")
        XCTAssertTrue(show.accessibilityActivate())
        var sandbox: String?, state = "none", fault: String?, html = "none"
        let deadline = Date().addingTimeInterval(60)
        while sandbox == nil, Date() < deadline {
            let card = h.view.subviews.first { $0 is WebCard }
            let web = card?.subviews.compactMap { $0 as? WKWebView }.first
            state = "\(card?.frame ?? .null), \(web?.url?.absoluteString ?? "no page"), loading \(web?.isLoading ?? false)"
            web?.evaluateJavaScript("document.querySelector('iframe[src=\"https://nowhere.invalid/map\"]').sandbox.value") { value, error in sandbox = value as? String; fault = error.map { "\($0)" } }
            web?.evaluateJavaScript("document.documentElement.outerHTML") { value, _ in html = value as? String ?? "none" }
            EditorHarness.spin(0.1)
        }
        let allowed = try XCTUnwrap(sandbox, "the page is in a frame: card \(state), \(fault ?? "no error"), page \(html)").split(separator: " ")
        XCTAssertTrue(allowed.contains("allow-scripts"))
        XCTAssertFalse(allowed.contains { $0.hasPrefix("allow-top-navigation") }, "the page can't take the card elsewhere")
    }

    func testSYN34_twoDiagramsWithTheSameTextAreBothDrawn() {
        let fence = "```mermaid\nflowchart LR\n  A --> B\n```"
        let h = opened("intro\n\n\(fence)\n\nbetween\n\n\(fence)\n\nend\n")
        defer { h.tearDown() }
        h.caret(0)
        func cards() -> [UIView] { h.view.subviews.filter { $0 is WebCard } }
        let deadline = Date().addingTimeInterval(10)
        while cards().count < 2, Date() < deadline { EditorHarness.spin(0.05) }
        XCTAssertEqual(cards().count, 2, "SYN-34: a card for each")
        XCTAssertEqual(Set(cards().map(\.frame.minY)).count, 2, "SYN-34: each in its own place")
    }

    func testPCK08_slashTableInsertsAGFMTableWithTheCaretInTheFirstCell() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.type("/table")
        slashPick(h, "slash.table", "PCK-08")
        XCTAssertTrue(h.text.contains("| Column 1 | Column 2 |\n| --- | --- |\n|  |  |"), "PCK-08: a GFM table, got \(h.text.debugDescription)")
        let first = (h.text as NSString).range(of: "| Column 1 |")
        XCTAssertTrue(NSLocationInRange(h.view.selectedRange.location, first), "PCK-08: the caret is in the first cell, got \(h.view.selectedRange)")
    }

    func testPCK09_slashCalloutWritesTheKindTemplate() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.type("/callout")
        guard let id = (0..<1).compactMap({ _ in slashRow(h, "slash.callout*")?.accessibilityIdentifier }).first else {
            XCTFail("PCK-09: no callout rows in the slash menu"); return
        }
        slashPick(h, id, "PCK-09")
        XCTAssertTrue(h.text.hasSuffix("\n> [!NOTE]\n> "), "PCK-09: a > [!KIND] template, got \(h.text.debugDescription)")
        XCTAssertEqual(h.view.selectedRange.location, (h.text as NSString).length, "PCK-09: the caret on the callout body")
    }

    func testPCK10_slashDateAndNowInsertTodayAndTheTime() {
        let h = EditorHarness("intro\n|")
        defer { h.tearDown() }
        h.type("/date")
        slashPick(h, "slash.date", "PCK-10")
        let day = ((h.vault.todayPath() as NSString).lastPathComponent as NSString).deletingPathExtension
        XCTAssertTrue(h.text.contains(day), "PCK-10: today's date is inserted, got \(h.text.debugDescription)")
        h.ret()
        h.type("/now")
        slashPick(h, "slash.now", "PCK-10")
        XCTAssertTrue(h.text.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil, "PCK-10: a time is inserted, got \(h.text.debugDescription)")
    }

    func testPCK15_aSlashFilterWithNoResultHidesTheMenuAndKeepsTheText() {
        let h = EditorHarness("|")
        defer { h.tearDown() }
        h.type("/zzzz")
        EditorHarness.spin(0.2)
        XCTAssertFalse(slashMenuShown(h), "PCK-15: the menu hides")
        XCTAssertEqual(h.text, "- /zzzz", "PCK-15: the typed text stays")
    }

    func testLinkPickerLooksUpNotesOncePerUpdate() {
        var queries: [String] = []
        let host = PickerHost("see [[Atlas|", notes: []) { queries.append($0) }
        defer { host.tearDown() }
        queries.removeAll()
        host.coordinator.textViewDidChange(host.view)
        XCTAssertEqual(queries, ["Atlas"])
    }

    func testPCK17_returnWhileTheLinkPickerOffersANoteIsNotAListReturn() {
        let host = PickerHost("- [[At|", notes: [note("notes/Atlas.md", "Atlas")])
        defer { host.tearDown() }
        host.ret()
        XCTAssertFalse(host.text.contains("\n- "), "PCK-17: Return with chips on offer picks or closes, it does not start a new item, got \(host.text.debugDescription)")
    }

    func testPCK18_aPickFromTwoFoldersWritesTheUnambiguousPath() {
        // The store's notes are the picker's seam (suggest), as in the app.
        let h = PickerHost("see [[Ad|", notes: [note("people/Ada.md", "Ada"), note("work/Ada.md", "Ada")])
        defer { h.tearDown() }
        h.coordinator.complete(with: note("people/Ada.md", "Ada"))
        XCTAssertEqual(h.text, "see [[people/Ada]]", "PCK-18: two notes named Ada, the link names its folder")
    }

    func testPCK22_aHeadingHashIsNotATagQuery() {
        let h = EditorHarness("|")
        defer { h.tearDown() }
        h.select(NSRange(location: 0, length: h.view.textStorage.length))
        h.backspace()
        h.type("# ")
        h.coordinator.completeTag("atlas")
        XCTAssertEqual(h.text, "# ", "PCK-22: `# ` is a heading, the tag picker is not open")
        h.type("a")
        h.coordinator.completeTag("atlas")
        XCTAssertEqual(h.text, "# a", "PCK-22: text in a heading is not a tag query")
        let g = EditorHarness("x #at|")
        defer { g.tearDown() }
        g.coordinator.completeTag("atlas")
        XCTAssertEqual(g.text, "x #atlas ", "PCK-22: control, a real tag query completes")
    }

    func testPCK24_anAtInAnEmailAddressOpensNoPicker() {
        let h = EditorHarness("mail a@b|")
        defer { h.tearDown() }
        h.coordinator.completeMention(with: note("notes/Bob.md", "Bob"))
        XCTAssertEqual(h.text, "mail a@b", "PCK-24: no @ picker inside an address")
        let g = EditorHarness("ask @bo|")
        defer { g.tearDown() }
        g.coordinator.completeMention(with: note("notes/Bob.md", "Bob"))
        XCTAssertEqual(g.text, "ask [[Bob]]", "PCK-24: control, a real mention completes")
    }

    func testPCK28_boldOnAHeadingWritesTheStarsAfterThePrefix() {
        let h = EditorHarness("## [Title]")
        defer { h.tearDown() }
        h.bar(.bold)
        XCTAssertEqual(h.text, "## **Title**", "PCK-28: stars after the prefix, never before it")
    }

    // MARK: CON

    func testCON02_typingDuringASaveNeverLeavesAHalfText() {
        let h = EditorHarness("s|")
        defer { h.tearDown() }
        h.type("a")
        h.coordinator.flush()
        h.type("b")
        var seen = Set<String>()
        let end = Date().addingTimeInterval(1.2)
        while Date() < end { seen.insert(h.file); EditorHarness.spin(0.005) }
        XCTAssertTrue(seen.isSubset(of: ["s", "sa", "sab"]), "CON-02: the file only ever holds a whole text, saw \(seen)")
        XCTAssertEqual(h.file, "sab", "CON-02: the keystroke during the save is in the final file")
    }

    func testCON05_aCloudChangeWhileTypingLandsBoth() {
        let h = EditorHarness("a|\nb")
        defer { h.tearDown() }
        h.save()
        h.type("X")
        h.diskChange("a\nB")
        XCTAssertEqual(h.marked, "aX|\nB", "CON-05: both land, the caret keeps its place")
        h.save()
        XCTAssertEqual(h.file, "aX\nB", "CON-05: and both are saved")
    }

    func testCON06_aCloudChangeOnTheTypedLineKeepsBothVersions() {
        let h = EditorHarness("a|\nb")
        defer { h.tearDown() }
        h.save()
        h.type("X")
        h.diskChange("aY\nb")
        h.save()
        // As Tauri (NoteConflictBanner): mine is saved, theirs waits for a
        // choice, never in a copy on disk. Keep both puts them in, mine first,
        // each on its own line.
        XCTAssertEqual(h.file, "aX\nb", "CON-06: mine is saved, got \(h.file.debugDescription)")
        XCTAssertTrue(h.coordinator.chrome.clash, "CON-06: the clash prompt shows")
        let copies = (try? FileManager.default.contentsOfDirectory(atPath: h.root.appendingPathComponent("notes").path)) ?? []
        XCTAssertEqual(copies.count, 1, "CON-06: no conflict copy, got \(copies)")
        h.coordinator.resolveClash(.both)
        h.save()
        XCTAssertEqual(h.file, "aX\naY\nb", "CON-06: Keep both, mine first, got \(h.file.debugDescription)")
        XCTAssertFalse(h.coordinator.chrome.clash, "CON-06: the prompt goes away")
    }

    func testCON07_aChangeWithNoTypingReloadsInPlace() {
        let h = EditorHarness("a\nb\nc")
        defer { h.tearDown() }
        h.caret(3)
        h.diskChange("a\nB\nc")
        XCTAssertEqual(h.marked, "a\nB|\nc", "CON-07: reloaded, caret kept")
    }

    /// Another device writes while the caret waits: it stays by its words, and never lands inside an emoji.
    func testCON07_theCaretStaysByItsWordsWhenAnotherWriterChangesTheNote() {
        let h = EditorHarness("one\ntwo\nthree")
        defer { h.tearDown() }
        h.caret(7)
        h.diskChange("one\nadded above\ntwo\nthree")
        XCTAssertEqual(h.marked, "one\nadded above\ntwo|\nthree", "CON-07: a line added above")
        h.diskChange("one\nadded above\ntwo\nthree\nadded below")
        XCTAssertEqual(h.marked, "one\nadded above\ntwo|\nthree\nadded below", "CON-07: a line added below")
        h.caret(2)
        h.diskChange("o\u{1F600}\nadded above\ntwo")
        h.type("x")
        XCTAssertTrue(h.text.contains("\u{1F600}"), "CON-07: the emoji under the caret stays whole, got \(h.text.debugDescription)")
    }

    func testCON08_aTouchWithIdenticalContentIsIgnored() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.type("b")
        h.save()
        XCTAssertTrue(h.view.undoManager?.canUndo ?? false, "CON-08: setup, there is something to undo")
        h.diskChange(h.text)
        XCTAssertTrue(h.view.undoManager?.canUndo ?? false, "CON-08: no reload happened (the undo stack survives)")
        XCTAssertEqual(h.marked, "ab|", "CON-08: text and caret untouched")
    }

    func testCON10_anExternalDeletionDoesNotWriteTheFileBack() {
        withPref(startWithBullet: false) {
            let h = EditorHarness("hello|")
            h.save()
            try? FileManager.default.removeItem(at: h.root.appendingPathComponent(h.path))
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: h.path)
            EditorHarness.spin(1.1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: h.root.appendingPathComponent(h.path).path), "CON-10: the deleted file is not written back")
            XCTAssertEqual(h.text, "", "CON-10: the page reads as empty, got \(h.text.debugDescription)")
            h.tearDown()
        }
    }

    func testCON11_aRetiredEditorSavesFirstAndStopsWriting() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.type("b")
        NotificationCenter.default.post(name: .koreRetireEditor, object: h.path)
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.file, "ab", "CON-11: the retire flushed what was typed")
        h.type("c")
        EditorHarness.spin(1.1)
        XCTAssertEqual(h.file, "ab", "CON-11: nothing writes to the old path after retire")
        NotificationCenter.default.post(name: .koreRetireEditor, object: h.path, userInfo: ["revive": true])
        h.type("d")
        h.save()
        XCTAssertEqual(h.file, "abcd", "CON-11: revived after a failed move, it writes again")
    }

    func testCON12_selectAllDeleteSavesEmptyOnceAndUndoRestores() {
        withPref(startWithBullet: false) {
            let h = EditorHarness("a\nb|")
            h.select(NSRange(location: 0, length: h.view.textStorage.length))
            h.backspace()
            h.save()
            XCTAssertEqual(h.file, "", "CON-12: an empty file is saved")
            h.reopen()
            XCTAssertEqual(h.text, "", "CON-12: no re-seed on the next open")
            h.tearDown()
        }
        let g = EditorHarness("a\nb|")
        g.select(NSRange(location: 0, length: g.view.textStorage.length))
        g.backspace()
        g.undo()
        g.save()
        XCTAssertEqual(g.file, "a\nb", "CON-12: undo restores everything, got \(g.file.debugDescription)")
        g.tearDown()
    }

    func testCON17_aBurstOfKeysIsOneWrite() {
        let h = EditorHarness("start|")
        defer { h.tearDown() }
        var seen: [String] = [h.file]
        func note() { if seen.last != h.file { seen.append(h.file) } }
        for ch in ["a", "b", "c"] {
            h.type(ch)
            let until = Date().addingTimeInterval(0.1)
            while Date() < until { note(); EditorHarness.spin(0.005) }
        }
        let until = Date().addingTimeInterval(1.2)
        while Date() < until { note(); EditorHarness.spin(0.005) }
        XCTAssertEqual(seen, ["start", "startabc"], "CON-17: no write per key, one after the pause, saw \(seen)")
    }

    // MARK: SHP

    func testSHP02_onlyANewline() {
        withPref(startWithBullet: false) {
            let h = opened("\n")
            h.caret(0)
            XCTAssertEqual(h.marked, "|\n", "SHP-02: the caret is at 0 on the first empty line")
            h.ret()
            XCTAssertEqual(h.marked, "\n|\n", "SHP-02: Return adds an empty line")
            h.tearDown()
        }
    }

    func testSHP03_onlyWhitespaceIsNeverRewrittenOnOpen() {
        let h = opened("   ")
        defer { h.tearDown() }
        EditorHarness.spin(0.6)
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, "   "), "SHP-03: whitespace-only file untouched by open and close, got \(h.file.debugDescription)")
    }

    func testSHP04_aFileWithoutATrailingNewlineGetsNoneInvented() {
        let h = opened("one\ntwo")
        defer { h.tearDown() }
        h.caret(7)
        h.type("!")
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, "one\ntwo!"), "SHP-04: no newline invented at the end, got \(h.file.debugDescription)")
    }

    func testSHP05_crlfEditKeepsTheOtherEndings() {
        let h = opened("a\r\nb\r\nc\r\n")
        defer { h.tearDown() }
        // The editor shows plain newlines; the file keeps CRLF.
        h.caret(3)
        h.type("X")
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, "a\r\nbX\r\nc\r\n"), "SHP-05: other endings stay CRLF, got \(h.file.debugDescription)")
    }

    func testSHP06_07_newNestedItemsUseTheNotesIndent() {
        let cases: [(String, String, String, String)] = [
            ("SHP-06", "- a\n\t- b|", "- a\n\t- b\n\t- |", "tab"),
            ("SHP-07", "- a\n  - b|", "- a\n  - b\n  - |", "two spaces"),
            ("SHP-07", "- a\n    - b|", "- a\n    - b\n    - |", "four spaces"),
        ]
        for (id, start, expect, what) in cases {
            let h = EditorHarness(start)
            h.ret()
            XCTAssertEqual(h.marked, expect, "\(id): Return keeps the \(what) indent")
            h.tearDown()
        }
        let indents: [(String, String, String)] = [
            ("SHP-06", "- a\n\t- b\n\t- c|", "- a\n\t- b\n\t\t- c"),
            ("SHP-07", "- a\n  - b\n  - c|", "- a\n  - b\n    - c"),
            ("SHP-07", "- a\n    - b\n    - c|", "- a\n    - b\n        - c"),
        ]
        for (id, start, expect) in indents {
            let h = EditorHarness(start)
            h.command(.indent)
            XCTAssertEqual(h.text, expect, "\(id): indenting uses the note's own width")
            h.tearDown()
        }
    }

    func testSHP09_unknownYamlSurvivesABodyEdit() {
        let content = "---\nanchor: &a x\nref: *a\nmulti: |\n  line1\n  line2\ntags: [a]\n---\nbody\n"
        let h = opened(content)
        defer { h.tearDown() }
        h.caret(at(h, "body") + 4)
        h.type("!")
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, content.replacingOccurrences(of: "body", with: "body!")), "SHP-09: only the body changed, got \(h.file.debugDescription)")
    }

    func testSHP10_backspaceToEmptyAndRetype() {
        let h = opened("a")
        defer { h.tearDown() }
        h.caret(1)
        h.backspace()
        settle(h)
        XCTAssertEqual(h.file, "", "SHP-10: emptied and saved")
        h.type("b")
        settle(h)
        XCTAssertEqual(h.file, "b", "SHP-10: retyped and saved")
    }

    func testSHP13_eightLevelsNestAndClimbBackOneAtATime() {
        let list = (0..<8).map { String(repeating: "\t", count: $0) + "- l\($0)" }.joined(separator: "\n")
        let h = opened(list)
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        h.ret()
        XCTAssertTrue(h.text.hasSuffix("\n" + String(repeating: "\t", count: 7) + "- l7\n" + String(repeating: "\t", count: 7) + "- "), "SHP-13: Return on level 8 keeps level 8, got \(h.text.debugDescription)")
        h.ret()
        XCTAssertTrue(h.text.hasSuffix("- l7\n" + String(repeating: "\t", count: 6) + "- "), "SHP-13: Return on an empty item at level 8 goes up to 7, got \(h.text.debugDescription)")
        for level in stride(from: 5, through: 0, by: -1) {
            h.command(.outdent)
            XCTAssertTrue(h.text.hasSuffix("- l7\n" + String(repeating: "\t", count: level) + "- "), "SHP-13: outdent climbs to level \(level + 1), got \(h.text.debugDescription)")
        }
    }

    /// Return at the end of a folded bullet: the new one goes under the lines
    /// it hides, which stay its own (Tauri).
    func testSHP14b_returnAfterAFoldedBulletLeavesItItsChildren() {
        runCases([
            EditorCase("SHP-14b", "+ a|\n  - b\n- c", "+ a\n  - b\n- |\n- c") { $0.ret() },
            EditorCase("SHP-14b", "+ a|\n  - b", "+ a\n  - b\n- |") { $0.ret() },
            EditorCase("SHP-14b", "- z\n  + a|\n    - b\n- c", "- z\n  + a\n    - b\n  - |\n- c") { $0.ret() },
            EditorCase("SHP-14b", "+ a|b\n  - c", "+ a\n- |b\n  - c") { $0.ret() },
        ])
    }

    func testSHP14_eachReturnKeepsItsOwnMarker() {
        runCases([
            EditorCase("SHP-14", "- a|", "- a\n- |") { $0.ret() },
            EditorCase("SHP-14", "* b|", "* b\n* |") { $0.ret() },
            EditorCase("SHP-14", "+ c|", "+ c\n+ |") { $0.ret() },
            EditorCase("SHP-14", "- a\n* b\n+ c|", "- a\n* b\n+ c\n+ |") { $0.ret() },
        ])
    }

    func testSHP16_dividersAndFrontmatterOnlyAtTheTop() {
        XCTAssertNil(NoteText.splitFrontmatter("intro\n\n---\nfoo\n---\n").0, "SHP-16: a --- block mid-note is not frontmatter")
        XCTAssertNil(NoteText.splitFrontmatter("***\nfoo\n***\n").0, "SHP-16: *** lines are not frontmatter")
        XCTAssertNil(NoteText.splitFrontmatter("___\nfoo\n___\n").0, "SHP-16: ___ lines are not frontmatter")
        XCTAssertNotNil(NoteText.splitFrontmatter("---\na: 1\n---\nbody").0, "SHP-16: at the very top it is")
    }

    func testSHP17_aTitleBehindBlankLinesIsFound() {
        let text = "\n\n# Title\nbody\n"
        let h = opened(text)
        defer { h.tearDown() }
        let summary = NoteText.summarize(text, path: h.path, naming: h.vault.naming)
        XCTAssertEqual(summary.title, "Title", "SHP-17: the title line is found behind blank lines")
        XCTAssertFalse(h.coordinator.styler.demotesTitleLine, "SHP-17: the note's own title line is not demoted")
    }

    func testSHP18_aLeadingBomIsNotShownOrDoubled() {
        let h = openedData(Data([0xEF, 0xBB, 0xBF]) + Data("hello".utf8))
        defer { h.tearDown() }
        XCTAssertFalse(h.text.unicodeScalars.contains("\u{FEFF}"), "SHP-18: no visible BOM char, got \(h.text.unicodeScalars.map { $0.value })")
        h.caret((h.text as NSString).length)
        h.type("!")
        settle(h)
        let data = (try? Data(contentsOf: h.root.appendingPathComponent(h.path))) ?? Data()
        let boms = data.indices.dropLast(2).filter { data[$0] == 0xEF && data[$0 + 1] == 0xBB && data[$0 + 2] == 0xBF }.count
        XCTAssertLessThanOrEqual(boms, 1, "SHP-18: the BOM is never doubled")
        XCTAssertTrue(String(decoding: data, as: UTF8.self).hasSuffix("hello!"), "SHP-18: the edit is saved")
    }

    func testSHP19_aNonUtf8FileIsNotOverwrittenByAnEmptySave() {
        let bytes = Data([0xFF, 0xFE, 0x41, 0x00, 0x42, 0x00])
        let h = openedData(bytes)
        defer { h.tearDown() }
        EditorHarness.spin(0.6)
        settle(h)
        XCTAssertEqual((try? Data(contentsOf: h.root.appendingPathComponent(h.path))) ?? Data(), bytes, "SHP-19: the file keeps its bytes")
    }

    // MARK: TXT

    func testTXT01_to04_graphemesSurviveReturnAndBackspace() {
        runCases([
            EditorCase("TXT-01", "- 😀|", "- 😀\n- |") { $0.ret() },
            EditorCase("TXT-02", "- 👨‍👩‍👧|", "- 👨‍👩‍👧\n- |") { $0.ret() },
            EditorCase("TXT-03", "👍🏽|", "|") { $0.backspace() },
            EditorCase("TXT-04", "🇮🇹|", "|") { $0.backspace() },
        ])
    }

    func testTXT05_aCombiningAccentInAHeadingKeepsRangesAligned() {
        let h = opened("## Cafe\u{301}")
        defer { h.tearDown() }
        h.select(NSRange(location: 3, length: 5))
        h.bar(.bold)
        XCTAssertEqual(h.text, "## **Cafe\u{301}**", "TXT-05: the bar bolds the whole word, accent included")
    }

    func testTXT06_precomposedAndDecomposedAreSavedAsTyped() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.type("\u{E9}")
        h.type("e\u{301}")
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, "a\u{E9}e\u{301}"), "TXT-06: the bytes are exactly as typed, got \(h.file.unicodeScalars.map { $0.value })")
    }

    func testTXT12_nonAsciiTagsAndLinksOpenTheirPickers() {
        let h = EditorHarness("x #citt|")
        defer { h.tearDown() }
        h.coordinator.completeTag("citt\u{E0}")
        XCTAssertEqual(h.text, "x #citt\u{E0} ", "TXT-12: the tag query reads letters beyond ASCII")
        let g = EditorHarness("see [[Z\u{FC}|")
        defer { g.tearDown() }
        g.coordinator.complete(with: note("notes/Z\u{FC}rich.md", "Z\u{FC}rich"))
        XCTAssertEqual(g.text, "see [[Z\u{FC}rich]]", "TXT-12: the link query reads letters beyond ASCII")
    }

    func testTXT13_zeroWidthAndNbspAreKeptAndNbspIsNotAMarker() {
        let content = "a\u{200B}b and\u{A0}c\n"
        let h = opened(content)
        defer { h.tearDown() }
        h.caret(0)
        h.type("x")
        h.backspace()
        settle(h)
        XCTAssertTrue(bytesEqual(h.file, content), "TXT-13: ZWSP and NBSP kept, got \(h.file.unicodeScalars.map { $0.value })")
        let g = EditorHarness("-\u{A0}a|")
        defer { g.tearDown() }
        g.ret()
        XCTAssertEqual(g.text, "-\u{A0}a\n", "TXT-13: `-` plus NBSP is not a list marker, Return does not continue it")
    }

    // MARK: LIF

    private func summary(_ h: EditorHarness) throws -> (VaultStore, NoteSummary) {
        (VaultStore(vault: h.vault, id: "device:Vaults/Move-\(UUID().uuidString.prefix(6))"), try XCTUnwrap(h.vault.summary(of: h.path)))
    }

    private func read(_ path: String, _ h: EditorHarness) -> String? {
        try? String(contentsOf: h.root.appendingPathComponent(path), encoding: .utf8)
    }

    /// A slow disk: the save waits behind this. The page is free meanwhile,
    /// and the file moves only once the save has landed.
    func testLIF06_aRenameWaitsForTheSaveWithoutHoldingThePage() async throws {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        let (store, note) = try summary(h)
        let disk = DispatchSemaphore(value: 0)
        h.coordinator.io.async { disk.wait() }
        h.type("b")
        let renaming = Task { try await store.rename(note, to: "Renamed") }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(h.file, "a", "LIF-06: the page goes on while the save waits, and the note is still there")
        XCTAssertNil(read("notes/Renamed.md", h))
        disk.signal()
        let renamed = try await renaming.value
        XCTAssertEqual(read(renamed.path, h), "ab", "LIF-06: the renamed note holds what was typed before the rename")
        h.type("c")
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertNil(read(h.path, h), "LIF-06: the old path is not written again")
    }

    /// The list's swipe, a rename, a delete and a folder all go through the store.
    func testLIF07_everyMoveTakesTheLastLettersAndLeavesNothingBehind() async throws {
        let moves: [(String, (VaultStore, NoteSummary) async throws -> String)] = [
            ("move", { try await $0.move($1, toFolder: "else").path }),
            ("rename", { try await $0.rename($1, to: "Renamed").path }),
            ("delete", { try await $0.trash($1) }),
            ("folder", { store, _ in try await store.moveFolder("notes", to: "moved"); return "moved/Case.md" }),
        ]
        for (name, move) in moves {
            let h = EditorHarness("a|")
            defer { h.tearDown() }
            let (store, note) = try summary(h)
            h.type("b")
            let path = try await move(store, note)
            XCTAssertEqual(read(path, h), "ab", "LIF-07: \(name)")
            h.type("c")
            try await Task.sleep(for: .milliseconds(1100))
            XCTAssertNil(read(h.path, h), "LIF-07: \(name) leaves nothing at the old path")
        }
    }

    /// Two notes of a folder saving at once, the first save failing.
    func testLIF09_aFolderStaysWhenOneOfItsNotesCouldNotSave() async throws {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        let (store, _) = try summary(h)
        let lost = h.vault.url(for: "notes/Lost.md"), kept = h.vault.url(for: "notes/Kept.md")
        NoteWrites.shared.began(lost)
        NoteWrites.shared.began(kept)
        let moving = Task { try await store.moveFolder("notes", to: "moved") }
        try await Task.sleep(for: .milliseconds(100))
        NoteWrites.shared.ended(lost, landed: false)
        try await Task.sleep(for: .milliseconds(50))
        NoteWrites.shared.ended(kept, landed: true)
        do {
            try await moving.value
            XCTFail("LIF-09: the folder moved without a note's last words")
        } catch {}
        XCTAssertEqual(h.file, "a", "LIF-09: the folder is where it was")
    }

    /// A page left open on a deleted note stays out of it when a later move of its folder fails.
    func testLIF10_aDeletedNoteIsNotWrittenAgainAfterAFailedFolderMove() async throws {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        let (store, note) = try summary(h)
        _ = try await store.trash(note)
        NotificationCenter.default.post(name: .koreRetireEditor, object: "notes")
        NotificationCenter.default.post(name: .koreRetireEditor, object: "notes", userInfo: ["revive": true])
        h.type("b")
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertNil(read(h.path, h), "LIF-10")
    }

    func testLIF08_aMoveThatFailsLeavesThePageSaving() async throws {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        let (store, note) = try summary(h)
        try "Other".write(to: h.root.appendingPathComponent("Case.md"), atomically: true, encoding: .utf8)
        h.type("b")
        do {
            _ = try await store.move(note, toFolder: "")
            XCTFail("LIF-08: a note of that name is already there")
        } catch {}
        XCTAssertEqual(h.file, "ab")
        h.type("c")
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(h.file, "abc", "LIF-08: it goes on saving where it stayed")
        XCTAssertEqual(read("Case.md", h), "Other")
    }

    func testLIF10_aFailedSaveKeepsTheTextAndTheNextEditWritesAll() {
        let h = EditorHarness("a|")
        let dir = h.root.appendingPathComponent("notes").path
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
            h.tearDown()
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir)
        h.type("b")
        settle(h)
        XCTAssertEqual(h.text, "ab", "LIF-10: the text stays in the editor")
        XCTAssertEqual(h.file, "a", "LIF-10: the failed save changed nothing on disk")
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
        h.type("c")
        h.save()
        XCTAssertEqual(h.file, "abc", "LIF-10: retried on the next edit, nothing lost")
    }

    func testLIF11_anAtomicWriteLeavesNoTempFileAndATempFileIsNotANote() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        let dir = h.root.appendingPathComponent("notes")
        try? "leftover".write(to: dir.appendingPathComponent(".Case.md.sb-12345678-abcdef"), atomically: false, encoding: .utf8)
        h.type("b")
        h.save()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertEqual(names.filter { !$0.hasPrefix(".") }, ["Case.md"], "LIF-11: a save leaves only the note, got \(names)")
        XCTAssertFalse(h.vault.listNotes().contains { $0.path.contains(".sb-") }, "LIF-11: a leftover temp file is never listed as a note")
    }

    // MARK: AGT

    func testAGT04_deletingAnAgentLineRemovesItsMark() {
        let h = EditorHarness("intro\nagent line\nmine|")
        defer { h.tearDown() }
        h.save()
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        // Its own agent and number: a write joins the same agent's last run,
        // which an earlier pass of this test has kept, and one whose number
        // is known is dropped.
        let write = AgentWrite(path: h.path, agent: "TestAgent \(UUID().uuidString)", why: nil, atMs: nowMs, seq: Int.random(in: 9_000_000..<900_000_000), before: "intro\nmine", after: "intro\nagent line\nmine")
        AgentInk.shared.record([write])
        defer { AgentInk.shared.keep(AgentInk.shared.runs(touching: h.path).map(\.id)) }
        h.coordinator.inkMarks?.refresh()
        // The marks land after the layout pass (one main-queue hop), later on a loaded machine.
        for _ in 0..<20 where h.inkedLines.isEmpty { EditorHarness.spin(0.05) }
        XCTAssertEqual(h.inkedLines, ["agent line"], "AGT-04: setup, the agent line has its mark")
        let line = (h.text as NSString).range(of: "agent line\n")
        h.select(line)
        h.backspace()
        EditorHarness.spin(0.7)
        XCTAssertEqual(h.text, "intro\nmine", "AGT-04: the line is gone")
        XCTAssertTrue(h.inkedLines.isEmpty, "AGT-04: the mark is removed, got \(h.inkedLines)")
    }
}

/// A hosted editor with notes on offer for the `[[` picker: the harness
/// hosts a bare editor, this one hosts the same editor with suggestions.
@MainActor
final class PickerHost {
    let root: URL
    let window: UIWindow
    let view: NoteTextView
    let coordinator: NoteEditor.Coordinator

    init(_ marked: String, notes: [NoteSummary], onSuggest: @escaping (String) -> Void = { _ in }) {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-picker-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        let (text, selection) = EditorHarness.parse(marked)
        try? text.write(to: root.appendingPathComponent("notes/Case.md"), atomically: true, encoding: .utf8)
        let editor = NoteEditor(path: "notes/Case.md", vault: Vault(root: root), suggest: { query in
            onSuggest(query)
            return notes
        }, onSaved: { _, _ in })
        let host = UIHostingController(rootView: editor)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        func find(_ v: UIView) -> NoteTextView? {
            if let t = v as? NoteTextView { return t }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        view = find(host.view)!
        coordinator = view.delegate as! NoteEditor.Coordinator
        EditorHarness.spin(0.05)
        _ = view.becomeFirstResponder()
        view.selectedRange = selection
        EditorHarness.spin(0.02)
    }

    var text: String { view.textStorage.string }

    func ret() {
        if coordinator.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: "\n") { view.insertText("\n") }
        EditorHarness.spin(0)
    }

    func tearDown() {
        coordinator.flush()
        window.isHidden = true
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
final class EditorUndoRegressionTests: XCTestCase {
    /// UIKit's Undo puts a deleted newline back through the delegate; the
    /// list rules must not treat it as Return (fuzz seed 2470745).
    func testUND30_undoOfAJoinAfterAMarkerRemovalRestoresExactly() {
        let h = EditorHarness("- abc|")
        defer { h.tearDown() }
        h.ret()
        h.backspace(2)
        XCTAssertEqual(h.marked, "- abc|")
        var guardCount = 0
        while h.view.undoManager?.canUndo == true, guardCount < 20 { h.undo(); guardCount += 1 }
        XCTAssertEqual(NoteEditor.Coordinator.unseeded(h.text), "- abc", "UND-30: undo all gives the original, got \(h.text.debugDescription)")
    }

    /// Undo takes back a word, not a letter, with either keyboard.
    func testUND34_aWordIsOneStepWithTheKeyboardOnScreenToo() {
        for isOnScreen in [false, true] {
            for (note, returns) in [("ab |", 0), ("a|\n\nMore words below.", 1), ("- a|", 2)] {
                let h = EditorHarness(note)
                defer { h.tearDown() }
                h.isOnScreen = isOnScreen
                for _ in 0..<returns { h.ret() }
                var steps = [h.text]
                h.type("teh")
                steps.append(h.text)
                h.correct(to: "the")
                steps.append(h.text)
                h.type(" cat and")
                steps.append(h.text)
                h.backspace(3)
                for step in steps.reversed() {
                    h.undo()
                    XCTAssertEqual(h.text, step, "UND-34, on screen \(isOnScreen), \(note.debugDescription)")
                }
            }
        }
    }

    /// The first letter on an empty line is the editor's own edit. The
    /// keyboard's correction of that word went over it, and Undo then left
    /// letters behind. Only the real keyboard shows that fault: this stays
    /// green with it, and holds the steps and their texts.
    func testUND33_aCorrectedFirstWordIsUndoneToTheStart() {
        let places = [("above a divider", "a|\n\n---\n\nBelow.", 1), ("between two paragraphs", "a|\n\nMore words below.", 1),
                      ("the only line", "a|", 1), ("under a list", "- a|\n\nMore words below.", 2)]
        for (name, note, returns) in places {
            for (typed, corrected) in [("teh", "the"), ("dont", "don't")] {
                let h = EditorHarness(note)
                defer { h.tearDown() }
                let original = h.text
                var had: Set<String> = [original]
                for _ in 0..<returns { h.ret(); had.insert(h.text) }
                for letter in typed { h.key(String(letter)); had.insert(h.text) }
                h.correct(to: corrected)
                had.insert(h.text)
                for letter in " gatto " { h.key(String(letter)); had.insert(h.text) }
                let words = h.text
                XCTAssertTrue(h.marked.contains(corrected + " gatto |"), "UND-33, \(name): typed, got \(h.marked.debugDescription)")
                var steps = 0
                while h.view.undoManager?.canUndo == true, steps < 20 {
                    h.undo()
                    steps += 1
                    XCTAssertTrue(had.contains(h.text), "UND-33, \(name), \(typed): \(h.text.debugDescription) was never the note")
                }
                XCTAssertEqual(h.text, original, "UND-33, \(name), \(typed): undone to the start")
                while h.view.undoManager?.canRedo == true, steps < 40 { h.redo(); steps += 1 }
                XCTAssertEqual(h.text, words, "UND-33, \(name), \(typed): redone to the end")
            }
        }
    }

    /// Words typed on a new empty line, one of them corrected by the
    /// keyboard, then all deleted: Undo gave back "T", then "Teh", and never
    /// the words. Every stop is a text the note had, the first one the words.
    func testUND31_wordsTypedOnAnEmptyLineAndDeletedComeBack() {
        for (name, note) in [("between two paragraphs", "a|\n\nMore words below."), ("above a divider", "a|\n\n---\n\nBelow."), ("the only line", "a|")] {
            let h = EditorHarness(note)
            defer { h.tearDown() }
            let original = h.text
            var had: Set<String> = [original]
            let key = { (act: () -> Void) in act(); had.insert(h.text) }
            key { h.ret() }
            for letter in ["t", "e", "h"] { key { h.key(letter) } }
            key { h.correct(to: "the") }
            for letter in " gatto " { key { h.key(String(letter)) } }
            let words = h.marked
            XCTAssertTrue(words.contains("the gatto |"), "UND-31, \(name): typed, got \(words.debugDescription)")
            for _ in 0..<10 { key { h.backspace() } }
            h.undo()
            XCTAssertEqual(h.marked, words, "UND-31, \(name): one Undo brings the deleted words back")
            var steps = 1
            while h.view.undoManager?.canUndo == true, steps < 20 {
                h.undo()
                steps += 1
                XCTAssertTrue(had.contains(h.text), "UND-31, \(name): \(h.text.debugDescription) was never the note")
            }
            XCTAssertEqual(h.text, original, "UND-31, \(name): undone to the start")
        }
    }

    /// With the keyboard down a shake asks the window for its Undo.
    func testUND32_aTickMadeWhileReadingIsUndoneFromTheWindow() {
        let h = EditorHarness("- [ ] a|")
        defer { h.tearDown() }
        h.view.resignFirstResponder()
        h.command(.toggleDone)
        XCTAssertEqual(h.text, "- [x] a")
        EditorHarness.spin(0.05)
        h.window.undoManager?.undo()
        XCTAssertEqual(h.text, "- [ ] a", "UND-32: undone")
        h.window.undoManager?.redo()
        XCTAssertEqual(h.text, "- [x] a", "UND-32: redone")
    }

    /// Ticking a `@repeat` task leaves the next one at the end, as a `+` task (task-repeat.ts), and one Undo takes back both.
    func testTickingARepeatAddsTheNextOccurrence() {
        let before = "- [ ] Water @repeat(weekly) [[2030-01-07]]|\n\nMore"
        let h = EditorHarness(before)
        defer { h.tearDown() }
        h.command(.toggleDone)
        let ticked = "- [x] Water @repeat(weekly) [[2030-01-07]]\n\nMore\n\n+ [ ] Water @repeat(weekly) [[2030-01-14]]\n"
        XCTAssertEqual(h.text, ticked)
        h.undo()
        XCTAssertEqual(h.marked, before)
        h.redo()
        h.save()
        XCTAssertEqual(h.file, ticked)
        h.command(.toggleDone)
        XCTAssertEqual(h.text, ticked.replacingOccurrences(of: "[x]", with: "[ ]"), "clearing the box adds nothing")
    }

    /// `@repeat` typed by hand is the same rule as one read from disk.
    func testARepeatTypedByHandRecurs() {
        let h = EditorHarness("+ [ ] |")
        defer { h.tearDown() }
        h.type("Water @repeat(2w)")
        h.command(.toggleDone)
        let next = TaskRepeats.nextDate(from: TaskDates.iso.string(from: .now), rule: TaskRepeat(every: 2, unit: .week), today: TaskDates.iso.string(from: .now))
        XCTAssertTrue(h.text.hasSuffix("[x] Water @repeat(2w)\n\n+ [ ] Water @repeat(2w) [[\(next)]]\n"), h.text.debugDescription)
    }

    /// An empty page's length and its footer's room each counted the other:
    /// the two flipped between two values and the app never stopped laying
    /// out (a day with "Start with a bullet" off).
    func testAnEmptyDaySettles() throws {
        let key = "editor.defaultBullet"
        UserDefaults.standard.set(false, forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-day-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // As the daily pager hosts a day nobody wrote in.
        let editor = NoteEditor(path: "daily/2026-12-17.md", vault: Vault(root: root), backlinks: [], withBacklinks: true,
                                pageHeader: AnyView(Text("Thursday").frame(height: 61)), onSaved: { _, _ in })
        let host = UIHostingController(rootView: editor)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let view = try XCTUnwrap(EditorHarness.find(in: host.view))
        EditorHarness.spin(0.5)
        XCTAssertNotNil(view.footer, "setup: the day has its footer")
        XCTAssertEqual(view.textStorage.length, 0, "setup: nothing written")
        let heights = (0..<6).map { _ -> CGFloat in
            view.setNeedsLayout()
            view.layoutIfNeeded()
            return view.contentSize.height
        }
        XCTAssertEqual(Set(heights).count, 1, "the page keeps one length, got \(heights)")
    }
}
