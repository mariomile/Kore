import XCTest
import UIKit
import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
@testable import Kore_Native

/// Matrix rows (bench/editor-use-cases.md) of SYN, BLK, UND, PCK, LIF, CON,
/// AGT and IME that the first pass left `untested`, run on a real hosted
/// editor. Styling rows read the attributes the styler wrote (a hidden run
/// has a 0.01 pt font and a clear ink); block rows drive `BlockDrag` and
/// `BlockSelector` the way their gesture recognizers do. The row id is in
/// every assertion message.
@MainActor
final class EditorUIRowsBTests: XCTestCase {
    // MARK: Helpers

    /// A note opened from `content` exactly as the file holds it (the
    /// harness text parser would eat the `|` and `[` `]` of Markdown).
    private func opened(_ content: String) -> EditorHarness {
        let h = EditorHarness("x")
        try? content.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        return h
    }

    private func at(_ h: EditorHarness, _ needle: String, in from: Int = 0) -> Int {
        let r = (h.text as NSString).range(of: needle, options: [], range: NSRange(location: from, length: (h.text as NSString).length - from))
        return r.location
    }

    private func range(_ h: EditorHarness, _ needle: String) -> NSRange { (h.text as NSString).range(of: needle) }

    private func font(_ h: EditorHarness, _ i: Int) -> UIFont? { h.view.textStorage.attribute(.font, at: i, effectiveRange: nil) as? UIFont }

