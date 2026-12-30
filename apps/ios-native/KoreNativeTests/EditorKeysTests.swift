import XCTest
import UIKit
@testable import Kore_Native

/// Matrix rows (bench/editor-use-cases.md) of kind `unit` for CAR, SEL, RET,
/// BSP, TAB, LST and TYP, driven through a real hosted editor. The expected
/// result is the spec (Tauri/Meowdown, Craft where silent), not what native
/// does today: rows marked CONFLICT in the matrix are meant to fail.
@MainActor
final class EditorKeysTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UserDefaults.standard.set(false, forKey: "editor.defaultBullet")
        UserDefaults.standard.removeObject(forKey: "editor.bulletAfterHeading")
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "editor.defaultBullet")
        UserDefaults.standard.removeObject(forKey: "editor.bulletAfterHeading")
        super.tearDown()
    }

    // MARK: Helpers

    private static let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"

    /// Cases compared on the text alone (the caret is not the point).
    private struct TextCase {
        let id: String, start: String, expect: String
        let act: @MainActor (EditorHarness) -> Void
        init(_ id: String, _ start: String, _ expect: String, _ act: @escaping @MainActor (EditorHarness) -> Void) {
            self.id = id; self.start = start; self.expect = expect; self.act = act
        }
    }

    private func runText(_ cases: [TextCase]) {
        for c in cases {
            let h = EditorHarness(c.start)
            c.act(h)
            XCTAssertEqual(h.text, c.expect, "\(c.id): \(c.start.debugDescription) gave text \(h.text.debugDescription), want \(c.expect.debugDescription)")
            h.tearDown()
        }
    }

    /// Hardware shortcut by key and modifiers, through the view's key commands.
    private func shortcut(_ h: EditorHarness, _ input: String, _ flags: UIKeyModifierFlags, id: String) {
        guard let command = h.view.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == flags }), let action = command.action else {
            XCTFail("\(id): no key command for \(input.debugDescription) with \(flags)")
            return
        }
        h.view.perform(action, with: command)
        EditorHarness.spin(0)
    }

    /// Forward delete the way the keyboard sends it: the delegate is asked
    /// about the one character after the caret, then it goes.
    private func forwardDelete(_ h: EditorHarness) {
        let at = h.view.selectedRange.location
        guard at < (h.text as NSString).length else { return }
        let range = (h.text as NSString).rangeOfComposedCharacterSequence(at: at)
        if h.coordinator.textView(h.view, shouldChangeTextIn: range, replacementText: "") {
            h.view.selectedRange = range
            h.view.deleteBackward()
        }
        EditorHarness.spin(0)
    }

    private func isMono(_ h: EditorHarness, at offset: Int) -> Bool {
        guard let font = h.view.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont else { return false }
        return font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) || font.fontName.lowercased().contains("mono") || font.fontName.lowercased().contains("menlo")
    }

    // MARK: CAR

    func testCaret() {
        runCases([
            EditorCase("CAR-15", "|Title", "|Title") { $0.backspace() },
            EditorCase("CAR-20", "|- a", "- |a") { $0.caret(0) },
            EditorCase("CAR-26", "a😀|b", "a|😀b") { $0.left() },
            EditorCase("CAR-27", Self.family + "|", "|" + Self.family) { $0.left() },
        ])
    }

    func testCAR21_caretStopsInRevealedStars() {
        let h = EditorHarness("a |**b** c")
        defer { h.tearDown() }
        h.right()
        XCTAssertEqual(h.marked, "a *|*b** c", "CAR-21: the first Right stops between the two stars")
        h.right()
        XCTAssertEqual(h.marked, "a **|b** c", "CAR-21: the second Right lands after the stars")
    }

    // MARK: SEL

    func testSelection() {
        runCases([
            EditorCase("SEL-13", "top\n\n[a\nb]\n\nbot", "top\n\nx|\n\nbot") { $0.type("x") },
            EditorCase("SEL-14", "- [a\n- b]", "- x|") { $0.type("x") },
            EditorCase("SEL-16", "a\n[text\nhttps://x.io\ntext]\nb", "a\n|\nb") { $0.backspace() },
        ])
    }

    func testSEL17_copyAcrossAnEmbed() {
        let md = "a\n![[Other]]\nb"
        let h = EditorHarness("")
        defer { h.tearDown() }
        h.diskChange(md)
        XCTAssertEqual(h.text, md, "SEL-17: setup")
        h.select(NSRange(location: 0, length: (md as NSString).length))
        h.copy()
        // Native copies three ways on purpose (RichText.copy): Kore reads
        // its own Markdown type back, other apps get clean text and HTML.
        XCTAssertEqual(UIPasteboard.general.data(forPasteboardType: RichText.markdownType).flatMap { String(data: $0, encoding: .utf8) }, md, "SEL-17: Kore's own clipboard type holds the raw Markdown")
        h.caret((md as NSString).length)
        h.paste(md)
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.text, md + md, "SEL-17: pasting restores the embed text")
    }

    func testSEL19_selectAllKeepsTheProperties() {
        let start = "---\ntags: [a]\n---\nbody"
        let h = EditorHarness(raw: start, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.select(NSRange(location: 0, length: (h.text as NSString).length))
        h.type("x")
        h.save()
        XCTAssertTrue(h.file.contains("tags: [a]"), "SEL-19: select all then type must not eat the properties, file is \(h.file.debugDescription)")
        XCTAssertTrue(h.file.hasSuffix("x") || h.file.hasSuffix("x\n"), "SEL-19: the body became x, file is \(h.file.debugDescription)")
        XCTAssertFalse(h.file.contains("body"), "SEL-19: the old body is replaced, file is \(h.file.debugDescription)")
    }

    // MARK: RET

    func testReturn() {
        runCases([
            EditorCase("RET-01", "abc|", "abc\n|") { $0.ret() },
            EditorCase("RET-02", "ab|c", "ab\n|c") { $0.ret() },
            EditorCase("RET-03", "|abc", "\n|abc") { $0.ret() },
            EditorCase("RET-04", "|", "\n|") { $0.ret() },
            EditorCase("RET-05", "- a|", "- a\n- |") { $0.ret() },
            EditorCase("RET-06", "- a|b", "- a\n- |b") { $0.ret() },
            EditorCase("RET-07", "- |a", "- \n- |a") { $0.ret() },
            EditorCase("RET-08", "- |", "|") { $0.ret() },
            EditorCase("RET-09", "- a\n\t- |", "- a\n- |") { $0.ret() },
            EditorCase("RET-10", "* a|", "* a\n* |") { $0.ret() },
            EditorCase("RET-11", "+ a|", "+ a\n+ |") { $0.ret() },
            EditorCase("RET-12", "- [ ] a|", "- [ ] a\n- [ ] |") { $0.ret() },
            EditorCase("RET-13", "- [x] a|", "- [x] a\n- [ ] |") { $0.ret() },
            EditorCase("RET-14", "- [ ] |", "|") { $0.ret() },
            EditorCase("RET-15", "- [ ] a\n\t- [ ] |", "- [ ] a\n- [ ] |") { $0.ret() },
            EditorCase("RET-16", "+ [ ] a|", "+ [ ] a\n+ [ ] |") { $0.ret() },
            EditorCase("RET-17", "1. a|", "1. a\n2. |") { $0.ret() },
            EditorCase("RET-18", "1. a|\n2. b", "1. a\n2. |\n3. b") { $0.ret() },
            EditorCase("RET-19", "1. |a", "1. \n2. |a") { $0.ret() },
            EditorCase("RET-20", "1. a\n2. |", "1. a\n\n|") { $0.ret() },
            EditorCase("RET-21", "1. a\n\t1. |", "1. a\n2. |") { $0.ret() },
            EditorCase("RET-22", "1) a|", "1) a\n|") { $0.ret() },
            EditorCase("RET-23", "## Plan|", "## Plan\n- |") { $0.ret() },
            EditorCase("RET-25", "## Pl|an", "## Pl\n|an") { $0.ret() },
            // The heading stays whole, an empty line above it.
            EditorCase("RET-26", "## |Plan", "\n## |Plan") { $0.ret() },
            // Pinned from the matrix text: the empty heading turns into an empty paragraph.
            EditorCase("RET-27", "## |", "|") { $0.ret() },
            EditorCase("RET-28-h1", "# Plan|", "# Plan\n- |") { $0.ret() },
            EditorCase("RET-28-h2", "## Plan|", "## Plan\n- |") { $0.ret() },
            EditorCase("RET-28-h3", "### Plan|", "### Plan\n- |") { $0.ret() },
            EditorCase("RET-28-h4", "#### Plan|", "#### Plan\n- |") { $0.ret() },
            EditorCase("RET-28-h5", "##### Plan|", "##### Plan\n- |") { $0.ret() },
            EditorCase("RET-28-h6", "###### Plan|", "###### Plan\n- |") { $0.ret() },
            EditorCase("RET-28-h7", "####### Plan|", "####### Plan\n|") { $0.ret() },
            EditorCase("RET-29", "> a|", "> a\n> |") { $0.ret() },
            EditorCase("RET-30", "> |", "|") { $0.ret() },
            EditorCase("RET-31", "> [!note] Title|", "> [!note] Title\n> |") { $0.ret() },
            EditorCase("RET-32", "> [!note]\n> |", "> [!note]\n\n|") { $0.ret() },
            EditorCase("RET-33", "```swift|", "```swift\n|\n```") { $0.ret() },
            EditorCase("RET-34", "```\nlet a = 1|", "```\nlet a = 1\n|") { $0.ret() },
            EditorCase("RET-34-list", "```\n- x|", "```\n- x\n|") { $0.ret() },
            EditorCase("RET-36", "```\ncode\n```|", "```\ncode\n```\n|") { $0.ret() },
            EditorCase("RET-40", "text\n\n---|", "text\n\n---\n|") { $0.ret() },
            EditorCase("RET-42", "- [a]b", "- \n- |b") { $0.ret() },
        ])
    }

    func testRET24_headingWithoutBullet() {
        UserDefaults.standard.set(false, forKey: "editor.bulletAfterHeading")
        runCases([EditorCase("RET-24", "## Plan|", "## Plan\n|") { $0.ret() }])
    }

    func testRET37_returnInATableRow() {
        let table = "| a | b |\n|---|---|\n| 1 | 2 |"
        let h = EditorHarness("")
        defer { h.tearDown() }
        h.diskChange(table)
        h.caret(("| a | b |\n|---|---|\n| 1 " as NSString).length - 1)
        h.ret()
        let rows = h.text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        XCTAssertEqual(rows.count, 3, "RET-37: Return inside a row must not split it, got \(h.text.debugDescription)")
        XCTAssertTrue(rows.allSatisfy { $0.hasPrefix("|") && $0.hasSuffix("|") }, "RET-37: every table line stays a whole row, got \(h.text.debugDescription)")
    }

    func testRET38_returnNeverSplitsTheProperties() {
        let h = EditorHarness("---\ntags: [a]|\n---\nbody")
        defer { h.tearDown() }
        h.ret()
        h.save()
        // Two newlines, as at the start of any block with lines right above it (BlockGaps).
        XCTAssertEqual(h.file, "---\ntags: [a]\n---\n\n\nbody", "RET-38: a caret asked into the properties stands in the text")
    }

    func testRET39_afterFrontmatter() {
        let h = EditorHarness("---\na: 1\n---\nbody|")
        defer { h.tearDown() }
        h.ret()
        h.save()
        XCTAssertTrue(h.file.hasPrefix("---\na: 1\n---\nbody\n"), "RET-39: frontmatter bytes untouched and plain newline after body (file \(h.file.debugDescription))")
    }

    func testRET43_returnAtTheEndOfTheDocument() {
        let h = EditorHarness("- a|")
        defer { h.tearDown() }
        h.ret()
        XCTAssertEqual(h.marked, "- a\n- |", "RET-43: a new item is added")
        h.save()
        XCTAssertEqual(h.file, "- a\n", "RET-43: the untouched new item is not written, file is \(h.file.debugDescription)")
    }

    // MARK: BSP

    func testBackspace() {
        runCases([
            EditorCase("BSP-01", "ab|", "a|") { $0.backspace() },
            EditorCase("BSP-02", "a\n|b", "a|b") { $0.backspace() },
            EditorCase("BSP-03", "- |a", "|a") { $0.backspace() },
            EditorCase("BSP-04", "- |", "|") { $0.backspace() },
            EditorCase("BSP-05", "- a\n\t- |b", "- a\n- |b") { $0.backspace() },
            EditorCase("BSP-06", "- [ ] |a", "|a") { $0.backspace() },
            EditorCase("BSP-07", "- [x] |a", "|a") { $0.backspace() },
            EditorCase("BSP-08", "2. |b", "|b") { $0.backspace() },
            EditorCase("BSP-09", "1. a\n2. |b\n3. c", "1. a\n|b\n3. c") { $0.backspace() },
            EditorCase("BSP-10", "## |Plan", "|Plan") { $0.backspace() },
            EditorCase("BSP-11", "#|# Plan", "|# Plan") { $0.backspace() },
            EditorCase("BSP-12", "> |a", "|a") { $0.backspace() },
            // Pinned: backspace at the body start lifts it out of the callout.
            EditorCase("BSP-13", "> [!note]\n> |a", "> [!note]\n|a") { $0.backspace() },
            EditorCase("BSP-14", "```\n|x\n```", "```\n|x\n```") { $0.backspace() },
            EditorCase("BSP-15", "```\n|\n```", "|") { $0.backspace() },
            EditorCase("BSP-18", "|a", "|a") { $0.backspace() },
            // The caret's line shows its syntax: Backspace takes the visible
            // star before it, as Obsidian's live preview (native design).
            EditorCase("BSP-20", "a **|b** c", "a *|b** c") { $0.backspace() },
            EditorCase("BSP-22", "a😀|", "a|") { $0.backspace() },
            EditorCase("BSP-23", Self.family + "|", "|") { $0.backspace() },
        ])
    }

    func testBSP16_deletingTheClosingFenceRebuildsTheBlocks() {
        let h = EditorHarness("```\ncode\n```|\nafter")
        defer { h.tearDown() }
        let after = (h.text as NSString).range(of: "after").location
        XCTAssertFalse(isMono(h, at: after), "BSP-16: with the fence closed, the line below is body text")
        h.backspace(3)
        XCTAssertEqual(h.marked, "```\ncode\n|\nafter", "BSP-16: the closing fence is gone")
        let now = (h.text as NSString).range(of: "after").location
        XCTAssertTrue(isMono(h, at: now), "BSP-16: the unterminated fence restyles everything below as code at once")
    }

    func testBSP17_firstLineAfterFrontmatter() {
        let h = EditorHarness("---\na: 1\n---\n|x")
        defer { h.tearDown() }
        h.backspace()
        h.save()
        XCTAssertTrue(h.file.hasPrefix("---\na: 1\n---\n"), "BSP-17: x must not merge into the closing fence, file is \(h.file.debugDescription)")
    }

    func testBSP19_tableCellStart() {
        // A table needs its separator row (GFM); one row alone is text.
        let row = "| a | b |\n|---|---|\n| 1 | 2 |"
        let h = EditorHarness("")
        defer { h.tearDown() }
        h.diskChange(row)
        XCTAssertEqual(h.text, row, "BSP-19: setup")
        h.caret(5)
        h.backspace()
        XCTAssertEqual(h.text, row, "BSP-19: Backspace at the start of a cell never merges cells")
    }

    func testBSP21_removingAWholeBulletLine() {
        let h = EditorHarness("[- a]\n- b")
        defer { h.tearDown() }
        h.backspace()
        XCTAssertTrue(["|\n- b", "|- b"].contains(h.marked), "BSP-21: no orphan marker or stray blank line, got \(h.marked.debugDescription)")
    }

    func testBSP24_combiningAccent() {
        let h = EditorHarness("e\u{301}|")
        defer { h.tearDown() }
        h.backspace()
        XCTAssertTrue(["", "e"].contains(h.text), "BSP-24: valid text after deleting the accent, got \(h.text.debugDescription)")
        XCTAssertEqual(h.view.selectedRange.location, (h.text as NSString).length, "BSP-24: caret is at the new end")
    }

    func testBSP25_forwardDeleteJoinsTheNextItem() {
        let h = EditorHarness("a|\n- b")
        defer { h.tearDown() }
        forwardDelete(h)
        XCTAssertEqual(h.marked, "a|b", "BSP-25: the hidden marker of the next line goes with the newline")
    }

    // MARK: TAB

    func testTab() {
        runCases([
            // TAB-01 and TAB-03: the first item has no previous sibling, nothing sinks, no literal tab.
            EditorCase("TAB-01", "- a|", "- a|") { $0.tab() },
            EditorCase("TAB-03", "- a|", "- a|") { $0.tab() },
            EditorCase("TAB-02", "- a\n\t- b|", "- a\n- b|") { $0.shiftTab() },
            EditorCase("TAB-04", "- a\n- b|", "- a\n  - b|") { $0.tab() },
            EditorCase("TAB-05", "- a\n- b|\n\t- c", "- a\n\t- b|\n\t\t- c") { $0.tab() },
            EditorCase("TAB-06", "- a|", "- a|") { $0.shiftTab() },
            EditorCase("TAB-07", "- [ ] a\n- [ ] b|", "- [ ] a\n  - [ ] b|") { $0.tab() },
            EditorCase("TAB-08", "1. a\n2. b|", "1. a\n  1. b|") { $0.tab() },
            EditorCase("TAB-09", "abc|", "abc|") { $0.tab() },
            EditorCase("TAB-10", "## a|", "## a|") { $0.tab() },
            EditorCase("TAB-11", "```\nlet a|\n```", "```\nlet a\t|\n```") { $0.tab() },
            EditorCase("TAB-11-shift", "```\n\tlet a|\n```", "```\nlet a|\n```") { $0.shiftTab() },
            EditorCase("TAB-13", "- a\n[- b\n- c]", "- a\n[  - b\n  - c]") { $0.tab() },
            EditorCase("TAB-14", "- a\n  - b|", "- a\n  - b|") { $0.tab() },
            EditorCase("TAB-16-spaces", "- a\n  - b\n- c|", "- a\n  - b\n  - c|") { $0.tab() },
            EditorCase("TAB-16-tabs", "- a\n\t- b\n- c|", "- a\n\t- b\n\t- c|") { $0.tab() },
        ])
    }

    // MARK: LST

    func testLists() {
        runText([
            TextCase("LST-01", "1. a\n[2. b\n]3. c", "1. a\n2. c") { $0.backspace() },
            TextCase("LST-02", "1. a|\n2. b\n3. c", "1. b\n2. a\n3. c") { $0.command(.moveDown) },
            TextCase("LST-03", "- a\n- b|", "- a\n1. b") { $0.bar(.list) },
            TextCase("LST-07", "- [ ] a|", "- [x] a") { $0.command(.toggleDone) },
            TextCase("LST-08", "- [ ] p\n\t- [x] b|\n\t\t- [ ] c", "- [ ] p\n\t- [ ] b\n\t\t- [ ] c") { $0.command(.toggleDone) },
            TextCase("LST-09", "- [X] a|", "- [ ] a") { $0.command(.toggleDone) },
            TextCase("LST-10", "- [ ] a #t [[2026-12-10]]|", "- [x] a #t [[2026-12-10]]") { $0.command(.toggleDone) },
            TextCase("LST-11-off", "- [ ] a|", "a") { $0.bar(.task) },
            TextCase("LST-11-back", "- [ ] a|", "- [ ] a") { $0.bar(.task); $0.bar(.task) },
            TextCase("LST-12", "## a|", "- a") { $0.bar(.list) },
            TextCase("LST-13", "[a\nb\n\nc]", "- a\n- b\n\n- c") { $0.command(.bullets) },
        ])
        runCases([
            EditorCase("LST-04", "5. a|", "5. a\n6. |") { $0.ret() },
            EditorCase("LST-05", "1. a\n3. b|", "1. a\n2. b\n3. |") { $0.ret() },
            EditorCase("LST-14", "- a\n* b\n+ c|", "- a\n* b\n+ c\n+ |") { $0.ret() },
        ])
    }

    func testLST15_listShortcutsFollowTauri() {
        for (key, want) in [("7", "1. a"), ("8", "- a"), ("9", "- [ ] a")] {
            let h = EditorHarness("a|")
            shortcut(h, key, [.command, .shift], id: "LST-15")
            XCTAssertEqual(h.text, want, "LST-15: Cmd-Shift-\(key) gives \(want.debugDescription), got \(h.text.debugDescription)")
            h.tearDown()
        }
    }

    func testLST16_headingShortcutsFollowTauri() {
        for level in 1...6 {
            let h = EditorHarness("a|")
            shortcut(h, "\(level)", .command, id: "LST-16")
            XCTAssertEqual(h.text, String(repeating: "#", count: level) + " a", "LST-16: Cmd-\(level) makes a level \(level) heading, got \(h.text.debugDescription)")
            h.tearDown()
        }
    }

    func testLST18_circleTaskShortcutFollowsTauri() {
        runCases([
            EditorCase("LST-18 text", "a|", "+ [ ] a|") { $0.command(.circleTask) },
            EditorCase("LST-18 twice ticks it", "a|", "+ [x] a|") { $0.command(.circleTask); $0.command(.circleTask) },
            EditorCase("LST-18 then a bullet", "+ [x] a|", "- a|") { $0.command(.circleTask) },
            EditorCase("LST-18 a ticked square task", "- [x] a|", "+ [ ] a|") { $0.command(.circleTask) },
            EditorCase("LST-18 a number", "1. a|", "+ [ ] a|") { $0.command(.circleTask) },
            EditorCase("LST-18 nested", "- a\n  - b|", "- a\n  + [ ] b|") { $0.command(.circleTask) },
            EditorCase("LST-18 never in code", "```\na|\n```", "```\na|\n```") { $0.command(.circleTask) },
            EditorCase("LST-18 one undo", "a|", "a|") { $0.command(.circleTask); $0.undo() },
        ])
        runText([
            TextCase("LST-18 a repeating one leaves the next", "+ [ ] Water @repeat(weekly) [[2030-01-07]]|",
                     "+ [x] Water @repeat(weekly) [[2030-01-07]]\n\n+ [ ] Water @repeat(weekly) [[2030-01-14]]\n") { $0.command(.circleTask) },
        ])
    }

    func testPCK39_wikiLinkShortcutFollowsTauri() {
        runCases([
            EditorCase("PCK-39 at the caret", "w|", "w[[|") { $0.command(.wikiLink) },
            EditorCase("PCK-39 over words, their marks gone", "see [Cat **naps**] now", "see [[Cat naps| now") { $0.command(.wikiLink) },
            EditorCase("PCK-39 never in code", "```\na|\n```", "```\na|\n```") { $0.command(.wikiLink) },
            EditorCase("PCK-39 never across lines", "[a\nb]", "[a\nb]") { $0.command(.wikiLink) },
            EditorCase("PCK-39 one undo", "w|", "w|") { $0.command(.wikiLink); $0.undo() },
        ])
        XCTAssertNil(TypingRules.wikilink(over: "[[Cat"), "PCK-39: an open link is left alone")
        XCTAssertEqual(TypingRules.wikilink(over: "[Cat"), "[[Cat", "PCK-39: a leading bracket is dropped")
    }

    // MARK: TYP

    func testTyping() {
        runCases([
            EditorCase("TYP-02", "|", "- |") { $0.type("- ") },
            EditorCase("TYP-04", "|", "# |") { $0.type("# ") },
            EditorCase("TYP-05", "|", "1. a\n2. |") { $0.type("1. a"); $0.ret() },
            EditorCase("TYP-06", "|", "> |") { $0.type("> ") },
            EditorCase("TYP-07", "x\n\n|", "x\n\n---\n|") { $0.type("---"); $0.ret() },
            EditorCase("TYP-09", "|", "\"a\" -- b|") { $0.type("\"a\" -- b") },
            EditorCase("TYP-14 arrows", "|", "a → b ← c ≠ ½ « d » ± © |") { $0.type("a -> b <- c != 1/2 << d >> +/- (c) ") },
            EditorCase("TYP-14 Return", "|", "a →\n|") { $0.type("a ->"); $0.ret() },
            EditorCase("TYP-14 Backspace undoes it", "|", "a -> |") { $0.type("a -> "); $0.backspace() },
            EditorCase("TYP-14 then Backspace deletes", "|", "a ->|") { $0.type("a -> "); $0.backspace(2) },
            EditorCase("TYP-14 never in inline code", "|", "`a -> |") { $0.type("`a -> ") },
            EditorCase("TYP-14 never in a code block", "```\n|\n```\n", "```\na -> |\n```\n") { $0.type("a -> ") },
            EditorCase("TYP-15 [] starts a task", "|", "- [ ] a|") { $0.type("[] a") },
            EditorCase("TYP-15 [x] starts a ticked one", "|", "- [x] a|") { $0.type("[x] a") },
            EditorCase("TYP-15 in a bullet", "- |", "- [ ] |") { $0.type("[] ") },
            EditorCase("TYP-16 + starts a circle task", "|", "+ [ ] a|") { $0.type("+ a") },
            EditorCase("TYP-16 under a list the circle task joins it", "- a\n|", "- a\n+ [ ] b|") { $0.type("+ b") },
            EditorCase("TYP-15 [] under a list joins it", "- a\n|", "- a\n- [ ] b|") { $0.type("[] b") },
            EditorCase("RET-35 a third Return leaves the code", "```\na|\n```\nb", "```\na\n```\n\n|\nb") { $0.ret(); $0.ret(); $0.ret() },
            EditorCase("RET-35 two stay in it", "```\na|\n```\nb", "```\na\n\n|\n```\nb") { $0.ret(); $0.ret() },
        ])
    }

    /// Return takes the first command found, as on the Mac, once something is typed.
    func testReturnPicksFromTheSlashMenu() {
        runCases([
            EditorCase("a heading", "one\n\n|\ntwo", "one\n\n## |\n\ntwo") { $0.type("/heading 2"); $0.ret() },
            EditorCase("a bare slash", "|", "/\n|") { $0.type("/"); $0.ret() },
        ])
    }

    /// The row of dashes under a header is no place for the caret (`TableKeys.pastDashes`).
    func testTheArrowsPassATablesDashes() {
        let table = "| ab | cd |\n| -- | -- |\n| e | fgh |", text = table as NSString
        let h = EditorHarness(raw: table, selection: NSRange(location: 3, length: 0))
        defer { h.tearDown() }
        h.caret(text.range(of: "-- |\n").location)
        XCTAssertEqual(h.view.selectedRange.location, text.range(of: " | fgh").location, "down")
        h.caret(text.range(of: "-- |\n").location)
        XCTAssertEqual(h.view.selectedRange.location, 3, "and up")
    }

    func testASubstitutionIsOneUndo() {
        let h = EditorHarness("a ->|")
        defer { h.tearDown() }
        h.type(" ")
        XCTAssertEqual(h.text, "a → ")
        h.undo()
        XCTAssertEqual(h.text, "a ->")
    }

    func testTYP10_pastedTabIsKeptByteExact() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.paste("\tb")
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.text, "a\tb", "TYP-10: the tab is kept in the text")
        h.save()
        XCTAssertEqual(h.file, "a\tb", "TYP-10: saved byte exact, got \(h.file.debugDescription)")
    }

    func testUndoTakesBackWordsPastedUnderAList() {
        for pasted in ["pasted", "two\nlines"] {
            let h = EditorHarness("- a\n|\n")
            defer { h.tearDown() }
            h.paste(pasted)
            XCTAssertEqual(h.marked, "- a\n\n\(pasted)|\n", "they stay a paragraph of their own")
            var steps = 0
            while h.view.undoManager?.canUndo == true, steps < 5 { h.undo(); steps += 1 }
            XCTAssertEqual(h.text, "- a\n\n", "\(pasted.debugDescription) taken back")
        }
    }

    func testUndoTakesBackACutThatEmptiesALine() {
        let h = EditorHarness("- a\n\n[words]\n\nb")
        defer { h.tearDown() }
        h.cut()
        XCTAssertFalse(h.text.contains("words"), "cut")
        var steps = 0
        while h.view.undoManager?.canUndo == true, steps < 5 { h.undo(); steps += 1 }
        XCTAssertEqual(h.text, "- a\n\nwords\n\nb", "the cut taken back")
    }

    func testTYP08_fenceRestylesTheLinesBelow() {
        let h = EditorHarness("|\nafter")
        defer { h.tearDown() }
        func isAfterCode() -> Bool { isMono(h, at: (h.text as NSString).range(of: "after").location) }
        h.type("```")
        XCTAssertTrue(isAfterCode(), "TYP-08: the lines below read as code while the fence is open")
        h.ret()
        XCTAssertEqual(h.marked, "```\n|\n```\nafter", "TYP-08: Return closes the fence, with the caret in it")
        XCTAssertFalse(isAfterCode(), "TYP-08: the lines below are words again")
    }
}