    private func ink(_ h: EditorHarness, _ i: Int) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let color = (h.view.textStorage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? UIColor) ?? .black
        color.resolvedColor(with: h.view.traitCollection).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { ($0 * 1000).rounded() / 1000 }
    }

    private func rgba(_ c: UIColor, _ h: EditorHarness) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.resolvedColor(with: h.view.traitCollection).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { ($0 * 1000).rounded() / 1000 }
    }

    /// Syntax that takes no room: a 0.01 pt font in a clear ink.
    private func hidden(_ h: EditorHarness, _ r: NSRange) -> Bool {
        guard r.length > 0 else { return false }
        return (r.location..<NSMaxRange(r)).allSatisfy { (font(h, $0)?.pointSize ?? 99) <= 1 && ink(h, $0)[3] == 0 }
    }

    /// Syntax on the caret's line: readable, in the muted ink.
    private func muted(_ h: EditorHarness, _ r: NSRange) -> Bool {
        guard r.length > 0 else { return false }
        let want = rgba(Tokens.textMuted, h)
        return (r.location..<NSMaxRange(r)).allSatisfy { (font(h, $0)?.pointSize ?? 0) > 1 && ink(h, $0) == want }
    }

    private func shown(_ h: EditorHarness, _ r: NSRange) -> Bool {
        guard r.length > 0 else { return false }
        return (r.location..<NSMaxRange(r)).allSatisfy { (font(h, $0)?.pointSize ?? 0) > 1 && ink(h, $0)[3] > 0 }
    }

    private func attribute(_ h: EditorHarness, _ key: NSAttributedString.Key, _ i: Int) -> Any? {
        h.view.textStorage.attribute(key, at: i, effectiveRange: nil)
    }

    /// The page as it is drawn, read pixel by pixel.
    private struct Drawing {
        private let image: UIImage

        init(_ view: UIView) {
            image = UIGraphicsImageRenderer(bounds: view.bounds).image { view.layer.render(in: $0.cgContext) }
        }

        func pixel(_ x: CGFloat, _ y: CGFloat) -> [UInt8] {
            let drawn = image.cgImage!, scale = image.scale
            let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(drawn, in: CGRect(x: -x * scale, y: -(CGFloat(drawn.height) - y * scale - 1), width: CGFloat(drawn.width), height: CGFloat(drawn.height)))
            let read = context.data!.assumingMemoryBound(to: UInt8.self)
            return [read[0], read[1], read[2]]
        }

        /// Whether anything in `area` is drawn in another colour than its corner.
        func hasInk(in area: CGRect) -> Bool {
            let paper = pixel(area.minX, area.minY)
            return stride(from: area.minX, to: area.maxX, by: 1).contains { x in
                stride(from: area.minY, to: area.maxY, by: 1).contains { pixel(x, $0) != paper }
            }
        }
    }

    private func isMono(_ f: UIFont?) -> Bool { f?.fontName == Tokens.mono(Tokens.bodySize - 2).fontName }

    /// Where the character at `offset` is, in the text view.
    private func rect(_ h: EditorHarness, _ offset: Int) -> CGRect {
        guard let p = h.view.position(from: h.view.beginningOfDocument, offset: offset) else { return .null }
        return h.view.caretRect(for: p)
    }

    private func point(_ h: EditorHarness, _ offset: Int, dx: CGFloat = 3) -> CGPoint {
        let r = rect(h, offset)
        return CGPoint(x: r.minX + dx, y: r.midY)
    }

    private func buttons(in view: UIView) -> [UIButton] {
        var found: [UIButton] = []
        func walk(_ v: UIView) {
            if let b = v as? UIButton { found.append(b) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found
    }

    private func barButton(_ h: EditorHarness, _ id: String) -> UIButton? {
        guard let bar = h.coordinator.bar else { return nil }
        return buttons(in: bar).first { $0.accessibilityIdentifier == id }
    }

    private func note(_ path: String, _ title: String) -> NoteSummary {
        NoteSummary(path: path, title: title, preview: "", modified: .now, folder: (path as NSString).deletingLastPathComponent)
    }

    /// A tap the recognizer would report at `point`.
    private final class FakeTap: UITapGestureRecognizer {
        var at: CGPoint = .zero
        override func location(in view: UIView?) -> CGPoint { at }
    }

    private final class FakePress: UILongPressGestureRecognizer {
        var at: CGPoint = .zero
        override func location(in view: UIView?) -> CGPoint { at }
    }

    private func tap(_ h: EditorHarness, at p: CGPoint) {
        let t = FakeTap()
        t.at = p
        h.coordinator.tapped(t)
        EditorHarness.spin(0.02)
    }

    private func withBullet(_ on: Bool, _ body: () -> Void) {
        let key = "editor.defaultBullet"
        let old = UserDefaults.standard.object(forKey: key)
        EditorPrefs.startWithBullet = on
        defer { if let old { UserDefaults.standard.set(old, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        body()
    }

    /// Perf samples recorded since `seen` (the log is capped, so a count is not enough).
    private func fresh(_ seen: Set<UUID>, _ name: String) -> [Double] {
        Perf.shared.samples.filter { !seen.contains($0.id) && $0.name == name }.map(\.ms)
    }

    private func settle(_ h: EditorHarness) {
        h.coordinator.flush()
        EditorHarness.spin(0.15)
    }

    // MARK: SYN: hidden syntax

    func testSYN01_boldAwayHidesTheStarsAndKeepsTheWeight() {
        let h = EditorHarness("a **bold** b\nsecond|")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        XCTAssertTrue(hidden(h, NSRange(location: 2, length: 2)), "SYN-01: the opening stars are hidden with the caret away")
        XCTAssertTrue(hidden(h, NSRange(location: 8, length: 2)), "SYN-01: the closing stars are hidden")
        XCTAssertTrue(font(h, 5).map(MarkdownStyler.isHeavy) ?? false, "SYN-01: the word is bold")
    }

    func testSYN02_boldOnTheCaretLineShowsMutedStarsAndStaysBold() {
        let h = EditorHarness("a **bold** b\nsecond|")
        defer { h.tearDown() }
        h.caret(5)
        XCTAssertTrue(muted(h, NSRange(location: 2, length: 2)), "SYN-02: opening stars visible and muted on the caret line")
        XCTAssertTrue(muted(h, NSRange(location: 8, length: 2)), "SYN-02: closing stars visible and muted")
        XCTAssertTrue(font(h, 5).map(MarkdownStyler.isHeavy) ?? false, "SYN-02: the word is still bold")
    }

    func testSYN03_everyMarkFollowsTheSameRevealRule() {
        let text = "*it*\n~~st~~\n==hl==\n`co`\nlast"
        let h = EditorHarness("|")
        defer { h.tearDown() }
        h.view.selectedRange = NSRange(location: 0, length: 0)
        try? text.write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        h.reopen()
        let marks: [(String, Int, String)] = [("*it*", 1, "it"), ("~~st~~", 2, "st"), ("==hl==", 2, "hl"), ("`co`", 1, "co")]
        // Away: the last line holds the caret.
        h.caret((h.text as NSString).length)
        for (src, n, word) in marks {
            let r = range(h, src)
            XCTAssertTrue(hidden(h, NSRange(location: r.location, length: n)), "SYN-03: \(src) opening mark hidden away")
            XCTAssertTrue(hidden(h, NSRange(location: NSMaxRange(r) - n, length: n)), "SYN-03: \(src) closing mark hidden away")
            XCTAssertTrue(shown(h, range(h, word)), "SYN-03: the \(word) words stay readable")
        }
        let it = at(h, "it") + 0
        XCTAssertTrue(font(h, it)?.fontDescriptor.symbolicTraits.contains(.traitItalic) ?? false, "SYN-03: italic words are italic")
        XCTAssertNotNil(attribute(h, .strikethroughStyle, at(h, "st")), "SYN-03: strike draws a line through")
        XCTAssertNotNil(attribute(h, .backgroundColor, at(h, "hl")), "SYN-03: highlight has a pen background")
        let code = opened("Say `a == b` and `c == d`, `~~x~~` too, ==pen `==`==\n\nlast")
        defer { code.tearDown() }
        for mark in ["== b", "== d", "~~x", "~~`"] {
            XCTAssertGreaterThan((attribute(code, .font, at(code, mark)) as? UIFont)?.pointSize ?? 0, 5, "code keeps its \(mark)")
        }
        XCTAssertNil(attribute(code, .backgroundColor, at(code, "and")), "no pen between two codes")
        XCTAssertNil(attribute(code, .strikethroughStyle, at(code, "x~~")), "nor a strike in one")
        XCTAssertNotNil(attribute(code, .backgroundColor, at(code, "pen")), "a pen over words with code still shows")
        XCTAssertTrue(isMono(font(h, at(h, "co"))), "SYN-03: code keeps its monospace face")
        // On the caret's line: muted, visible.
        for (src, n, _) in marks {
            h.caret(at(h, src) + n)
            let r = range(h, src)
            XCTAssertTrue(muted(h, NSRange(location: r.location, length: n)), "SYN-03: \(src) opening mark shown muted on the caret line")
            XCTAssertTrue(muted(h, NSRange(location: NSMaxRange(r) - n, length: n)), "SYN-03: \(src) closing mark shown muted")
        }
        h.caret(at(h, "co"))
        XCTAssertTrue(isMono(font(h, at(h, "co"))), "SYN-03: code stays monospace with the caret on it")
    }

    func testSYN04_wikiLinksHideBracketsAndShowTheAlias() {
        let h = opened("[[Link]] and [[Target|Alias]]\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        XCTAssertTrue(hidden(h, NSRange(location: 0, length: 2)), "SYN-04: `[[` hidden")
        XCTAssertTrue(hidden(h, NSRange(location: 6, length: 2)), "SYN-04: `]]` hidden")
        XCTAssertEqual(attribute(h, .koreLink, 3) as? String, "Link", "SYN-04: the words carry their target")
        XCTAssertEqual(ink(h, 3), rgba(Tokens.accent, h), "SYN-04: the link is coloured")
        let alias = range(h, "[[Target|Alias]]")
        XCTAssertTrue(hidden(h, NSRange(location: alias.location, length: 9)), "SYN-04: `[[Target|` hidden, only the alias shows")
        XCTAssertTrue(hidden(h, NSRange(location: NSMaxRange(alias) - 2, length: 2)), "SYN-04: the closing `]]` hidden")
        XCTAssertTrue(shown(h, range(h, "Alias")), "SYN-04: the alias is readable")
        XCTAssertEqual(attribute(h, .koreLink, at(h, "Alias")) as? String, "Target", "SYN-04: the alias opens the target")
        XCTAssertEqual(ink(h, at(h, "Alias")), rgba(Tokens.accent, h), "SYN-04: the alias is coloured")
    }

    func testSYN05_webLinkHidesItsSyntaxAndShowsTheTextAsALink() {
        let h = EditorHarness("[text](url) end\nlast|")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        XCTAssertTrue(hidden(h, NSRange(location: 0, length: 1)), "SYN-05: `[` hidden")
        XCTAssertTrue(hidden(h, NSRange(location: 5, length: 6)), "SYN-05: `](url)` hidden")
        XCTAssertTrue(shown(h, NSRange(location: 1, length: 4)), "SYN-05: the text shows")
        XCTAssertEqual(attribute(h, .koreURL, 2) as? String, "url", "SYN-05: the text is the link")
        XCTAssertEqual(ink(h, 2), rgba(Tokens.accent, h), "SYN-05: the text reads as a link")
    }

    func testSYN07_listMarkersAreDrawnInAColumnOneLineHigh() {
        let h = EditorHarness("- dot\n- [ ] todo\n- [x] done\n1. one\nlast|")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let kinds: [(String, NoteLine.Item.Mark, Int)] = [("- dot", .bullet, 2), ("- [ ] todo", .task(.todo), 6), ("- [x] done", .task(.done), 6)]
        var textX: [CGFloat] = []
        h.view.layoutIfNeeded()
        let page = Drawing(h.view)
        for (line, kind, markLength) in kinds {
            let start = at(h, line)
            let marker = attribute(h, .koreMarker, start) as? ListMarker
            XCTAssertEqual(marker?.kind, kind, "SYN-07: \(line) draws a \(kind) marker")
            XCTAssertEqual(ink(h, start)[3], 0, "SYN-07: \(line) raw marker is invisible")
            let wordStart = start + markLength
            let r = rect(h, wordStart)
            XCTAssertLessThan(r.height, 30, "SYN-07: \(line) text sits in a line one body line high, got \(r)")
            XCTAssertGreaterThan(r.height, 14, "SYN-07: \(line) caret is a real height, got \(r)")
            textX.append(r.minX)
            let column = CGRect(x: r.minX - 24, y: r.midY - 10, width: 22, height: 20)
            XCTAssertTrue(page.hasInk(in: column), "SYN-07: \(line) shows its marker beside the words, in \(column)")
        }
        XCTAssertEqual(textX[0], textX[1], accuracy: 1, "SYN-07: bullets and tasks share one text column")
        XCTAssertEqual(textX[1], textX[2], accuracy: 1, "SYN-07: tasks and done tasks share one text column")
        XCTAssertGreaterThan(textX[0], 16, "SYN-07: the text is indented past the keyline, the gutter holds the marker")
        let one = at(h, "1. one")
        XCTAssertTrue(shown(h, NSRange(location: one, length: 3)), "SYN-07: a number is drawn as the item's own text")
    }

    func testSYN08_movingTheCaretBetweenListLinesSwapsWhichSyntaxShows() {
        let h = EditorHarness("- a **b**\n- c **d**|")
        defer { h.tearDown() }
        let b = at(h, "**b**"), d = at(h, "**d**")
        h.caret(at(h, "a"))
        XCTAssertTrue(muted(h, NSRange(location: b, length: 2)), "SYN-08: the caret line shows its stars")
        XCTAssertTrue(hidden(h, NSRange(location: d, length: 2)), "SYN-08: the other line hides its stars")
        let xActive = rect(h, at(h, "a")).minX
        h.caret(at(h, "c"))
        XCTAssertTrue(hidden(h, NSRange(location: b, length: 2)), "SYN-08: the previous line hid its syntax")
        XCTAssertTrue(muted(h, NSRange(location: d, length: 2)), "SYN-08: the new line revealed its syntax")
        let xAway = rect(h, at(h, "a")).minX
        XCTAssertEqual(xActive, xAway, accuracy: 24, "SYN-08: the text did not shift more than the marker width")
    }

    func testSYN09_keyboardDownReadsClean() {
        let h = EditorHarness("# H\n**b** and [[L]] and `c`\n- x **y**\nlast|")
        defer { h.tearDown() }
        h.caret(at(h, "**b**"))
        XCTAssertTrue(muted(h, NSRange(location: at(h, "**b**"), length: 2)), "SYN-09: control, the caret line shows its syntax")
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.05)
        XCTAssertNil(h.coordinator.styler.caret, "SYN-09: the styler has no caret with the keyboard down")
        XCTAssertTrue(hidden(h, NSRange(location: 0, length: 2)), "SYN-09: the heading `# ` is hidden")
        XCTAssertTrue(hidden(h, NSRange(location: at(h, "**b**"), length: 2)), "SYN-09: the bold stars are hidden")
        XCTAssertTrue(hidden(h, NSRange(location: at(h, "[[L]]"), length: 2)), "SYN-09: the link brackets are hidden")
        XCTAssertTrue(hidden(h, NSRange(location: at(h, "`c`"), length: 1)), "SYN-09: the code ticks are hidden")
        XCTAssertTrue(hidden(h, NSRange(location: at(h, "**y**"), length: 2)), "SYN-09: stars in a list item are hidden")
    }

    func testSYN17_aLinkInAHeadingKeepsTheHeadingSizeAndRevealsOnTheCaretLine() {
        let h = opened("## See [[Atlas]]\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let see = at(h, "See"), atlas = at(h, "Atlas")
        let body = Tokens.bodySize
        XCTAssertGreaterThan(font(h, see)?.pointSize ?? 0, body, "SYN-17: the heading is bigger than body")
        XCTAssertEqual(font(h, atlas)?.pointSize ?? 0, font(h, see)?.pointSize ?? 1, accuracy: 0.1, "SYN-17: the link keeps the heading size")
        XCTAssertEqual(ink(h, atlas), rgba(Tokens.accent, h), "SYN-17: link colour")
        XCTAssertTrue(hidden(h, NSRange(location: 0, length: 3)), "SYN-17: `## ` hidden with the caret away")
        // A tap on the words resolves the target.
        XCTAssertEqual(h.coordinator.link(at: point(h, atlas + 2), in: h.view), "Atlas", "SYN-17: a tap on the link opens its target")
        h.caret(see)
        XCTAssertTrue(muted(h, NSRange(location: 0, length: 3)), "SYN-17: the caret line reveals `## `")
        XCTAssertTrue(muted(h, NSRange(location: at(h, "[["), length: 2)), "SYN-17: and the brackets")
    }

    func testSYN18_aLinkInATaskOpensAndTheBoxToggles() {
        let h = opened("- [ ] Call [[Ada]]\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let marker = attribute(h, .koreMarker, 0) as? ListMarker
        XCTAssertEqual(marker?.kind, .task(.todo), "SYN-18: the task draws its checkbox")
        let ada = at(h, "Ada")
        XCTAssertEqual(ink(h, ada), rgba(Tokens.accent, h), "SYN-18: link colour in a task")
        XCTAssertEqual(h.coordinator.link(at: point(h, ada + 1), in: h.view), "Ada", "SYN-18: a tap on the words resolves the target")
        // A tap in the gutter ticks the box.
        let box = CGPoint(x: 20, y: rect(h, at(h, "Call")).midY)
        tap(h, at: box)
        XCTAssertEqual(h.text, "- [x] Call [[Ada]]\nlast", "SYN-18: the tap on the checkbox toggles it")
    }

    func testSYN26_calloutHidesItsSyntaxAwayAndKeepsTheFoldSign() {
        let h = opened("> [!note]- T\n> body\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let card = attribute(h, .koreCard, 0) as? CardPart
        XCTAssertNotNil(card, "SYN-26: the callout is a card")
        XCTAssertEqual(card?.icon, "Pencil", "SYN-26: the note kind has its icon")
        let syntax = NSRange(location: 0, length: at(h, "T"))
        XCTAssertTrue(hidden(h, syntax), "SYN-26: the syntax is hidden away from the caret")
        XCTAssertTrue(shown(h, range(h, "T")), "SYN-26: the title shows")
        XCTAssertTrue(h.text.hasPrefix("> [!note]- T"), "SYN-26: the fold sign stays in the text")
        h.caret(at(h, "T"))
        XCTAssertTrue(muted(h, syntax), "SYN-26: the caret line shows the syntax, fold sign included")
        h.save()
        XCTAssertTrue(h.file.hasPrefix("> [!note]- T"), "SYN-26: the fold sign survives a save")
    }

    /// A plain quote is its indent and its quieter ink: no card, no rule beside it.
    func testSYN39_quoteIsSetInWithNothingDrawnBesideIt() {
        let h = opened("> Bring less\n> than you need\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        for words in ["Bring", "than"] {
            let start = at(h, words)
            XCTAssertNil(attribute(h, .koreCard, start), "SYN-39: nothing is drawn beside \(words)")
            XCTAssertEqual((attribute(h, .paragraphStyle, start) as? NSParagraphStyle)?.headIndent, Tokens.space4, "SYN-39: \(words) is set in")
            XCTAssertEqual(ink(h, start), rgba(Tokens.textSecondary, h), "SYN-39: \(words) is quieter")
        }
    }

    /// What a title hides stays hidden under the title's own ink: its date's
    /// chip was drawn over the raw date, and its links showed their brackets.
    func testSYN26c_calloutTitleHidesItsInlineMarks() {
        let title = "Trip [[2031-03-04]] with [[Ada Moss|Ada]], **maps**, `code` and [the guide](https://example.com/guide)"
        let h = opened("> [!note] \(title)\n> body [[2031-03-04]]\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        for syntax in ["[[2031-03-04]]", "[[Ada Moss|", "**", "`", "](https://example.com/guide)"] {
            XCTAssertTrue(hidden(h, range(h, syntax)), "SYN-26: \(syntax) stays hidden in the title")
        }
        XCTAssertEqual((attribute(h, .koreChips, 0) as? DateChips)?.chips.contains { !$0.label.isEmpty }, true, "SYN-26: the date draws as its chip")
        XCTAssertEqual(ink(h, at(h, "Trip")), rgba(MarkdownStyler.calloutTone("note"), h), "SYN-26: the words keep the callout's ink")
        XCTAssertTrue(["Trip", "Ada]]", "maps", "the guide"].allSatisfy { font(h, at(h, $0)).map(MarkdownStyler.isHeavy) ?? false }, "SYN-26: the whole title reads semibold")
        h.caret(at(h, "with"))
        XCTAssertTrue(muted(h, NSRange(location: at(h, "[[Ada Moss|"), length: 11)), "SYN-26: the caret's line shows them muted")
    }

    func testSYN03b_boldInsideItalicAndItalicInsideBold() {
        let h = opened("*\"one **two** three\"* and **four *five* six**\n***seven*** __eight__ _nine *ten*_ **_eleven *twelve*_**\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let text = h.text as NSString
        for i in 0..<text.length where text.character(at: i) == 42 || text.character(at: i) == 95 {
            XCTAssertTrue(hidden(h, NSRange(location: i, length: 1)), "SYN-03: the mark at \(i) is hidden")
        }
        let italic = { (word: String) in self.font(h, self.at(h, word))?.fontDescriptor.symbolicTraits.contains(.traitItalic) ?? false }
        let heavy = { (word: String) in self.font(h, self.at(h, word)).map(MarkdownStyler.isHeavy) ?? false }
        for word in ["one", "three", "nine", "ten"] { XCTAssertTrue(italic(word) && !heavy(word), "SYN-03: \(word) is italic") }
        for word in ["four", "six", "eight"] { XCTAssertTrue(heavy(word) && !italic(word), "SYN-03: \(word) is bold") }
        for word in ["two", "five", "seven", "eleven", "twelve"] { XCTAssertTrue(heavy(word) && italic(word), "SYN-03: \(word) is both") }
        let link = opened("See https://example.com/_my_dir_/x now\nlast")
        defer { link.tearDown() }
        link.caret((link.text as NSString).length)
        XCTAssertFalse(hidden(link, range(link, "_my_dir_")), "SYN-03: an address keeps its underscores")
    }

    func testSYN27_everyRowEndsBeingATableWithItsHeader() {
        let h = opened("words\n\n| b | c |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n\nlast")
        defer { h.tearDown() }
        let isTable = { (row: String) in (self.attribute(h, .koreCard, self.at(h, row)) as? CardPart)?.grid == true }
        XCTAssertTrue(isTable("| 3"), "SYN-27: the last row is a table's")
        h.caret(at(h, "| b"))
        h.type("x")
        for row in ["|---", "| 1", "| 3"] { XCTAssertFalse(isTable(row), "SYN-27: \(row) is words once the header is") }
        h.backspace()
        for row in ["| b", "|---", "| 1", "| 3"] { XCTAssertTrue(isTable(row), "SYN-27: \(row) is a table's again") }
        h.view.textStorage.replaceCharacters(in: NSRange(location: at(h, " c |"), length: 0), with: "\n")
        for row in ["|---", "| 1", "| 3"] { XCTAssertFalse(isTable(row), "SYN-27: \(row) is words once a newline cuts the header") }
    }

    func testSHP16b_aDividerDrawsAHairlineAndShowsItsMarksOnTheCaretLine() {
        for mark in ["---", "* * *", "___"] {
            let h = opened("above\n\n\(mark)\n\nlast")
            defer { h.tearDown() }
            h.caret((h.text as NSString).length)
            let line = range(h, mark)
            XCTAssertNotNil(attribute(h, .koreRule, line.location), "SHP-16: \(mark) draws as a hairline")
            XCTAssertNil(attribute(h, .koreMarker, line.location), "SHP-16: \(mark) is no list item")
            XCTAssertEqual(ink(h, line.location)[3], 0, "SHP-16: the marks of \(mark) are out of sight")
            let place = rect(h, at(h, "last")).minY
            h.caret(line.location)
            XCTAssertTrue(muted(h, line), "SHP-16: \(mark) shows muted on the caret's line")
            XCTAssertNil(attribute(h, .koreRule, line.location), "SHP-16: no hairline over \(mark)")
            XCTAssertEqual(rect(h, at(h, "last")).minY, place, accuracy: 0.5, "SHP-16: nothing moves as the caret comes")
        }
        let h = opened("- item\n* * *\nwords\n\nlast")
        defer { h.tearDown() }
        let indent = { (word: String) in (self.attribute(h, .paragraphStyle, self.at(h, word)) as? NSParagraphStyle)?.headIndent }
        XCTAssertEqual(indent("words"), indent("last"), "SHP-16: the words under a divider are no list item's")
        h.caret(NSMaxRange(range(h, "* * *")))
        h.ret()
        XCTAssertFalse(h.marked.contains("* |"), "SHP-16: Return after a divider starts no bullet")
    }

    /// Tauri #980: a callout is a tinted block rounded on every corner, with
    /// no bar of its ink down the left edge.
    func testSYN26b_calloutIsATintedBlockWithNoSideBar() {
        let h = opened("> [!warning] Mind\n> body line\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        h.view.layoutIfNeeded()
        let page = Drawing(h.view)
        let body = rect(h, at(h, "body"))
        // The block's left edge: one space4 left of the body text.
        let edge = body.minX - Tokens.space4
        let inside = page.pixel(edge + 1.5, body.midY)
        let wash = page.pixel(edge + 8, body.midY)
        let beside = page.pixel(edge - 6, body.midY)
        XCTAssertEqual(inside, wash, "SYN-26b: no bar down the left edge, the wash reaches it")
        XCTAssertNotEqual(wash, beside, "SYN-26b: the block is tinted")
    }

    func testTablePassMeasuresEachCellOnceIncludingTheWidestActiveRow() {
        let text = "|a|b|\n|---|---|\n|wide|x|\n|y|z|" as NSString
        var layout = EditorSyntax.TableLayout()
        var calls = 0, offset = 0
        let page = EditorSyntax.TablePage(width: 50, pad: 0, margin: 0) { raw, _ in
            calls += 1
            return CGFloat(raw.count)
        }
        while offset < text.length {
            let line = text.lineRange(for: NSRange(location: offset, length: 0))
            let active = text.substring(with: line).contains("wide")
            XCTAssertTrue(layout.advance(text, line, active: active, on: page))
            offset = NSMaxRange(line)
        }
        XCTAssertEqual(calls, 6)
        XCTAssertEqual(layout.edges, [0, 40, 50])
    }

    func testSYN27_aTableDrawsAlignedCellsAndNoPipesOnTheCaretLine() {
        let h = opened("| a | bbb |\n|---|---|\n| 1111 | 2 |\nlast")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        let sep = range(h, "|---|---|")
        XCTAssertTrue(hidden(h, sep), "SYN-27: the separator row is hidden")
        XCTAssertTrue(hidden(h, NSRange(location: 0, length: 1)), "SYN-27: the pipes are hidden")
        let b = at(h, "bbb"), two = at(h, "2 |")
        XCTAssertEqual(rect(h, b).minX, rect(h, two).minX, accuracy: 1.5, "SYN-27: the second column lines up across rows")
        h.caret(at(h, "1111"))
        XCTAssertTrue(hidden(h, NSRange(location: at(h, "| 1111"), length: 1)), "SYN-27: the caret row stays a table's")
    }

    func testSYN28_theCaretNeverOpensTheProperties() {
        let h = opened("---\ntags: [a]\n---\nbody\nmore")
        defer { h.tearDown() }
        let fm = range(h, "---\ntags: [a]\n---\n")
        for place in [(h.text as NSString).length, NSMaxRange(fm), at(h, "tags"), 0] {
            h.caret(place)
            XCTAssertGreaterThanOrEqual(h.view.selectedRange.location, NSMaxRange(fm), "SYN-28: the caret asked at \(place) stays in the text")
            XCTAssertTrue(hidden(h, fm), "SYN-28: no raw YAML with the caret asked at \(place)")
        }
        h.select(NSRange(location: 0, length: (h.text as NSString).length))
        XCTAssertEqual(h.marked, "---\ntags: [a]\n---\n[body\nmore]", "SYN-28: all of it is all of the text")
    }

    func testSYN29_hiddenRunsKeepZeroWidthAtEveryDynamicTypeSize() {
        let h = EditorHarness("a **bold** b [[L]]\nlast|")
        defer { h.tearDown() }
        let original = Tokens.bodySize
        defer { Tokens.bodySize = original; h.coordinator.styler.resize(h.view.textStorage) }
        h.caret((h.text as NSString).length)
        let stars = NSRange(location: 2, length: 2)
        for category in [UIContentSizeCategory.extraSmall, .large, .accessibilityExtraExtraExtraLarge] {
            Tokens.bodySize = Tokens.scaledBody(category)
            h.coordinator.styler.resize(h.view.textStorage)
            EditorHarness.spin(0.02)
            XCTAssertTrue(hidden(h, stars), "SYN-29: stars still hidden at \(category.rawValue) (body \(Tokens.bodySize))")
            XCTAssertEqual(font(h, 2)?.pointSize ?? 0, 0.01, accuracy: 0.001, "SYN-29: the hidden font does not scale at \(category.rawValue)")
            XCTAssertEqual((attribute(h, .kern, 2) as? CGFloat) ?? 0, 0, accuracy: 0.001, "SYN-29: no kern added to hidden syntax at \(category.rawValue)")
            XCTAssertTrue(hidden(h, NSRange(location: at(h, "[["), length: 2)), "SYN-29: brackets hidden at \(category.rawValue)")
        }
    }

    // MARK: BLK: blocks

    /// The drag a finger makes: hold on `from`, slide to `to`, let go.
    @discardableResult
    private func drag(_ h: EditorHarness, from: String, to: String, x: CGFloat = 8, finish: UIGestureRecognizer.State = .ended) -> Bool {
        guard let blocks = h.coordinator.blockDrag else { XCTFail("no block drag"); return false }
        let a = CGPoint(x: x, y: point(h, at(h, from)).y)
        let b = CGPoint(x: x, y: point(h, at(h, to)).y)
        guard blocks.begin(at: a) else { return false }
        for i in 1...6 {
            let t = CGFloat(i) / 6
            blocks.track(.changed, at: CGPoint(x: x, y: a.y + (b.y - a.y) * t))
            EditorHarness.spin(0.02)
        }
        blocks.track(finish, at: b)
        EditorHarness.spin(0.9)
        return true
    }

    func testBLK05_aGroupActionAppliesToEverySelectedBlockAndKeepsTheOrder() {
        let h = EditorHarness("a\nb\nc\nd|")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "b"))
        selector.select(at(h, "d"))
        XCTAssertEqual(selector.starts, [at(h, "b"), at(h, "d")], "BLK-05: two blocks are selected, top to bottom")
        selector.move(up: true)
        XCTAssertEqual(h.text, "b\na\nd\nc", "BLK-05: both blocks moved up one place")
        selector.clear()
        selector.select(at(h, "b"))
        selector.select(at(h, "d"))
        selector.setKind(.task)
        XCTAssertEqual(h.text, "- [ ] b\na\n- [ ] d\nc", "BLK-05: Turn into applies to both, order kept")
        selector.clear()
        selector.select(at(h, "- [ ] b"))
        selector.select(at(h, "- [ ] d"))
        selector.remove()
        XCTAssertEqual(h.text, "a\nc", "BLK-05: Delete removes both blocks, order of the rest kept")
    }

    func testBLK05b_theSelectionStillPointsAtItsBlocksAfterTurnInto() {
        // The action bar keeps the selection after Turn into: a Delete next must hit the same blocks.
        let h = EditorHarness("a\nb\nc\nd|")
        defer { h.tearDown() }
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "b"))
        selector.select(at(h, "d"))
        selector.setKind(.task)
        XCTAssertEqual(h.text, "a\n- [ ] b\nc\n- [ ] d", "BLK-05: setup")
        selector.remove()
        XCTAssertEqual(h.text, "a\nc", "BLK-05: Delete after Turn into removes the same two blocks, got \(h.text.debugDescription)")
    }

    func testBLK06_holdAndDragInTheMarginWhileTypingMovesTheBlockOnceOnDrop() {
        let h = EditorHarness("a\nb\nc\nd|")
        defer { h.tearDown() }
        XCTAssertTrue(h.view.isFirstResponder, "BLK-06: the keyboard is up")
        guard let blocks = h.coordinator.blockDrag else { return XCTFail("no block drag") }
        let press = FakePress()
        press.at = CGPoint(x: 150, y: point(h, at(h, "b")).y)
        XCTAssertFalse(blocks.gestureRecognizerShouldBegin(press), "BLK-06: while typing a hold in the text places the caret, it does not lift")
        press.at = CGPoint(x: 8, y: point(h, at(h, "b")).y)
        XCTAssertTrue(blocks.gestureRecognizerShouldBegin(press), "BLK-06: a hold in the left margin lifts the block")
        let a = press.at
        XCTAssertTrue(blocks.begin(at: a), "BLK-06: the block lifts")
        let b = CGPoint(x: 8, y: point(h, at(h, "d")).y)
        for i in 1...6 { blocks.track(.changed, at: CGPoint(x: 8, y: a.y + (b.y - a.y) * CGFloat(i) / 6)); EditorHarness.spin(0.02) }
        XCTAssertEqual(h.text, "a\nb\nc\nd", "BLK-06: the text itself does not change while the finger moves")
        blocks.track(.ended, at: b)
        EditorHarness.spin(0.9)
        XCTAssertEqual(h.text, "a\nc\nd\nb", "BLK-06: the drop moves the block")
        settle(h)
        XCTAssertEqual(h.file, "a\nc\nd\nb", "BLK-06: the drop saved")
        h.undo()
        XCTAssertEqual(h.text, "a\nb\nc\nd", "BLK-06: the drop was one edit, one Undo puts it back")
    }

    func testBLK07_aListItemTakesItsChildrenAlong() {
        let h = EditorHarness("- a\n\t- a1\n- b\n- c|")
        defer { h.tearDown() }
        XCTAssertTrue(drag(h, from: "- a\n", to: "- b"), "BLK-07: the item lifts")
        XCTAssertNotEqual(h.text, "- a\n\t- a1\n- b\n- c", "BLK-07: the block moved")
        XCTAssertTrue(h.text.contains("- a\n\t- a1"), "BLK-07: the child went with its parent, got \(h.text.debugDescription)")
        XCTAssertTrue(h.text.range(of: "- b")!.lowerBound < h.text.range(of: "- c")!.lowerBound, "BLK-07: the others kept their order")
    }

    func testBLK07b_anItemDroppedAmongAnotherItemsChildrenNestsUnderIt() {
        // BM 'nests an item dropped among another item's children'.
        let h = EditorHarness("- a\n\t- a1\n\t- a2\n- b\n\t- b1|")
        defer { h.tearDown() }
        XCTAssertTrue(drag(h, from: "- b\n", to: "- a2"), "BLK-07: the item lifts")
        XCTAssertEqual(h.text, "- a\n\t- a1\n\t- b\n\t\t- b1\n\t- a2", "BLK-07: dropped among a's children it nests there, its child one level deeper")
    }

    func testBLK08_aCodeFenceMovesWhole() {
        let h = EditorHarness("a\n```\nx\ny\n```\nb\nc|")
        defer { h.tearDown() }
        XCTAssertTrue(drag(h, from: "x\n", to: "b\n"), "BLK-08: holding the fence lifts it")
        XCTAssertNotEqual(h.text, "a\n```\nx\ny\n```\nb\nc", "BLK-08: the fence moved")
        XCTAssertTrue(h.text.contains("```\nx\ny\n```"), "BLK-08: the whole fence moved, closing fence included, got \(h.text.debugDescription)")
        XCTAssertTrue(h.text.hasPrefix("a\n"), "BLK-08: the line above stayed first")
    }

    func testBLK09_frontmatterNeverMoves() {
        let h = EditorHarness("---\ntags: [a]\n---\nbody\nmore|")
        defer { h.tearDown() }
        guard let blocks = h.coordinator.blockDrag else { return XCTFail("no block drag") }
        let fm = BlockModel.protectedRanges(h.text as NSString).frontmatter
        XCTAssertNotNil(fm, "BLK-09: setup, the frontmatter is protected")
        // The properties are not drawn: a hold on their place lifts nothing of them.
        let original = h.text
        let lifted = blocks.begin(at: CGPoint(x: 8, y: point(h, at(h, "tags")).y))
        if lifted { blocks.track(.changed, at: CGPoint(x: 8, y: point(h, at(h, "more")).y)); blocks.track(.ended, at: CGPoint(x: 8, y: point(h, at(h, "more")).y)); EditorHarness.spin(0.9) }
        XCTAssertEqual(h.text, original, "BLK-09: dragging the properties changes nothing (lifted: \(lifted))")
        _ = h.view.resignFirstResponder()
        // A block dragged to the very top stays under the properties.
        XCTAssertTrue(drag(h, from: "more", to: "body"), "BLK-09: setup, a body line lifts")
        XCTAssertTrue(h.text.hasPrefix("---\ntags: [a]\n---\n"), "BLK-09: the properties are still first, got \(h.text.debugDescription)")
        blocks.track(.cancelled, at: .zero)
    }

    func testBLK10_dragToTheEdgeOfALongNoteScrollsAndDropsInTheRightGap() {
        let lines = (1...120).map { "line \($0)" }
        let h = EditorHarness(lines.joined(separator: "\n") + "|")
        defer { h.tearDown() }
        _ = h.view.resignFirstResponder()
        for _ in 0..<3 {
            h.view.setContentOffset(CGPoint(x: 0, y: -h.view.adjustedContentInset.top), animated: false)
            EditorHarness.spin(0.1)
        }
        guard let blocks = h.coordinator.blockDrag else { return XCTFail("no block drag") }
        let start = CGPoint(x: 8, y: point(h, at(h, "line 3\n")).y)
        XCTAssertTrue(blocks.begin(at: start), "BLK-10: the block lifts (point \(start), offset \(h.view.contentOffset), line 3 caret \(rect(h, at(h, "line 3\n"))))")
        let bottom = h.view.contentOffset.y + h.view.bounds.height - 4
        for _ in 0..<12 {
            blocks.track(.changed, at: CGPoint(x: 8, y: bottom))
            EditorHarness.spin(0.1)
        }
        XCTAssertGreaterThan(h.view.contentOffset.y, 40, "BLK-10: holding at the bottom edge scrolls the page toward the end")
        // Back in the middle the page rests, and the block lands under the finger.
        let finger = CGPoint(x: 8, y: h.view.contentOffset.y + h.view.bounds.height / 2)
        let under = h.view.closestPosition(to: CGPoint(x: 60, y: finger.y)).map { h.view.offset(from: h.view.beginningOfDocument, to: $0) } ?? 0
        let target = (h.text as NSString).lineIndex(at: under)
        XCTAssertGreaterThan(target, 5, "BLK-10: the middle of the page is past where the drag began")
        blocks.track(.changed, at: finger)
        EditorHarness.spin(0.1)
        blocks.track(.ended, at: finger)
        EditorHarness.spin(0.9)
        var left = h.text.components(separatedBy: "\n")
        let landed = left.firstIndex(of: "line 3") ?? 0
        XCTAssertLessThanOrEqual(abs(landed - target), 1, "BLK-10: it lands in the gap at the finger, line \(target), and it is line \(landed)")
        left.remove(at: landed)
        XCTAssertEqual(left, lines.filter { $0 != "line 3" }, "BLK-10: every other line stays where it was")
    }

    func testBLK11_aCancelledDragChangesNothingAndWritesNothing() {
        let h = EditorHarness("a\nb\nc\nd|")
        defer { h.tearDown() }
        h.save()
        let before = try? FileManager.default.attributesOfItem(atPath: h.root.appendingPathComponent(h.path).path)[.modificationDate] as? Date
        XCTAssertTrue(drag(h, from: "b", to: "d", finish: .cancelled), "BLK-11: the block lifts")
        XCTAssertEqual(h.text, "a\nb\nc\nd", "BLK-11: the block returned")
        EditorHarness.spin(1.1)
        XCTAssertEqual(h.file, "a\nb\nc\nd", "BLK-11: nothing changed on disk")
        let after = try? FileManager.default.attributesOfItem(atPath: h.root.appendingPathComponent(h.path).path)[.modificationDate] as? Date
        XCTAssertEqual(before, after, "BLK-11: the file was not even rewritten")
        XCTAssertFalse(BlockDrag.holding, "BLK-11: the hold is over")
        XCTAssertFalse(h.view.undoManager?.canUndo ?? false, "BLK-11: nothing to undo")
    }

    /// A save on its way when the block lifted met another writer's lines:
    /// they come in, and the block goes back.
    func testAMergedSaveSendsTheHeldBlockBack() throws {
        let h = EditorHarness("a\nb\nc|")
        defer { h.tearDown() }
        h.save()
        h.type("d")
        try "new\na\nb\nc".write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        let blocks = try XCTUnwrap(h.coordinator.blockDrag), start = CGPoint(x: 8, y: point(h, at(h, "b")).y)
        let end = CGPoint(x: 8, y: point(h, at(h, "c")).y + 14)
        XCTAssertTrue(blocks.begin(at: start))
        blocks.track(.changed, at: end)
        h.save()
        blocks.track(.ended, at: end)
        EditorHarness.spin(0.9)
        XCTAssertEqual(h.text, "new\na\nb\ncd")
    }

    /// The app itself changed the text under the block (a tag's fields, a
    /// restore): the block goes back, and no place past the end is read.
    func testABlockHeldOverATextThatChangedGoesBack() {
        let h = EditorHarness("a\nb\nc\nd|")
        defer { h.tearDown() }
        guard let blocks = h.coordinator.blockDrag else { return XCTFail("no block drag") }
        let start = CGPoint(x: 8, y: point(h, at(h, "d")).y)
        XCTAssertTrue(blocks.begin(at: start))
        blocks.track(.changed, at: CGPoint(x: 8, y: start.y - 40))
        h.coordinator.transformText { _ in "x" }
        blocks.track(.ended, at: CGPoint(x: 8, y: start.y - 40))
        EditorHarness.spin(0.9)
        XCTAssertEqual(h.text, "x")
    }

    func testBLK15_aHoldOnALinkTagCodeOrFrontmatterIsNotLinkable() {
        let h = opened("---\ntags: [a]\n---\nplain [[Atlas]] #tag `code` [t](https://a.io) word")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        XCTAssertTrue(h.coordinator.linkable(range(h, "plain"), in: h.view), "BLK-15: control, a plain word can be linked")
        XCTAssertTrue(h.coordinator.linkable(range(h, "word"), in: h.view), "BLK-15: control, the last word can be linked")
        XCTAssertFalse(h.coordinator.linkable(range(h, "Atlas"), in: h.view), "BLK-15: a wiki link does not open the lens")
        XCTAssertFalse(h.coordinator.linkable(range(h, "#tag"), in: h.view), "BLK-15: a tag does not open the lens")
        XCTAssertFalse(h.coordinator.linkable(range(h, "code"), in: h.view), "BLK-15: code does not open the lens")
        XCTAssertFalse(h.coordinator.linkable(range(h, "tags"), in: h.view), "BLK-15: frontmatter does not open the lens")
        XCTAssertFalse(h.coordinator.linkable(NSRange(location: at(h, "t](https"), length: 1), in: h.view), "BLK-15: a web link's words do not open the lens")
    }

    func testBLK18_droppingABlockOnTheSameDayChangesNothing() {
        let h = EditorHarness("a\nb\nc|")
        defer { h.tearDown() }
        let drop = DayDrop.shared
        let today = Calendar.current.startOfDay(for: .now)
        let other = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        var moves: [Date] = []
        let saved = (drop.enabled, drop.source, drop.move, drop.days, drop.cells)
        defer { drop.enabled = saved.0; drop.source = saved.1; drop.move = saved.2; drop.days = saved.3; drop.cells = saved.4; drop.end() }
        drop.enabled = true
        drop.source = today
        drop.days = [today, other]
        var lands = true
        drop.move = { block, day in
            moves.append(day)
            return lands ? VaultStore.MovedBlock(path: "daily/x.md", landing: .init(piece: block, text: block, at: 0)) : nil
        }
        guard let blocks = h.coordinator.blockDrag else { return XCTFail("no block drag") }
        // The strip's days sit above the page, in window points.
        let origin = h.view.convert(CGPoint(x: 0, y: -60), to: h.window)
        drop.cells = [0: CGRect(x: 0, y: origin.y - 20, width: 100, height: 40), 1: CGRect(x: 200, y: origin.y - 20, width: 100, height: 40)]
        func carry(toDayAtX x: CGFloat) {
            let a = CGPoint(x: 8, y: point(h, at(h, "b")).y)
            XCTAssertTrue(blocks.begin(at: a), "BLK-18: the block lifts")
            blocks.track(.changed, at: CGPoint(x: x, y: -60))
            EditorHarness.spin(0.1)
            blocks.track(.ended, at: CGPoint(x: x, y: -60))
            EditorHarness.spin(0.9)
        }
        carry(toDayAtX: 50)
        XCTAssertEqual(moves, [], "BLK-18: the same day is not a target, nothing moved")
        XCTAssertEqual(h.text, "a\nb\nc", "BLK-18: the block stayed where it was")
        // A day that can't be written: the block stays here.
        lands = false
        carry(toDayAtX: 250)
        XCTAssertEqual(moves, [other], "BLK-18: the other day was asked")
        XCTAssertEqual(h.text, "a\nb\nc", "BLK-18: a failed move leaves the block on the page")
        lands = true
        moves = []
        // Control: another day takes it.
        carry(toDayAtX: 250)
        XCTAssertEqual(moves, [other], "BLK-18: control, a different day receives the block")
        XCTAssertEqual(h.text, "a\nc", "BLK-18: control, the block left the page")
        // Undo, when the day's note can no longer give the lines back.
        let takeBack = drop.takeBack
        defer { drop.takeBack = takeBack; drop.moved = nil }
        drop.takeBack = { _ in false }
        drop.moved?.undo()
        EditorHarness.spin(0.2)
        XCTAssertEqual(h.text, "a\nc", "BLK-18: the lines stay in one note only")
        drop.takeBack = { _ in true }
        drop.moved?.undo()
        EditorHarness.spin(0.2)
        XCTAssertEqual(h.text, "a\nb\nc", "BLK-18: Undo brings the block back")
    }

    /// A block that goes to a day leaves as a deleted one does: no empty line
    /// in its place, and its list counts on. Undo puts it where it was, also
    /// when the note has a new line by then.
    func testABlockTakenToADayLeavesNoEmptyLineAndItsListCountsOn() throws {
        let drop = DayDrop.shared, saved = (drop.enabled, drop.source, drop.move, drop.days, drop.cells, drop.takeBack)
        defer { (drop.enabled, drop.source, drop.move, drop.days, drop.cells, drop.takeBack) = saved; drop.moved = nil; drop.end() }
        let today = Calendar.current.startOfDay(for: .now)
        drop.enabled = true
        drop.source = today
        drop.days = [today, try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))]
        drop.move = { block, _ in VaultStore.MovedBlock(path: "daily/x.md", landing: .init(piece: block, text: block, at: 0)) }
        drop.takeBack = { _ in true }
        for (text, left) in [("One\n\nTwo\n\nThree", "One\n\nThree"), ("One\n\nTwo", "One"), ("1. One\n2. Two\n3. Three", "1. One\n2. Three")] {
            let h = EditorHarness(text + "|")
            defer { h.tearDown() }
            let blocks = try XCTUnwrap(h.coordinator.blockDrag)
            let top = h.view.convert(CGPoint(x: 0, y: -60), to: h.window).y
            drop.cells = [1: CGRect(x: 200, y: top - 20, width: 100, height: 40)]
            XCTAssertTrue(blocks.begin(at: CGPoint(x: 8, y: point(h, at(h, "Two")).y)))
            blocks.track(.changed, at: CGPoint(x: 250, y: -60))
            EditorHarness.spin(0.1)
            blocks.track(.ended, at: CGPoint(x: 250, y: -60))
            EditorHarness.spin(0.9)
            XCTAssertEqual(h.text, left)
            h.view.edit(NSRange(location: 0, length: 0), "Zero\n\n")
            drop.moved?.undo()
            EditorHarness.spin(0.2)
            XCTAssertEqual(h.text, "Zero\n\n" + text, "Undo")
        }
    }

    /// The note's title stays on top: a block let go over it lands under it, and makes room nowhere else.
    func testABlockDraggedOverTheTitleLandsUnderIt() {
        let h = EditorHarness("# T\na\nb|")
        defer { h.tearDown() }
        XCTAssertTrue(drag(h, from: "b", to: "# T"))
        XCTAssertEqual(h.text, "# T\nb\na")
    }

    func testBLK19_movingASectionToAnotherNoteRemovesItHereAndAppendsThere() {
        let h = EditorHarness("intro\n## Sec\n- a\n- b\n## Next\nkeep|")
        defer { h.tearDown() }
        try? "# Other\n".write(to: h.root.appendingPathComponent("notes/Other.md"), atomically: true, encoding: .utf8)
        h.save()
        guard let selector = h.coordinator.blockSelector else { return XCTFail("no selector") }
        selector.select(at(h, "## Sec"))
        selector.moveToNote(note("notes/Other.md", "Other"))
        EditorHarness.spin(0.2)
        h.save()
        XCTAssertFalse(h.text.contains("## Sec"), "BLK-19: the section left this note, got \(h.text.debugDescription)")
        XCTAssertTrue(h.text.contains("intro") && h.text.contains("keep"), "BLK-19: the rest stayed")
        let other = (try? String(contentsOf: h.root.appendingPathComponent("notes/Other.md"), encoding: .utf8)) ?? ""
        XCTAssertTrue(other.hasPrefix("# Other\n"), "BLK-19: the other note kept its text")
        XCTAssertTrue(other.contains("## Sec"), "BLK-19: the section was appended there, got \(other.debugDescription)")
        XCTAssertEqual(h.file, NoteEditor.Coordinator.unseeded(h.text), "BLK-19: this note's file was saved")
    }

    // MARK: UND

    func testUND01_undoATypedWordRemovesTheWholeWord() {
        withBullet(false) {
            let h = EditorHarness("|")
            defer { h.tearDown() }
            h.type("hello")
            XCTAssertEqual(h.text, "hello")
            h.undo()
            XCTAssertEqual(h.text, "", "UND-01: one Undo removes the typed word, got \(h.text.debugDescription)")
        }
    }

    func testUND07_undoAfterDragMovingABlockPutsItBack() {
        let h = EditorHarness("- a\n- b\n- c|")
        defer { h.tearDown() }
        XCTAssertTrue(drag(h, from: "- a", to: "- c"), "UND-07: the block lifts")
        XCTAssertEqual(h.text, "- b\n- c\n- a", "UND-07: setup, the drag moved it")
        h.undo()
        XCTAssertEqual(h.text, "- a\n- b\n- c", "UND-07: Undo puts the block back")
        XCTAssertLessThanOrEqual(h.view.selectedRange.location, (h.text as NSString).length, "UND-07: the caret is inside the text")
        XCTAssertNotNil(attribute(h, .koreMarker, 0), "UND-07: the restored lines are styled as list items")
        h.redo()
        XCTAssertEqual(h.text, "- b\n- c\n- a", "UND-07: Redo moves it again")
    }

    func testUND12_undoAfterLinkSelectionBringsThePlainWordsBack() {
        let h = EditorHarness("a word b")
        defer { h.tearDown() }
        h.view.selectedRange = NSRange(location: 2, length: 4)
        h.coordinator.link(NSRange(location: 2, length: 4), words: "word", to: note("notes/Atlas.md", "Atlas"), in: h.view)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "a [[Atlas|word]] b", "UND-12: setup, the words became a link, got \(h.text.debugDescription)")
        h.undo()
        XCTAssertEqual(h.text, "a word b", "UND-12: Undo gives the plain words back")
    }

    func testUND13_undoAfterReplaceAllInFind() {
        let h = EditorHarness("one beta two beta|")
        defer { h.tearDown() }
        // Replace All as the find bar runs it.
        guard let find = h.view.findInteraction else { return XCTFail("UND-13: find is not enabled") }
        find.presentFindNavigator(showingReplace: true)
        EditorHarness.spin(0.4)
        guard let session = find.activeFindSession else { return XCTFail("UND-13: no find session") }
        session.replaceAll(searchQuery: "beta", replacementString: "pilot", options: nil)
        find.dismissFindNavigator()
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "one pilot two pilot", "UND-13: setup, Replace All wrote")
        h.undo()
        XCTAssertEqual(h.text, "one beta two beta", "UND-13: one Undo takes the replace back")
    }

    func testUND16_undoAfterTickingATaskByTap() {
        let h = EditorHarness("- [ ] Call Ada\nlast|")
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        tap(h, at: CGPoint(x: 20, y: rect(h, at(h, "Call")).midY))
        XCTAssertEqual(h.text, "- [x] Call Ada\nlast", "UND-16: setup, the tap ticked it")
        h.undo()
        XCTAssertEqual(h.text, "- [ ] Call Ada\nlast", "UND-16: Undo unticks it")
    }

    func testUND18_undoPastTheNoteOpenDoesNothing() {
        let h = opened("# Title\nbody")
        defer { h.tearDown() }
        XCTAssertFalse(h.view.undoManager?.canUndo ?? true, "UND-18: the stack is empty at load")
        h.undo()
        XCTAssertEqual(h.text, "# Title\nbody", "UND-18: Undo on a fresh note does not blank or change it")
        h.caret((h.text as NSString).length)
        h.type("!")
        h.undo()
        h.undo()
        h.undo()
        XCTAssertEqual(h.text, "# Title\nbody", "UND-18: undoing past the first edit stops at the opened text")
        XCTAssertFalse(h.view.undoManager?.canUndo ?? true, "UND-18: nothing left to undo")
    }

    func testUND22_shakeAndTheEditMenuOfferUndoAndRedo() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        XCTAssertTrue(UIApplication.shared.applicationSupportsShakeToEdit, "UND-22: shake to undo is on")
        h.type("b")
        XCTAssertNotNil(h.view.undoManager, "UND-22: the view has an undo manager for the shake and the menu")
        XCTAssertTrue(h.view.undoManager?.canUndo ?? false, "UND-22: Undo is on offer after typing")
        h.undo()
        XCTAssertEqual(h.text, "a", "UND-22: Undo works")
        XCTAssertTrue(h.view.undoManager?.canRedo ?? false, "UND-22: Redo is on offer after Undo")
        h.redo()
        XCTAssertEqual(h.text, "ab", "UND-22: Redo works")
    }

    func testUND25_undoInA5000LineNoteIsFastAndScrollsTheCaretIntoView() {
        let lines = (1...5000).map { "- line number \($0) with some words" }
        let h = opened(lines.joined(separator: "\n"))
        defer { h.tearDown() }
        let middle = at(h, "line number 2500 ")
        h.caret(middle)
        h.type("XYZ")
        h.view.setContentOffset(.zero, animated: false)
        EditorHarness.spin(0.05)
        let start = DispatchTime.now().uptimeNanoseconds
        h.undo()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        XCTAssertFalse(h.text.contains("XYZ"), "UND-25: the typing is undone")
        XCTAssertLessThan(ms, 100 + 15, "UND-25: Undo took \(ms) ms, budget 100 ms")
        EditorHarness.spin(0.5)
        let caret = h.caretRect
        let visible = CGRect(origin: h.view.contentOffset, size: h.view.bounds.size)
        XCTAssertTrue(visible.intersects(caret), "UND-25: the caret \(caret) scrolled into view \(visible)")
    }

    // MARK: PCK

    func testPCK14_slashMenuClosesOnBlurAndFollowsTheScroll() {
        let lines = (1...80).map { "line \($0)" }.joined(separator: "\n")
        let h = EditorHarness(lines + "\n|")
        defer { h.tearDown() }
        h.type("/")
        EditorHarness.spin(0.4)
        func menu() -> SlashMenu? { h.window.subviews.compactMap { $0 as? SlashMenu }.first { $0.alpha > 0 } }
        guard let first = menu() else { return XCTFail("PCK-14: the slash menu did not open") }
        let before = first.frame
        h.view.contentOffset.y -= 40
        h.coordinator.scrollViewDidScroll(h.view)
        EditorHarness.spin(0.1)
        guard let after = menu()?.frame else { return XCTFail("PCK-14: the scroll closed the menu") }
        XCTAssertEqual(after.maxY, before.maxY + 40, accuracy: 1, "PCK-14: the menu stands on its line, 40 pt further down")
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.4)
        XCTAssertNil(menu(), "PCK-14: blur closes the menu")
    }

    func testPCK14_escapeClosesTheSlashMenuAndTheSlashStaysText() {
        withBullet(false) {
            let h = EditorHarness("|")
            defer { h.tearDown() }
            func menu() -> SlashMenu? { h.window.subviews.compactMap { $0 as? SlashMenu }.first { $0.alpha > 0 } }
            h.type("/todo")
            EditorHarness.spin(0.4)
            XCTAssertNotNil(menu(), "PCK-14: the slash menu opens")
            guard let command = h.view.keyCommands?.first(where: { $0.input == UIKeyCommand.inputEscape }), let action = command.action else {
                return XCTFail("PCK-14: no Escape key command while the menu is open")
            }
            h.view.perform(action, with: command)
            EditorHarness.spin(0.4)
            XCTAssertNil(menu(), "PCK-14: Escape closes the menu")
            h.type(" list")
            EditorHarness.spin(0.4)
            XCTAssertEqual(h.text, "/todo list", "PCK-14: what was typed stays, and typing goes on after it")
            XCTAssertNil(menu(), "PCK-14: the menu stays closed for this slash")
        }
    }

    func testPCK19_aLinkQueryWithNoMatchOffersANewNoteChip() {
        let host = PickerHost("see [[Brand New|", notes: [note("notes/Atlas.md", "Atlas")])
        defer { host.tearDown() }
        host.coordinator.textViewDidChangeSelection(host.view)
        EditorHarness.spin(0.05)
        guard let bar = host.coordinator.bar else { return XCTFail("no bar") }
        let labels = barButtons(bar).compactMap(\.accessibilityLabel)
        XCTAssertTrue(labels.contains { $0.localizedCaseInsensitiveContains("new note") }, "PCK-19: a `[[Brand New` query offers a New note named Brand New chip, bar offers \(labels)")
    }

    private func barButtons(_ bar: UIView) -> [UIButton] { buttons(in: bar) }

    func testPCK20_escapeOnALinkQueryKeepsTheTypedText() {
        let host = PickerHost("see [[At|", notes: [note("notes/Atlas.md", "Atlas")])
        defer { host.tearDown() }
        host.coordinator.textViewDidChangeSelection(host.view)
        let closed = host.view.onEscape?() ?? false
        EditorHarness.spin(0.05)
        XCTAssertEqual(host.text, "see [[At", "PCK-20: Escape leaves the text as typed, no `]]` added, nothing removed")
        XCTAssertFalse(closed, "PCK-20: there is no menu to close, Escape does nothing else")
        XCTAssertEqual(host.view.selectedRange, NSRange(location: 8, length: 0), "PCK-20: the caret stays")
    }

    func testPCK26_theBarWithoutASelectionShowsTheLineTools() {
        let h = EditorHarness("- a\n- b|")
        defer { h.tearDown() }
        h.caret(at(h, "b") + 1)
        EditorHarness.spin(0.3)
        for id in ["slash", "list", "task", "link", "tag", "outdent", "indent", "moveUp", "moveDown", "image"] {
            let b = barButton(h, "format-\(id)")
            XCTAssertNotNil(b, "PCK-26: the bar has \(id)")
            XCTAssertFalse(b?.isHidden ?? true, "PCK-26: \(id) is shown without a selection")
        }
        for id in ["bold", "italic", "strike", "code", "highlight", "webLink"] {
            XCTAssertTrue(barButton(h, "format-\(id)")?.isHidden ?? false, "PCK-26: \(id) waits for a selection")
        }
        XCTAssertTrue(barButton(h, "format-moveUp")?.isEnabled ?? false, "PCK-26: the second item can move up")
        XCTAssertFalse(barButton(h, "format-moveDown")?.isEnabled ?? true, "PCK-26: the last item cannot move down")
        XCTAssertTrue(barButton(h, "format-indent")?.isEnabled ?? false, "PCK-26: it can nest under the item above")
        XCTAssertFalse(barButton(h, "format-outdent")?.isEnabled ?? true, "PCK-26: a top-level item cannot outdent")
        h.command(.indent)
        h.caret(h.view.selectedRange.location)
        EditorHarness.spin(0.1)
        XCTAssertTrue(barButton(h, "format-outdent")?.isEnabled ?? false, "PCK-26: a nested item can outdent")
        XCTAssertFalse(barButton(h, "format-moveUp")?.isEnabled ?? true, "PCK-26: a first child has no sibling above")
        // With a selection the bar turns to the format tools.
        h.select(NSRange(location: 2, length: 1))
        EditorHarness.spin(0.4)
        XCTAssertFalse(barButton(h, "format-bold")?.isHidden ?? true, "PCK-26: Bold shows with a selection")
        XCTAssertTrue(barButton(h, "format-slash")?.isHidden ?? false, "PCK-26: the line tools give way")
    }

    func testPCK26_theNextNoteTakesTheBarFromTheLastOne() {
        let first = EditorHarness("- a\n- b|")
        defer { first.tearDown() }
        first.select(NSRange(location: 2, length: 1))
        EditorHarness.spin(0.3)
        XCTAssertFalse(barButton(first, "format-bold")?.isHidden ?? true, "PCK-26: a selection has the format tools")
        let second = EditorHarness("- c\n- d|")
        defer { second.tearDown() }
        EditorHarness.spin(0.3)
        XCTAssertNil(first.coordinator.bar, "PCK-26: the note left behind lets go of the bar")
        XCTAssertTrue(barButton(second, "format-bold")?.isHidden ?? false, "PCK-26: the next note starts on the line tools")
        barButton(second, "format-indent")?.sendActions(for: .primaryActionTriggered)
        EditorHarness.spin(0.1)
        XCTAssertEqual(second.text, "- c\n  - d", "PCK-26: a tool acts on the note that has the keyboard")
        XCTAssertEqual(first.text, "- a\n- b", "PCK-26: and leaves the other one alone")
        _ = first.view.becomeFirstResponder()
        EditorHarness.spin(0.1)
        XCTAssertTrue(first.view.inputAccessoryView === first.coordinator.bar, "PCK-26: back in the first note, the bar is its own again")
        XCTAssertNil(second.coordinator.bar)
    }

    func testPCK34_aLinkCommandInsideAnExistingLinkDoesNotNestAnotherLink() {
        // Tauri has link edit UI (Mod-k on a link); native has none. This pins the
        // gap: the command must at least leave the link as it was.
        let h = opened("see [docs](https://a.io) now")
        defer { h.tearDown() }
        h.caret(at(h, "docs") + 2)
        h.command(.link)
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.text, "see [docs](https://a.io) now", "PCK-34: Mod-k inside a link leaves it intact (no link edit UI yet), got \(h.text.debugDescription)")
    }

    func testPCK37_findCountsVisibleTextNotHiddenSyntax() {
        let h = EditorHarness("a **bold** b **bold** c\nlast|")
        defer { h.tearDown() }
        guard let find = h.view.findInteraction else { return XCTFail("PCK-37: find is not enabled") }
        find.presentFindNavigator(showingReplace: true)
        EditorHarness.spin(0.4)
        guard let session = find.activeFindSession else { return XCTFail("PCK-37: no find session") }
        session.performSearch(query: "bold", options: nil)
        EditorHarness.spin(0.3)
        XCTAssertEqual(session.resultCount, 2, "PCK-37: two matches of the word")
        session.performSearch(query: "**", options: nil)
        EditorHarness.spin(0.3)
        XCTAssertEqual(session.resultCount, 0, "PCK-37: hidden syntax does not count as a match, `**` found \(session.resultCount) times")
        find.dismissFindNavigator()
    }

    func testPCK38_closingFindClearsTheHighlightsAndKeepsTheCaretPlace() {
        let h = EditorHarness("one beta two\nbeta three|")
        defer { h.tearDown() }
        let place = NSRange(location: at(h, "two"), length: 0)
        h.caret(place.location)
        guard let find = h.view.findInteraction else { return XCTFail("PCK-38: find is not enabled") }
        find.presentFindNavigator(showingReplace: false)
        EditorHarness.spin(0.4)
        find.activeFindSession?.performSearch(query: "beta", options: nil)
        EditorHarness.spin(0.3)
        find.findNext()
        EditorHarness.spin(0.2)
        find.dismissFindNavigator()
        EditorHarness.spin(0.4)
        XCTAssertEqual(h.view.selectedRange.length, 0, "PCK-38: no match is left selected after closing")
        XCTAssertEqual(h.view.selectedRange.location, place.location, "PCK-38: the caret returned where it was, got \(h.view.selectedRange)")
    }

    // MARK: IME

    private func compose(_ h: EditorHarness, _ steps: [String]) {
        for s in steps {
            // The text system asks the delegate before it changes the text.
            _ = h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: s)
            h.view.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0))
            h.coordinator.textViewDidChangeSelection(h.view)
            EditorHarness.spin(0)
        }
    }

    private func commit(_ h: EditorHarness) {
        h.view.unmarkText()
        h.coordinator.textViewDidChange(h.view)
        EditorHarness.spin(0)
    }

    func testIME06_theLinkPickerWaitsForTheCompositionAtABracketPair() {
        let host = PickerHost("see [[|", notes: [note("notes/Atlas.md", "Atlas")])
        defer { host.tearDown() }
        host.coordinator.textViewDidChangeSelection(host.view)
        host.view.setMarkedText("at", selectedRange: NSRange(location: 2, length: 0))
        host.coordinator.textViewDidChangeSelection(host.view)
        EditorHarness.spin(0.05)
        XCTAssertNotNil(host.view.markedTextRange, "IME-06: setup, still composing")
        let labels = host.coordinator.bar.map { buttons(in: $0).compactMap(\.accessibilityLabel) } ?? []
        XCTAssertFalse(labels.contains("Link to Atlas"), "IME-06: no note chips while the words are still being composed, bar offers \(labels)")
        host.view.unmarkText()
        host.coordinator.textViewDidChange(host.view)
        host.coordinator.textViewDidChangeSelection(host.view)
        EditorHarness.spin(0.05)
        let after = host.coordinator.bar.map { buttons(in: $0).compactMap(\.accessibilityLabel) } ?? []
        XCTAssertTrue(after.contains("Link to Atlas"), "IME-06: after the commit the picker offers notes, bar offers \(after)")
    }

    func testIME08_dictationFlowsInWithoutDuplicatesAndStylesAfterItEnds() {
        let h = EditorHarness("start |\nnext")
        defer { h.tearDown() }
        compose(h, ["hello", "hello wor", "hello world"])
        XCTAssertTrue(h.coordinator.styler.composing, "IME-08: the styler holds while dictation is live")
        XCTAssertEqual(h.text, "start hello world\nnext", "IME-08: the words flow in, no duplicates, got \(h.text.debugDescription)")
        compose(h, ["hello world **x**"])
        XCTAssertEqual(font(h, at(h, "**x**"))?.pointSize ?? 0, Tokens.bodySize, accuracy: 0.6, "IME-08: syntax typed during dictation is not styled yet")
        commit(h)
        EditorHarness.spin(0.05)
        XCTAssertFalse(h.coordinator.styler.composing, "IME-08: the styler is released after the commit")
        XCTAssertEqual(h.text, "start hello world **x**\nnext", "IME-08: the final text has each word once")
        h.caret((h.text as NSString).length)
        XCTAssertTrue(hidden(h, NSRange(location: at(h, "**x**"), length: 2)), "IME-08: after dictation ends the line is styled")
    }

    func testIME09_dictatedNewLineAtABulletEndContinuesTheListOnce() {
        let h = EditorHarness("- a|")
        defer { h.tearDown() }
        compose(h, ["b"])
        commit(h)
        h.key("\n")
        XCTAssertEqual(h.marked, "- ab\n- |", "IME-09: dictated `new line` behaves as Return, one new item")
    }

    func testIME17_writingToolsAreOffInAPrivateNoteAndOnInAnyOther() {
        let p = opened("---\nprivate: true\n---\nsecret")
        defer { p.tearDown() }
        XCTAssertEqual(p.view.writingToolsBehavior, .none, "IME-17: Writing Tools are disabled in a private note")
        let n = opened("---\ntags: [a]\n---\nopen")
        defer { n.tearDown() }
        XCTAssertNotEqual(n.view.writingToolsBehavior, .none, "IME-17: control, a normal note keeps them")
        XCTAssertEqual(n.view.allowedWritingToolsResultOptions, [.plainText], "IME-17: results come back as plain text so lists stay Markdown")
    }

    func testIME19_adaptiveImageGlyphsAreNotSupportedAndTheTextStaysIntact() {
        // Pins today: no Genmoji. The keyboard must not offer it, and the text is untouched.
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        XCTAssertFalse(h.view.supportsAdaptiveImageGlyph, "IME-19: Genmoji are not supported today")
        h.type("\u{FFFC}")
        h.type("b")
        h.save()
        XCTAssertEqual(h.file, "a\u{FFFC}b", "IME-19: an object-replacement character in the text round-trips, nothing is lost")
    }

    func testIME20_everyEditTellsTheTextInputBeforeAndAfter() {
        final class Recorder: NSObject, UITextInputDelegate {
            var events: [String] = []
            func selectionWillChange(_ textInput: UITextInput?) { events.append("sw") }
            func selectionDidChange(_ textInput: UITextInput?) { events.append("sd") }
            func textWillChange(_ textInput: UITextInput?) { events.append("tw") }
            func textDidChange(_ textInput: UITextInput?) { events.append("td") }
            func conversationContext(_ context: UIConversationContext?, didChange textInput: UITextInput?) {}
        }
        let h = EditorHarness("- a|")
        defer { h.tearDown() }
        let recorder = Recorder()
        let original = h.view.inputDelegate
        h.view.inputDelegate = recorder
        defer { h.view.inputDelegate = original }
        h.ret()
        let text = recorder.events.filter { $0 == "tw" || $0 == "td" }
        XCTAssertEqual(h.marked, "- a\n- |", "IME-20: setup, Return continued the list")
        XCTAssertFalse(text.isEmpty, "IME-20: the list Return told the keyboard the text changed")
        XCTAssertEqual(text.filter { $0 == "tw" }.count, text.filter { $0 == "td" }.count, "IME-20: every textWillChange has its textDidChange, saw \(recorder.events)")
        var open = 0
        for e in text { open += e == "tw" ? 1 : -1; XCTAssertGreaterThanOrEqual(open, 0, "IME-20: a textDidChange came before its textWillChange: \(recorder.events)") }
    }

    // MARK: CON

    func testCON01_veryFastTypingKeepsEveryCharacterInOrder() {
        withBullet(false) { fastTyping() }
    }

    private func fastTyping() {
        let h = EditorHarness("|")
        defer { h.tearDown() }
        let typed = String(repeating: "The quick brown fox 0123456789. ", count: 12)
        // No run loop turn between keys: as fast as a thumb burst can arrive.
        for ch in typed {
            let s = String(ch)
            if h.coordinator.textView(h.view, shouldChangeTextIn: h.view.selectedRange, replacementText: s) { h.view.insertText(s) }
        }
        XCTAssertEqual(h.text, typed, "CON-01: every key reached the text in order")
        h.save()
        XCTAssertEqual(h.file, typed, "CON-01: every character is in the final file, in order")
    }

    func testCON03_savingA23KBNoteTakesUnder50ms() {
        let body = (1...480).map { "- line \($0) with a few words in it" }.joined(separator: "\n")
        XCTAssertGreaterThan(body.utf8.count, 15_000)
        let h = opened(body)
        defer { h.tearDown() }
        h.caret(at(h, "line 240 "))
        var times: [Double] = []
        for i in 0..<12 {
            let seen = Set(Perf.shared.samples.map(\.id))
            h.type(String(i % 10))
            h.save()
            EditorHarness.spin(0.05)
            if let ms = fresh(seen, "save").last { times.append(ms) }
        }
        XCTAssertGreaterThanOrEqual(times.count, 8, "CON-03: the save metric was recorded, got \(times.count)")
        guard !times.isEmpty else { return }
        let p95 = times.sorted()[min(times.count - 1, Int(Double(times.count) * 0.95))]
        XCTAssertLessThan(p95, 50, "CON-03: save p95 \(p95) ms, budget 50 ms (\(times))")
    }

    func testCON04_savingA5000LineNoteStaysOffTheMainThread() {
        let body = (1...5000).map { "line \($0) with a few words in it" }.joined(separator: "\n")
        let h = opened(body)
        defer { h.tearDown() }
        h.caret(at(h, "line 2500 "))
        h.type("Z")
        let start = DispatchTime.now().uptimeNanoseconds
        h.coordinator.flush()
        let mainMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        XCTAssertLessThan(mainMs, 30, "CON-04: flush() held the main thread \(mainMs) ms, the write belongs off it")
        let seen = Set(Perf.shared.samples.map(\.id))
        h.type("Y")
        h.save()
        EditorHarness.spin(0.1)
        let ms = fresh(seen, "save").last
        XCTAssertNotNil(ms, "CON-04: a save was measured")
        XCTAssertLessThan(ms ?? 999, 50, "CON-04: the write took \(ms ?? -1) ms, budget 50 ms")
        // Typing is not blocked while a save runs.
        h.type("W")
        h.coordinator.flush()
        let t = DispatchTime.now().uptimeNanoseconds
        h.type("V")
        XCTAssertLessThan(Double(DispatchTime.now().uptimeNanoseconds - t) / 1_000_000, 50, "CON-04: a key during a save is not blocked")
    }

    func testCON09_anExternalChangeMidCompositionWaitsForTheCommitThenLands() {
        let h = EditorHarness("one\ntwo|")
        defer { h.tearDown() }
        h.save()
        compose(h, ["に", "にほ"])
        h.diskChange("ONE\ntwo")
        EditorHarness.spin(0.1)
        XCTAssertNotNil(h.view.markedTextRange, "CON-09: the composition is still alive")
        XCTAssertEqual(h.text, "one\ntwoにほ", "CON-09: the other writer's text is not applied under the marked text, got \(h.text.debugDescription)")
        compose(h, ["日本"])
        commit(h)
        EditorHarness.spin(0.15)
        XCTAssertEqual(h.text, "ONE\ntwo日本", "CON-09: after the commit both the change and the words are there, got \(h.text.debugDescription)")
    }

    func testCON15_anAgentWritingWhileTheOwnerTypesMergesAndInksTheAddedLines() {
        let h = EditorHarness("intro\nmine|")
        defer { h.tearDown() }
        h.save()
        h.type("X")
        let agent = "intro\nagent line\nmine"
        h.diskChange(agent)
        XCTAssertEqual(h.text, "intro\nagent line\nmineX", "CON-15: both land, got \(h.text.debugDescription)")
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let write = AgentWrite(path: h.path, agent: "TestAgentCON15-\(nowMs)", why: nil, atMs: nowMs, seq: 8_000_000 + Int(nowMs % 1000), before: "intro\nmine", after: agent)
        AgentInk.shared.record([write])
        defer { AgentInk.shared.keep(AgentInk.shared.runs(touching: h.path).map(\.id)) }
        h.coordinator.inkMarks?.refresh()
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.inkedLines, ["agent line"], "CON-15: the line the agent added is inked")
        h.save()
        XCTAssertEqual(h.file, "intro\nagent line\nmineX", "CON-15: the merged text is the file")
    }

    // MARK: LIF

    func testLIF01_backgroundingTheAppFlushesTypedTextAtOnce() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.save()
        h.type("b")
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.file, "ab", "LIF-01: 100 ms after the key, with the app in the background, the text is on disk (the 800 ms timer has not fired)")
    }

    func testLIF02_theLossWindowOfAKillIsTheAutosaveDelay() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.save()
        h.type("b")
        EditorHarness.spin(0.95)
        XCTAssertEqual(h.file, "ab", "LIF-02: at most the last 800 ms (+ write) may be lost, the key is on disk at 950 ms")
    }

    func testLIF02b_dismissingTheKeyboardFlushesTypedText() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.save()
        h.type("b")
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.file, "ab", "LIF-02: a flush at keyboard dismiss narrows the loss window")
    }

    func testLIF03_aKillMidEditLeavesTheSavedTextWholeAndNoTempFile() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.type("b")
        h.save()
        h.type("c")
        // Killed here: nothing flushed. A relaunch opens what is on disk.
        h.reopen()
        XCTAssertEqual(h.text, "ab", "LIF-03: the relaunch shows the last saved text whole, got \(h.text.debugDescription)")
        EditorHarness.spin(1.1)
        XCTAssertEqual(h.file, "ab", "LIF-03: no half-written file")
        let dir = h.root.appendingPathComponent("notes")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertEqual(names.filter { !$0.hasPrefix(".") }, ["Case.md"], "LIF-03: no temp file left, got \(names)")
        XCTAssertEqual(names.filter { $0.hasPrefix(".") && $0.contains(".sb-") }, [], "LIF-03: no atomic-write leftovers")
    }

    func testLIF04_leavingTheNoteRightAfterTypingFlushes() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        h.save()
        h.type("b")
        // Navigate back: SwiftUI dismantles the editor with this call (a real unmount is not synchronous in a bare window).
        NoteEditor.dismantleUIView(h.view, coordinator: h.coordinator)
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.file, "ab", "LIF-04: the typed text was flushed when the page went away")
    }

    func testLIF05_openingALinkRightAfterTypingFlushesThePreviousNoteFirst() {
        let h = opened("go [[Atlas]] now\nlast")
        defer { h.tearDown() }
        h.save()
        h.caret((h.text as NSString).length)
        h.type("!")
        tap(h, at: point(h, at(h, "Atlas") + 2))
        XCTAssertEqual(h.file, "go [[Atlas]] now\nlast!", "LIF-05: the previous note was written before the link opened")
    }

    func testLIF07_aPhoneCallInterruptionKeepsTheEditAsItWas() {
        let h = EditorHarness("- a **b**\n- c|")
        defer { h.tearDown() }
        h.type("d")
        let before = h.marked
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        EditorHarness.spin(0.3)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.marked, before, "LIF-07: text and caret are intact on return")
        XCTAssertTrue(h.view.isFirstResponder, "LIF-07: the keyboard is still up")
        h.type("e")
        XCTAssertEqual(h.text, "- a **b**\n- cde", "LIF-07: typing carries on")
    }

    func testLIF09_aShareWrittenWhileBackgroundedMergesOnForeground() {
        let h = EditorHarness("Inbox|")
        defer { h.tearDown() }
        h.type(" today")
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        EditorHarness.spin(0.2)
        XCTAssertEqual(h.file, "Inbox today", "LIF-09: backgrounding saved the typing first")
        // The share extension, another process: it appends to the file and
        // queues the path in the App Group, as ShareViewController does.
        try? (h.file + "\n- https://example.com shared").write(to: h.root.appendingPathComponent(h.path), atomically: true, encoding: .utf8)
        VaultChangeSignal.post(h.path)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        KoreNativeApp.applyOutsideChanges()
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.text, "Inbox today\n- https://example.com shared", "LIF-09: the shared line is in the open note")
        XCTAssertTrue(VaultChangeSignal.drain().isEmpty, "LIF-09: the queue is drained once")
        h.type("!")
        h.save()
        XCTAssertTrue(h.file.contains("shared"), "LIF-09: typing after the merge keeps the shared line")
    }

    func testLIF08_lockingTheScreenWithTheKeyboardUpRestoresCaretAndText() {
        let h = EditorHarness("one\ntwo|\nthree")
        defer { h.tearDown() }
        h.type("!")
        let before = h.marked
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification,
                     UIApplication.protectedDataWillBecomeUnavailableNotification] {
            NotificationCenter.default.post(name: name, object: nil)
        }
        EditorHarness.spin(0.2)
        for name in [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.willEnterForegroundNotification,
                     UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.post(name: name, object: nil)
        }
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.marked, before, "LIF-08: caret and text restored on unlock")
        XCTAssertTrue(h.view.isFirstResponder, "LIF-08: still the first responder")
        h.save()
        XCTAssertEqual(h.file, "one\ntwo!\nthree", "LIF-08: nothing lost on disk")
    }

    // MARK: AGT

    private func inkRun(_ h: EditorHarness, before: String, after: String, seq: Int) -> [String] {
        // A fresh run each time: a run kept by an earlier test run stays kept on this simulator.
        let seq = seq + Int.random(in: 1..<1_000_000) * 10
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        AgentInk.shared.record([AgentWrite(path: h.path, agent: "TestAgent\(seq)", why: nil, atMs: nowMs, seq: seq, before: before, after: after)])
        h.coordinator.inkMarks?.refresh()
        EditorHarness.spin(0.1)
        // The lines are read off the main thread: a busy Mac takes longer.
        for _ in 0..<20 where h.inkedLines.isEmpty { EditorHarness.spin(0.05) }
        return AgentInk.shared.runs(touching: h.path).map(\.id)
    }

    func testAGT02_keepingAnAgentMarkRemovesTheMarkAndKeepsTheText() {
        let h = EditorHarness("intro\nagent line\nmine|")
        defer { h.tearDown() }
        h.save()
        let ids = inkRun(h, before: "intro\nmine", after: "intro\nagent line\nmine", seq: 7_000_001)
        defer { AgentInk.shared.keep(ids) }
        XCTAssertEqual(h.inkedLines, ["agent line"], "AGT-02: setup, the line is inked")
        // What the mark's Keep button does.
        AgentInk.shared.keep(ids)
        h.coordinator.inkMarks?.refresh()
        EditorHarness.spin(0.2)
        XCTAssertTrue(h.inkedLines.isEmpty, "AGT-02: the mark is gone, got \(h.inkedLines)")
        XCTAssertEqual(h.text, "intro\nagent line\nmine", "AGT-02: the text stays")
        h.save()
        XCTAssertEqual(h.file, "intro\nagent line\nmine", "AGT-02: and so does the file")
    }

    func testAGT03_aLineTheOwnerEditsLosesItsMark() {
        let h = EditorHarness("intro\nagent line\nmine|")
        defer { h.tearDown() }
        h.save()
        let ids = inkRun(h, before: "intro\nmine", after: "intro\nagent line\nmine", seq: 7_000_002)
        defer { AgentInk.shared.keep(ids) }
        XCTAssertEqual(h.inkedLines, ["agent line"], "AGT-03: setup")
        h.caret(at(h, "agent line") + 10)
        h.type("X")
        EditorHarness.spin(0.8)
        XCTAssertEqual(h.text, "intro\nagent lineX\nmine", "AGT-03: setup, the edit landed")
        XCTAssertEqual(h.inkedLines, [], "AGT-03: the line is the owner's now")
    }

    func testAGT05_aMarkSitsAfterItsLinesWordsAndMovesNoText() {
        let h = EditorHarness("intro\nagent line\nmine|")
        defer { h.tearDown() }
        h.save()
        let before = rect(h, at(h, "mine"))
        let ids = inkRun(h, before: "intro\nmine", after: "intro\nagent line\nmine", seq: 7_000_003)
        defer { AgentInk.shared.keep(ids) }
        XCTAssertEqual(rect(h, at(h, "mine")), before, "AGT-05: the line after it stays where it was")
        guard let mark = h.inkMarks.first else { return XCTFail("AGT-05: no mark") }
        let end = rect(h, at(h, "agent line") + 10)
        XCTAssertGreaterThanOrEqual(mark.frame.minX, end.maxX, "AGT-05: after the words")
        XCTAssertLessThan(mark.frame.minX, end.maxX + 12, "AGT-05: right after them")
        XCTAssertEqual(mark.frame.midY, end.midY, accuracy: 3, "AGT-05: on their line")
        XCTAssertFalse(mark.point(inside: h.view.convert(CGPoint(x: end.maxX - 8, y: end.midY), to: mark), with: nil), "AGT-05: a tap on the last word is the caret's")
    }

    func testAGT05_anOpenMarkShowsItsBarUntilTheOwnerTypes() {
        let h = EditorHarness("intro\nagent line\nmine|")
        defer { h.tearDown() }
        h.save()
        let ids = inkRun(h, before: "intro\nmine", after: "intro\nagent line\nmine", seq: 7_000_007)
        defer { AgentInk.shared.keep(ids) }
        h.inkMarks.first?.sendActions(for: .touchUpInside)
        XCTAssertEqual(h.coordinator.chrome.openInk?.block.runIds, Set(ids), "AGT-05: the bar is about the line's run")
        h.type("!")
        XCTAssertNil(h.coordinator.chrome.openInk, "AGT-05: typing puts it away")
        XCTAssertEqual(h.inkedLines, ["agent line"], "AGT-05: the mark stays")
    }

    func testAGT09_aPropertyAnAgentChangedPutsNoMarkOverTheTitle() {
        let before = "---\ndescription: Old words\n---\n# Acme\n\nIntro\n\nMine"
        let after = "---\ndescription: New words\n---\n# Acme\n\nIntro\nagent line\n\nMine"
        let h = EditorHarness(raw: after, selection: NSRange(location: (after as NSString).length, length: 0), page: true)
        defer { h.tearDown() }
        let ids = inkRun(h, before: before, after: after, seq: 7_000_004)
        defer { AgentInk.shared.keep(ids) }
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.inkedLines, ["agent line"], "AGT-09: the property has no mark, the line has one")
        XCTAssertEqual(h.inkMarks.first?.frame.midY ?? 0, rect(h, at(h, "agent line")).midY, accuracy: 3, "AGT-09: on its own line")
    }

    func testAGT10_aTableOrACalloutWearsItsMarkInTheMarginByItsFirstLine() {
        for block in ["| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |", "> [!NOTE] Title\n> one\n> two"] {
            let lines = block.components(separatedBy: "\n")
            let after = "# Acme\n\n\(block)\n\nMine"
            let before = after.replacingOccurrences(of: lines[2] + "\n", with: "")
            let h = EditorHarness(raw: after, selection: NSRange(location: (after as NSString).length, length: 0))
            defer { h.tearDown() }
            let ids = inkRun(h, before: before, after: after, seq: 7_000_005)
            defer { AgentInk.shared.keep(ids) }
            EditorHarness.spin(0.3)
            XCTAssertEqual(h.inkedLines, [lines[2]], "AGT-10: setup")
            guard let mark = h.inkMarks.first else { XCTFail("AGT-10: no mark"); continue }
            XCTAssertEqual(mark.frame.midY, rect(h, at(h, lines[0]) + 2).midY, accuracy: 12, "AGT-10: by the first line")
            XCTAssertGreaterThan(mark.frame.midX, h.view.bounds.width - 16, "AGT-10: in the margin")
            XCTAssertLessThanOrEqual(mark.frame.midX + 7, h.view.bounds.width, "AGT-10: whole")
        }
    }

    func testAGT11_pastTheScreenAMarkWaitsByItsLine() {
        let after = "# Acme\n\n" + (1...30).map { "Line \($0)\n" }.joined() + "agent line"
        let h = EditorHarness(raw: after, selection: NSRange(location: 0, length: 0), page: true)
        defer { h.tearDown() }
        let ids = inkRun(h, before: after.replacingOccurrences(of: "\nagent line", with: ""), after: after, seq: 7_000_006)
        defer { AgentInk.shared.keep(ids) }
        EditorHarness.spin(0.3)
        // The footer is made once the note is on screen.
        for _ in 0..<20 where h.view.footer == nil { EditorHarness.spin(0.05) }
        h.view.layoutIfNeeded()
        XCTAssertEqual(h.inkedLines, ["agent line"], "AGT-11: setup")
        guard let mark = h.inkMarks.first, let footer = h.view.footer else { return XCTFail("AGT-11: no mark or no footer") }
        XCTAssertLessThanOrEqual(mark.frame.maxY, footer.frame.minY + 1, "AGT-11: above the footer")
        XCTAssertGreaterThan(mark.frame.minY, footer.frame.minY - 80, "AGT-11: by the last line, not at the top")
    }

    func testAGT06_keystrokeWorkP95IsUnder8ms() {
        let h = opened(longList)
        defer { h.tearDown() }
        assertKeysAreFast(h, "AGT-06")
    }

    /// A heading folded elsewhere in the note costs the keys of a list nothing.
    func testAGT06_keystrokeWorkP95IsUnder8msWithAHeadingFolded() {
        let h = opened("## Shut\naway\n\n## List\n" + longList)
        defer {
            FoldMemory.write([], for: h.path)
            h.tearDown()
        }
        h.coordinator.toggleFold("2:Shut:0", in: h.view)
        XCTAssertLessThan(font(h, at(h, "away"))?.pointSize ?? 99, 1, "AGT-06: the heading is folded")
        assertKeysAreFast(h, "AGT-06 folded")
    }

    private var longList: String { (1...300).map { "- line \($0) with **some** `marks` and [[links]]" }.joined(separator: "\n") }

    private func assertKeysAreFast(_ h: EditorHarness, _ row: String) {
        h.caret(at(h, "line 150 "))
        let seen = Set(Perf.shared.samples.map(\.id))
        for i in 0..<120 { h.type(String(i % 10)) }
        let times = fresh(seen, "keystroke_work").sorted()
        XCTAssertGreaterThanOrEqual(times.count, 80, "\(row): keystroke_work was recorded for the keys, got \(times.count)")
        let p95 = times.isEmpty ? 999 : times[min(times.count - 1, Int(Double(times.count) * 0.95))]
        XCTAssertLessThan(p95, 8, "\(row): keystroke_work p95 \(p95) ms, budget 8 ms (median \(times.isEmpty ? -1 : times[times.count / 2]))")
    }

    func testAGT07_aNoteOpensToItsFirstFrameInUnder300ms() {
        let body = "# Long\n" + (1...480).map { "- line \($0) with **some** words in it" }.joined(separator: "\n")
        var opens: [Double] = []
        for _ in 0..<5 {
            let seen = Set(Perf.shared.samples.map(\.id))
            Perf.shared.begin("note_open")
            let h = EditorHarness(raw: body, selection: NSRange(location: 0, length: 0))
            EditorHarness.spin(0.05)
            if let ms = fresh(seen, "note_open").last { opens.append(ms) }
            h.tearDown()
        }
        XCTAssertEqual(opens.count, 5, "AGT-07: note_open was measured each time, got \(opens)")
        let median = opens.sorted()[opens.count / 2]
        XCTAssertLessThan(median, 300, "AGT-07: note_open median \(median) ms, budget 300 ms (\(opens))")
    }
}
