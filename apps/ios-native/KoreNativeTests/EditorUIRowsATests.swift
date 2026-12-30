import XCTest
import UIKit
@testable import Kore_Native

/// Matrix rows (bench/editor-use-cases.md) CAR, SEL, KBD, TXT, SHP, MD, TYP,
/// LST, PST, RET, BSP and TAB that were `untested`, driven through a real
/// hosted editor. The expected result is the matrix's Expected column (the
/// spec), not what native does today: a red test is a finding, not a bug in
/// the test. The row id is in every assertion message.
@MainActor
final class EditorUIRowsATests: XCTestCase {
    override func setUp() {
        super.setUp()
        UserDefaults.standard.set(false, forKey: "editor.defaultBullet")
        UserDefaults.standard.removeObject(forKey: "editor.bulletAfterHeading")
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "editor.defaultBullet")
        UserDefaults.standard.removeObject(forKey: "editor.bulletAfterHeading")
        EditorPrefs.textSize = 17
        super.tearDown()
    }

    // MARK: Helpers

    private var bodyLine: CGFloat { Tokens.prose(Tokens.bodySize).lineHeight }

    private func keyline(_ h: EditorHarness) -> CGFloat { h.view.textContainerInset.left + h.view.textContainer.lineFragmentPadding }

    private func rect(_ h: EditorHarness, at offset: Int) -> CGRect {
        guard let p = h.view.position(from: h.view.beginningOfDocument, offset: offset) else { return .null }
        return h.view.caretRect(for: p)
    }

    private func isHidden(_ h: EditorHarness, at offset: Int) -> Bool {
        let a = h.view.textStorage.attributes(at: offset, effectiveRange: nil)
        let clear = (a[.foregroundColor] as? UIColor) == UIColor.clear
        let tiny = ((a[.font] as? UIFont)?.pointSize ?? 99) < 1
        return clear || tiny
    }

    private func isMono(_ h: EditorHarness, at offset: Int) -> Bool {
        guard let font = h.view.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont else { return false }
        return font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) || font.fontName.lowercased().contains("mono") || font.fontName.lowercased().contains("menlo")
    }

    /// The caret on the empty last line stands at the keyline at body height.
    private func assertEmptyLastLine(_ start: String, id: String, file: StaticString = #filePath, line: UInt = #line) {
        assertEmptyLastLine(EditorHarness(start), of: start, id: id, file: file, line: line)
    }

    private func assertEmptyLastLine(_ h: EditorHarness, of start: String, id: String, file: StaticString = #filePath, line: UInt = #line) {
        defer { h.tearDown() }
        let r = h.caretRect
        XCTAssertGreaterThanOrEqual(r.height, bodyLine * 0.9, "\(id): full caret on \(start.debugDescription), got \(r)", file: file, line: line)
        XCTAssertEqual(r.minX, keyline(h), accuracy: 3, "\(id): caret at the keyline, got \(r)", file: file, line: line)
        let font = h.view.typingAttributes[.font] as? UIFont
        XCTAssertEqual(font?.pointSize ?? 0, Tokens.bodySize, accuracy: 0.5, "\(id): typing font is body size", file: file, line: line)
        let mono = font.map { $0.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) || $0.fontName.lowercased().contains("mono") || $0.fontName.lowercased().contains("menlo") } ?? false
        XCTAssertFalse(mono, "\(id): typing font is not monospace", file: file, line: line)
    }

    private func percentile(_ values: [Double], _ p: Double) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        return s[min(s.count - 1, Int(Double(s.count) * p))]
    }

    private func shortcut(_ h: EditorHarness, _ input: String, _ flags: UIKeyModifierFlags, id: String) {
        guard let command = h.view.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == flags }), let action = command.action else {
            XCTFail("\(id): no key command for \(input.debugDescription) with \(flags)")
            return
        }
        h.view.perform(action, with: command)
        EditorHarness.spin(0)
    }

    private func loneStar(_ s: String) -> Bool {
        s.range(of: #"(?<!\*)\*(?!\*)"#, options: .regularExpression) != nil
    }

    private func longNote(lines: Int) -> String {
        (0..<lines).map { "Line \($0) of a long synthetic note with some words in it." }.joined(separator: "\n") + "\n"
    }

    // MARK: CAR

    func testCAR06_emptyLastLineAfterACallout() { assertEmptyLastLine("> [!note] Title\n> body\n|", id: "CAR-06") }
    func testCAR07_emptyLastLineAfterAClosedFence() { assertEmptyLastLine("```\ncode\n```\n|", id: "CAR-07") }
    func testCAR08_emptyLastLineAfterATable() {
        // Its pipes are text: read as the caret's mark, the first one put the caret in the header.
        let table = "| a | b |\n|---|---|\n| 1 | 2 |\n"
        assertEmptyLastLine(EditorHarness(raw: table, selection: NSRange(location: (table as NSString).length, length: 0)), of: table, id: "CAR-08")
    }
    func testCAR09_emptyLastLineAfterAnEmbed() { assertEmptyLastLine("![[Other]]\n|", id: "CAR-09") }
    func testCAR10_emptyLastLineAfterALinkCard() { assertEmptyLastLine("https://example.com/page\n|", id: "CAR-10") }
    func testCAR11_emptyLastLineAfterAnImage() { assertEmptyLastLine("![](assets/a.png)\n|", id: "CAR-11") }

    func testCAR12_emptyLastLineAfterFrontmatterOnly() {
        assertEmptyLastLine("---\ntags: [a]\n---\n|", id: "CAR-12")
        let h = EditorHarness("---\ntags: [a]\n---\n|")
        defer { h.tearDown() }
        h.type("x")
        let at = h.text.count - 1
        let font = h.view.textStorage.attribute(.font, at: at, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.pointSize ?? 0, Tokens.bodySize, accuracy: 0.5, "CAR-12: the first body line is plain text, got \(h.marked.debugDescription)")
        XCTAssertFalse(isMono(h, at: at), "CAR-12: the first body line is not in the properties' mono font")
    }

    func testCAR16_lastLineWithoutATrailingNewline() {
        let h = EditorHarness("last|")
        defer { h.tearDown() }
        let end = h.caretRect
        let start = rect(h, at: 0)
        XCTAssertGreaterThanOrEqual(end.height, bodyLine * 0.9, "CAR-16: full height, got \(end)")
        XCTAssertGreaterThan(end.minX, start.minX + 15, "CAR-16: after the glyphs, got \(end) vs start \(start)")
        XCTAssertEqual(end.minY, start.minY, accuracy: 1, "CAR-16: on the line of the text, not past it")
        XCTAssertLessThan(end.maxX, h.view.bounds.width, "CAR-16: inside the page")
    }

    func testCAR17_emptyBulletCaretAfterTheHiddenMarker() {
        let h = EditorHarness("- |")
        defer { h.tearDown() }
        let r = h.caretRect
        let column = (Tokens.leadingRelaxed * Tokens.bodySize).rounded()
        XCTAssertGreaterThanOrEqual(r.height, bodyLine * 0.9, "CAR-17: body-height bar, got \(r)")
        XCTAssertEqual(r.minX, keyline(h) + column, accuracy: 4, "CAR-17: keyline plus the marker column, got \(r)")
    }

    func testCAR18_emptyTaskCaretBesideTheCheckbox() {
        let h = EditorHarness("- [ ] |")
        defer { h.tearDown() }
        let r = h.caretRect
        XCTAssertGreaterThanOrEqual(r.height, bodyLine * 0.9, "CAR-18: full height, got \(r)")
        XCTAssertGreaterThanOrEqual(r.minX, keyline(h) + 16, "CAR-18: after the hidden marker, beside the drawn box, got \(r)")
    }

    func testCAR19_emptyHeadingCaretAtHeadingSizeWithSyntaxRevealed() {
        let body = EditorHarness("a|")
        let bodyCaret = body.caretRect.height
        body.tearDown()
        let h = EditorHarness("## |")
        defer { h.tearDown() }
        let r = h.caretRect
        XCTAssertGreaterThan(r.height, bodyCaret, "CAR-19: heading-size caret (\(r.height)) is taller than body (\(bodyCaret))")
        XCTAssertFalse(isHidden(h, at: 0), "CAR-19: the `##` is shown on the caret line")
    }

    private var wrapped: String { String(repeating: "lorem ipsum dolor sit amet ", count: 18) }

    func testCAR22_caretFollowsTheVisualLineOnAWrappedParagraph() {
        let h = EditorHarness(raw: wrapped, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let n = (wrapped as NSString).length
        var ys: [CGFloat] = []
        for o in stride(from: 0, to: n - 1, by: 7) {
            h.caret(o)
            let r = h.caretRect
            ys.append(r.midY)
            let from = h.view.position(from: h.view.beginningOfDocument, offset: o)!
            let to = h.view.position(from: from, offset: 1)!
            let sel = h.view.selectionRects(for: h.view.textRange(from: from, to: to)!).first?.rect ?? .null
            XCTAssertTrue(r.midY >= sel.minY - 1 && r.midY <= sel.maxY + 1, "CAR-22: caret at \(o) at y \(r.midY) is on the line of its character (\(sel))")
        }
        XCTAssertEqual(ys, ys.sorted(), "CAR-22: the caret never moves up while the offset grows")
        XCTAssertGreaterThanOrEqual(Set(ys.map { Int($0) }).count, 8, "CAR-22: about 10 visual lines")
    }

    func testCAR23_rightThenLeftAtASoftWrapBoundary() {
        let h = EditorHarness(raw: wrapped, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        var boundary = 1
        let first = rect(h, at: 0).midY
        while boundary < 200, abs(rect(h, at: boundary).midY - first) < 4 { boundary += 1 }
        XCTAssertLessThan(boundary, 200, "CAR-23: the text wraps")
        for start in [boundary, boundary - 1] {
            h.caret(start)
            let before = h.caretRect
            h.right()
            h.left()
            let after = h.caretRect
            XCTAssertEqual(h.view.selectedRange.location, start, "CAR-23: Right then Left comes back to \(start)")
            XCTAssertEqual(after.minX, before.minX, accuracy: 0.5, "CAR-23: same x from \(start): \(before) then \(after)")
            XCTAssertEqual(after.midY, before.midY, accuracy: 0.5, "CAR-23: same visual line from \(start): \(before) then \(after)")
        }
    }

    func testCAR24_caretInAnRTLParagraph() {
        let h = EditorHarness("مرحبا|")
        defer { h.tearDown() }
        let end = h.caretRect
        let start = rect(h, at: 0)
        XCTAssertLessThan(end.minX, start.minX, "CAR-24: the logical end is left of the start in RTL: end \(end) start \(start)")
        XCTAssertGreaterThan(start.minX, h.view.bounds.width * 0.7, "CAR-24: the keyline mirrors to the right edge, start at \(start)")
        h.type("ب")
        XCTAssertLessThan(h.caretRect.minX, end.minX, "CAR-24: the bar moves left when typing")
    }

    func testCAR25_caretInMixedBidiText() {
        let h = EditorHarness(raw: "abc مرحبا بالعالم def", selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        var p = h.view.endOfDocument
        var xs: [CGFloat] = [h.view.caretRect(for: p).minX]
        for _ in 0..<40 {
            guard let next = h.view.position(from: p, in: .left, offset: 1), h.view.offset(from: h.view.beginningOfDocument, to: next) != h.view.offset(from: h.view.beginningOfDocument, to: p) || xs.count < 2 else { break }
            p = next
            xs.append(h.view.caretRect(for: p).minX)
            if xs.count > 3, xs.suffix(3).allSatisfy({ $0 == xs.last }) { break }
        }
        // UIKit's own visual caret movement (TextKit 2) jumps over an RTL
        // run at its boundary; Kore has no override of it. Kept as a known
        // platform failure: it flags the day UIKit changes.
        XCTExpectFailure("CAR-25: UIKit's Left arrow skips the Arabic run at a bidi boundary (platform behaviour)", strict: true)
        for (a, b) in zip(xs, xs.dropFirst()) {
            XCTAssertLessThan(abs(a - b), 40, "CAR-25: Left from the end never skips a run: x \(a) to \(b) in \(xs)")
        }
        XCTAssertLessThan(xs.last ?? 99, xs.first ?? 0, "CAR-25: Left ends left of where it started, \(xs)")
    }

    func testCAR28_smoothCaretEndsAtTheTargetFrame() {
        let h = EditorHarness("## Heading\nbody line here|")
        defer { h.tearDown() }
        h.view.useSmoothCaret(true)
        h.caret(3)
        EditorHarness.spin(0.4)
        guard let glide = h.view.smoothCaret else { return XCTFail("CAR-28: no gliding caret") }
        XCTAssertFalse(glide.isHidden, "CAR-28: the gliding caret shows on the heading line")
        h.caret(15)
        EditorHarness.spin(0.4)
        let target = h.caretRect
        XCTAssertFalse(glide.isHidden, "CAR-28: the gliding caret shows on the body line")
        XCTAssertEqual(glide.frame.minY, target.minY, accuracy: 1, "CAR-28: ends on the target line, got \(glide.frame) want \(target)")
        XCTAssertEqual(glide.frame.height, target.height, accuracy: 1, "CAR-28: ends at the target height")
        XCTAssertEqual(glide.frame.minX, target.minX, accuracy: 1, "CAR-28: ends at the target x")
    }

    /// The thin upright bars on screen inside the note: what a person sees as
    /// carets. A masked view draws nothing, which is how UIKit's is hidden.
    private func carets(in root: UIView) -> [CGRect] {
        root.subviews.filter { !$0.isHidden && $0.alpha > 0 && $0.layer.mask == nil }.flatMap { sub in
            let bar = String(describing: type(of: sub)).contains(#/Cursor|Caret/#) && sub.bounds.width < 5 && sub.bounds.height > 10
            return (bar ? [sub.convert(sub.bounds, to: nil)] : []) + carets(in: sub)
        }
    }

    /// Mario's daily, 2026-12-22: a caret beside the empty bullet and another
    /// on the empty line below. UIKit's caret showed under the gliding one,
    /// and stayed behind when the lines above it moved.
    func testCAR32_oneCaretShowsWhereTheWordsAre() {
        for smooth in [true, false] {
            let h = EditorHarness("- one two three\n- |\n\n")
            defer { h.tearDown() }
            h.view.useSmoothCaret(smooth)
            func check(_ step: String) {
                h.view.layoutIfNeeded()
                EditorHarness.spin(0.4)
                let shown = carets(in: h.view), place = h.view.convert(h.caretRect, to: nil)
                XCTAssertEqual(shown.count, 1, "CAR-32: \(step), smooth \(smooth): carets at \(shown)")
                for caret in shown {
                    XCTAssertEqual(caret.midY, place.midY, accuracy: 2, "CAR-32: \(step), smooth \(smooth): \(caret), the words are at \(place)")
                }
            }
            check("on the empty bullet")
            h.caret((h.text as NSString).length)
            check("on the last empty line")
            // A card arrives above, as a link's preview does: the caret's line
            // moves and the selection does not change.
            let room = NSMutableParagraphStyle()
            room.paragraphSpacing = 80
            h.view.textStorage.addAttribute(.paragraphStyle, value: room, range: NSRange(location: 0, length: 16))
            check("after the lines above grew")
            h.caret(18)
            check("back on the empty bullet")
            _ = h.view.resignFirstResponder()
            _ = h.view.becomeFirstResponder()
            check("after the keyboard came back")
            h.type("abc")
            check("after typing")
            XCTAssertEqual(h.text, "- one two three\n- abc\n\n", "CAR-32: the words go where the caret shows")
        }
    }

    /// A double tap on a word selected the note's last one: the first tap
    /// gives the note the keyboard, and the second touch can come before the
    /// next layout pass.
    func testSEL30_aTapIsFoundWhereItWasAsTheNoteTakesTheKeyboard() throws {
        final class Touch: UIEvent { override var type: UIEvent.EventType { .touches } }
        let h = EditorHarness("Ship the beta to early readers.\n\nThe launch date moves if a test finds a blocker.\n|")
        defer { h.tearDown() }
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.5)
        let word = (h.text as NSString).range(of: "beta")
        let inside = try XCTUnwrap(h.view.position(from: h.view.beginningOfDocument, offset: word.location + 2))
        let caret = h.view.caretRect(for: inside), point = CGPoint(x: caret.midX, y: caret.midY)
        func found() throws -> Int {
            h.view.offset(from: h.view.beginningOfDocument, to: try XCTUnwrap(h.view.closestPosition(to: point)))
        }
        XCTAssertEqual(try found(), word.location + 2, "SEL-30: with the keyboard down")
        _ = h.view.hitTest(point, with: Touch())
        XCTAssertTrue(h.view.becomeFirstResponder())
        _ = h.view.hitTest(point, with: Touch())
        XCTAssertEqual(try found(), word.location + 2, "SEL-30: the second touch, as the note takes the keyboard")
    }

    func testCAR29_caretAndScrollSurviveTheKeyboardHidingAndReturning() {
        let text = longNote(lines: 200)
        let h = EditorHarness(raw: text, selection: NSRange(location: 4000, length: 0))
        defer { h.tearDown() }
        h.caret(4000)
        h.view.layoutIfNeeded()
        h.view.setContentOffset(CGPoint(x: 0, y: 1500), animated: false)
        EditorHarness.spin(0.1)
        let before = h.view.contentOffset.y
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.2)
        _ = h.view.becomeFirstResponder()
        EditorHarness.spin(0.3)
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 4000, length: 0), "CAR-29: the caret is restored at the previous offset")
        XCTAssertGreaterThan(before, 500, "CAR-29: the page was scrolled to start with")
        XCTAssertEqual(h.view.contentOffset.y, before, accuracy: 120, "CAR-29: the page does not jump to the top, was \(before) now \(h.view.contentOffset.y)")
    }

    // MARK: SEL

    /// SEL-04: a circle of waits between the link's single and double tap
    /// lets UIKit fail either one, and the double tap opens the link.
    func testSEL04_theLinksTwoTapsNeverWaitForEachOther() throws {
        let h = EditorHarness("See [[Wiki Link]].|")
        defer { h.tearDown() }
        let single = try XCTUnwrap(h.coordinator.linkTap)
        let double = try XCTUnwrap(h.coordinator.linkDoubleTap)
        XCTAssertFalse(h.coordinator.gestureRecognizer(single, shouldBeRequiredToFailBy: double), "SEL-04: the double tap does not wait for the single")
        XCTAssertFalse(h.coordinator.gestureRecognizer(double, shouldBeRequiredToFailBy: single), "SEL-04: only a tap on a link waits for the double")
        let system = UITapGestureRecognizer()
        h.view.addGestureRecognizer(system)
        XCTAssertTrue(h.coordinator.gestureRecognizer(single, shouldBeRequiredToFailBy: system), "SEL-04: the text view's own taps still wait")
    }

    func testSEL07_boldOverAWholeHeadingLine() {
        // What a triple tap selects: the heading's text, or the line with its `## `.
        for selection in [NSRange(location: 3, length: 15), NSRange(location: 0, length: 18)] {
            let h = EditorHarness(raw: "## Section heading\nbody", selection: NSRange(location: 0, length: 0))
            defer { h.tearDown() }
            h.select(selection)
            h.bar(.bold)
            XCTAssertFalse(h.text.contains("**## "), "SEL-07: never stars before the hashes, got \(h.text.debugDescription)")
            XCTAssertTrue(h.text.hasPrefix("## **Section heading**\n"), "SEL-07: `## **Title**` for \(selection), got \(h.text.debugDescription)")
        }
    }

    func testSEL11_selectionStartingInsideHiddenStars() {
        let h = EditorHarness(raw: "a **bold** b", selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.select(NSRange(location: 3, length: 5))
        h.copy()
        let md = UIPasteboard.general.data(forPasteboardType: RichText.markdownType).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertFalse(loneStar(md), "SEL-11: a copy from inside `**` has no half star, got \(md.debugDescription)")
        h.select(NSRange(location: 3, length: 5))
        h.bar(.bold)
        XCTAssertFalse(loneStar(h.text), "SEL-11: Bold from the bar leaves valid Markdown, got \(h.text.debugDescription)")
    }

    func testSEL12_selectionPastTheLastCharacterStaysInTheDocument() {
        let h = EditorHarness(raw: "a\nb\n", selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.view.selectedRange = NSRange(location: 2, length: 99)
        h.coordinator.textViewDidChange(h.view)
        XCTAssertLessThanOrEqual(NSMaxRange(h.view.selectedRange), (h.text as NSString).length, "SEL-12: the selection clamps to the text length")
        h.select(NSRange(location: 2, length: 2))
        h.bar(.bold)
        XCTAssertEqual(h.text, "a\n**b**\n", "SEL-12: Bold with the trailing newline selected writes inside the line, got \(h.text.debugDescription)")
    }

    func testSEL18_selectAllInAFiveThousandLineNote() {
        let text = longNote(lines: 5000)
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let t0 = Date()
        h.view.selectAll(nil)
        EditorHarness.spin(0)
        let ms = Date().timeIntervalSince(t0) * 1000
        XCTAssertEqual(h.view.selectedRange.length, (text as NSString).length, "SEL-18: the selection covers the text")
        XCTAssertLessThan(ms, 500, "SEL-18: handles settle under 500 ms, took \(Int(ms)) ms")
    }

    func testSEL20_shiftRightFromALineEndSkipsTheNextMarker() {
        let h = EditorHarness("- a|\n- bc")
        defer { h.tearDown() }
        h.right(shift: true)
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 3, length: 1), "SEL-20: Shift-Right extends over the newline to the next line start, got \(h.marked.debugDescription)")
        h.right(shift: true)
        let end = NSMaxRange(h.view.selectedRange)
        XCTAssertFalse(end > 4 && end < 6, "SEL-20: the hidden `- ` of the next line is not a stop, selection ends at \(end) in \(h.marked.debugDescription)")
    }

    func testSEL21_shiftDownInAListNeverEndsInsideAMarker() {
        let h = EditorHarness("- first\n- second\n- third")
        defer { h.tearDown() }
        h.caret(2)
        let anchor = 2
        var end = h.view.position(from: h.view.beginningOfDocument, offset: anchor)!
        for step in 1...2 {
            end = h.view.position(from: end, in: .down, offset: 1)!
            let offset = h.view.offset(from: h.view.beginningOfDocument, to: end)
            h.select(NSRange(location: anchor, length: offset - anchor))
            let lineStart = (h.text as NSString).lineRange(for: NSRange(location: offset, length: 0)).location
            XCTAssertFalse(offset > lineStart && offset < lineStart + 2, "SEL-21: step \(step) ended inside a hidden marker at \(offset) in \(h.marked.debugDescription)")
        }
    }

    func testSEL23_optionArrowWordJumpsAcrossALinkAndATag() {
        let text = "alpha [[Link Note]] beta #tag gamma"
        let n = (text as NSString).length
        for forward in [false, true] {
            let h = EditorHarness(raw: text, selection: NSRange(location: forward ? 0 : n, length: 0))
            defer { h.tearDown() }
            var p = forward ? h.view.beginningOfDocument : h.view.endOfDocument
            var stops: [Int] = [forward ? 0 : n]
            let direction = UITextDirection.storage(forward ? .forward : .backward)
            for _ in 0..<20 {
                guard let next = h.view.tokenizer.position(from: p, toBoundary: .word, inDirection: direction) else { break }
                let offset = h.view.offset(from: h.view.beginningOfDocument, to: next)
                if offset == stops.last { break }
                stops.append(offset)
                p = next
            }
            let name = forward ? "Option-Right" : "Option-Left"
            XCTAssertEqual(stops.last, forward ? n : 0, "SEL-23: \(name) reaches the other end, stops \(stops)")
            XCTAssertLessThanOrEqual(stops.filter { $0 == 7 }.count, 1, "SEL-23: \(name) stops inside `[[` at most once, stops \(stops)")
            XCTAssertLessThanOrEqual(stops.filter { $0 == 18 }.count, 1, "SEL-23: \(name) stops inside `]]` at most once, stops \(stops)")
            XCTAssertLessThanOrEqual(stops.count, 12, "SEL-23: \(name) jumps by word, not by character, stops \(stops)")
        }
    }

    func testSEL20b_aSelectionInsideAHiddenMarkerIsLeftAlone() {
        // Fuzz seed 118802: a selection wholly inside `- ` snapped to a
        // negative length and UIKit threw.
        let h = EditorHarness("intro\n- a|")
        defer { h.tearDown() }
        h.select(NSRange(location: 7, length: 0))
        h.select(NSRange(location: 6, length: 1))
        XCTAssertLessThanOrEqual(NSMaxRange(h.view.selectedRange), (h.text as NSString).length, "SEL-20: the selection stays inside the text")
        h.select(NSRange(location: 7, length: 1))
        XCTAssertGreaterThanOrEqual(h.view.selectedRange.length, 0, "SEL-20: no negative selection")
    }

    func testSEL24_escapeCollapsesTheSelection() {
        let h = EditorHarness("one [two] three")
        defer { h.tearDown() }
        guard let command = h.view.keyCommands?.first(where: { $0.input == UIKeyCommand.inputEscape }), let action = command.action else {
            return XCTFail("SEL-24: no Escape key command while words are selected")
        }
        h.view.perform(action, with: command)
        EditorHarness.spin(0)
        XCTAssertEqual(h.view.selectedRange.length, 0, "SEL-24: Escape collapses the selection, got \(h.marked.debugDescription)")
    }

    private final class FakeTap: UITapGestureRecognizer {
        var point = CGPoint.zero
        override func location(in view: UIView?) -> CGPoint { point }
    }

    /// The point in a task's gutter on its first line.
    private func gutterPoint(_ h: EditorHarness, markerEnd: Int) -> CGPoint {
        let text = rect(h, at: markerEnd)
        return CGPoint(x: text.minX - 10, y: text.midY)
    }

    func testSEL25_tapOnACheckboxTogglesIt() {
        let h = EditorHarness("- [ ] a|")
        defer { h.tearDown() }
        let tap = FakeTap()
        tap.point = gutterPoint(h, markerEnd: 6)
        XCTAssertTrue(h.coordinator.gestureRecognizerShouldBegin(tap), "SEL-25: a tap in the gutter is the editor's")
        h.coordinator.tapped(tap)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "- [x] a", "SEL-25: ticked")
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 7, length: 0), "SEL-25: the caret does not move into the line")
        tap.point = gutterPoint(h, markerEnd: 6)
        h.coordinator.tapped(tap)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "- [ ] a", "SEL-25: unticked by a second tap")
        h.undo()
        XCTAssertEqual(h.text, "- [x] a", "SEL-25: one undo step undoes one tap")
    }

    // MARK: RET

    func testRET41_shiftReturnInABulletIsASoftBreak() {
        let h = EditorHarness("- a|")
        defer { h.tearDown() }
        guard let command = h.view.keyCommands?.first(where: { $0.input == "\r" && $0.modifierFlags == .shift }), let action = command.action else {
            return XCTFail("RET-41: no Shift-Return key command, UIKit sends a plain newline and the list continues")
        }
        h.view.perform(action, with: command)
        EditorHarness.spin(0)
        XCTAssertFalse(h.text.contains("\n- "), "RET-41: Shift-Return does not start a new item, got \(h.text.debugDescription)")
        XCTAssertTrue(h.text.hasPrefix("- a"), "RET-41: still the same item, got \(h.text.debugDescription)")
    }

    func testRET45_thirtyReturnsInAnEmptyParagraph() {
        let h = EditorHarness("|")
        defer { h.tearDown() }
        let t0 = Date()
        for _ in 0..<30 { h.ret() }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3, "RET-45: no hang")
        XCTAssertEqual(h.text, String(repeating: "\n", count: 30), "RET-45: 30 newlines")
        h.save()
        XCTAssertEqual(h.file, String(repeating: "\n", count: 30), "RET-45: in the file, in order")
        h.undo()
        XCTAssertEqual(h.text, String(repeating: "\n", count: 29), "RET-45: one undo takes back one Return, got \((h.text as NSString).length) newlines")
    }

    // MARK: BSP / TAB

    func testBSP26_heldBackspaceAcrossAParagraph() {
        let para = String(repeating: "word ", count: 100)
        let h = EditorHarness(raw: para, selection: NSRange(location: (para as NSString).length, length: 0))
        defer { h.tearDown() }
        var ms: [Double] = []
        for _ in 0..<500 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            h.backspace()
            ms.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        }
        XCTAssertEqual(h.text, "", "BSP-26: all 500 characters gone")
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 0, length: 0), "BSP-26: caret consistent")
        XCTAssertLessThan(percentile(ms, 0.95), 16, "BSP-26: p95 per Backspace under a frame, was \(percentile(ms, 0.95)) ms (max \(ms.max() ?? 0))")
    }

    func testTAB15_indentFromTheFormatBar() {
        let h = EditorHarness("- a\n- b|")
        defer { h.tearDown() }
        h.bar(.indent)
        XCTAssertEqual(h.marked, "- a\n  - b|", "TAB-15: the bar indents as Cmd-], two spaces in a note with no nesting yet (indentUnit)")
        let k = EditorHarness("- a\n- b|")
        defer { k.tearDown() }
        k.command(.indent)
        XCTAssertEqual(h.text, k.text, "TAB-15: the same code as Cmd-]")
    }

    // MARK: LST

    func testLST06_taskToggleByTap() {
        let h = EditorHarness("- [ ] a|")
        defer { h.tearDown() }
        let tap = FakeTap()
        tap.point = gutterPoint(h, markerEnd: 6)
        h.coordinator.tapped(tap)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.marked, "- [x] a|", "LST-06: ticked, caret unchanged")
        h.undo()
        XCTAssertEqual(h.marked, "- [ ] a|", "LST-06: one undo step")
        XCTAssertFalse(h.undoManagerCanUndo, "LST-06: nothing else on the stack")
    }

    // MARK: TYP

    func testTYP01_typeIntoAnEmptyNote() {
        let h = EditorHarness("")
        defer { h.tearDown() }
        h.type("hello")
        XCTAssertEqual(h.marked, "hello|", "TYP-01: caret at the end")
        EditorHarness.spin(1.2)
        XCTAssertEqual(h.file, "hello", "TYP-01: the file reads `hello` after the debounce")
    }

    func testTYP03_typeABulletThenMoveAway() {
        let h = EditorHarness("other\n|")
        defer { h.tearDown() }
        h.type("- item")
        h.caret(0)
        EditorHarness.spin(0.05)
        XCTAssertEqual(h.text, "other\n- item", "TYP-03: text")
        XCTAssertTrue(isHidden(h, at: 6) && isHidden(h, at: 7), "TYP-03: the marker is hidden away from the caret")
        let list = h.view.textStorage.attribute(.paragraphStyle, at: 8, effectiveRange: nil) as? NSParagraphStyle
        let plain = h.view.textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertGreaterThan(list?.headIndent ?? 0, (plain?.headIndent ?? 0) + 8, "TYP-03: the item's text is indented as a list")
        let tlm = h.view.textLayoutManager!, cm = tlm.textContentManager!
        let loc = cm.location(cm.documentRange.location, offsetBy: 6)!
        tlm.ensureLayout(for: NSTextRange(location: loc))
        XCTAssertTrue(tlm.textLayoutFragment(for: loc) is MarkerFragment, "TYP-03: the dot is drawn by the marker fragment")
    }

    func testTYP11_sixtyKeysPerSecondForFiveSeconds() {
        let h = EditorHarness("")
        defer { h.tearDown() }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz ")
        var expected = ""
        for i in 0..<300 {
            let c = String(alphabet[i % alphabet.count])
            expected += c
            h.key(c)
            EditorHarness.spin(1.0 / 60.0)
        }
        XCTAssertEqual(h.text, expected, "TYP-11: no dropped or reordered characters")
        let work = Perf.shared.samples.filter { $0.name == "keystroke_work" }.suffix(300).map(\.ms)
        XCTAssertGreaterThan(work.count, 100, "TYP-11: keystroke_work was measured for the keys, got \(work.count)")
        XCTAssertLessThan(percentile(work, 0.95), 8, "TYP-11: keystroke_work p95 under 8 ms, was \(percentile(work, 0.95))")
    }

    // MARK: MD / SHP

    private func longLineCase(id: String) {
        let text = String(repeating: "lorem ", count: 1667)
        let h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
        defer { h.tearDown() }
        var ms: [Double] = []
        for i in 0..<60 {
            let t0 = DispatchTime.now().uptimeNanoseconds
            h.key(i % 7 == 6 ? " " : "x")
            ms.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        }
        XCTAssertLessThan(percentile(ms, 0.5), 16, "\(id): typing at the end of 10,000 characters, median \(percentile(ms, 0.5)) ms")
        XCTAssertLessThan(percentile(ms, 0.95), 24, "\(id): typing at the end of 10,000 characters, p95 \(percentile(ms, 0.95)) ms (simulator noise allowed above the 16 ms median)")
        h.save()
        XCTAssertEqual(h.file, h.text, "\(id): byte-exact save")
        XCTAssertGreaterThanOrEqual(h.caretRect.height, bodyLine * 0.9, "\(id): the caret is laid out at the end")
    }

    func testMD11_tenThousandCharactersOnOneLine() { longLineCase(id: "MD-11") }
    func testSHP11_tenThousandCharactersOnOneLine() { longLineCase(id: "SHP-11") }

    private func fiveThousandLinesCase(id: String) {
        let text = longNote(lines: 5000)
        let t0 = Date()
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let open = Date().timeIntervalSince(t0) * 1000 - 70
        XCTAssertLessThan(open, 300, "\(id): opens under 300 ms to first frame, took \(Int(open)) ms (harness spins of 70 ms taken off)")
        let mid = (text as NSString).range(of: "Line 2500 ").location + 10
        h.caret(mid)
        var ms: [Double] = []
        for _ in 0..<30 {
            let t = DispatchTime.now().uptimeNanoseconds
            h.key("x")
            ms.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1_000_000)
        }
        XCTAssertLessThan(percentile(ms, 0.95), 16, "\(id): an edit mid-document restyles one paragraph, p95 \(percentile(ms, 0.95)) ms")
        h.view.setContentOffset(CGPoint(x: 0, y: 20000), animated: false)
        EditorHarness.spin(0.1)
        XCTAssertGreaterThan(h.view.contentSize.height, 20000, "\(id): the whole note is scrollable")
    }

    func testMD12_fiveThousandLines() { fiveThousandLinesCase(id: "MD-12") }
    func testSHP12_fiveThousandLines() { fiveThousandLinesCase(id: "SHP-12") }

    func testMD14_twoHundredKilobyteNote() {
        let line = "A synthetic paragraph with a few words in it, repeated to fill a big note. "
        let text = (0..<2600).map { "\(line)\($0)" }.joined(separator: "\n")
        XCTAssertGreaterThan((text as NSString).length, 195_000, "MD-14: the note is about 200 KB")
        let memBefore = Perf.footprintMB()
        let t0 = Date()
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let open = Date().timeIntervalSince(t0) * 1000 - 70
        XCTAssertLessThan(open, 600, "MD-14: opens within twice the 23 KB budget, took \(Int(open)) ms")
        h.caret(100_000)
        var ms: [Double] = []
        for _ in 0..<30 {
            let t = DispatchTime.now().uptimeNanoseconds
            h.key("x")
            ms.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1_000_000)
        }
        XCTAssertLessThan(percentile(ms, 0.95), 32, "MD-14: typing within twice the budget, p95 \(percentile(ms, 0.95)) ms")
        XCTAssertLessThan(Perf.footprintMB() - memBefore, 400, "MD-14: memory bounded, grew \(Int(Perf.footprintMB() - memBefore)) MB")
    }

    func testSHP01_emptyFile() {
        let h = EditorHarness("")
        defer { h.tearDown() }
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 0, length: 0), "SHP-01: caret at 0")
        XCTAssertGreaterThanOrEqual(h.caretRect.height, bodyLine * 0.9, "SHP-01: a full caret")
    }

    func testSHP08_frontmatterOnly() {
        let h = EditorHarness(raw: "---\ntags: [a]\n---\n", selection: NSRange(location: 17, length: 0), page: true)
        defer { h.tearDown() }
        h.caret((h.text as NSString).length)
        XCTAssertNotNil(h.view.header ?? h.view.belowTitle, "SHP-08: the properties panel shows")
        XCTAssertGreaterThanOrEqual(h.caretRect.height, bodyLine * 0.9, "SHP-08: a full caret below the properties, got \(h.caretRect)")
        XCTAssertEqual(h.caretRect.minX, keyline(h), accuracy: 3, "SHP-08: at the keyline")
        let fm = EditorHarness(raw: "---\ntags: [a]\n---\n", selection: NSRange(location: 18, length: 0), page: true)
        defer { fm.tearDown() }
        fm.type("x")
        XCTAssertEqual(fm.text, "---\ntags: [a]\n---\nx", "SHP-08: the body is typed below the properties")
    }

    func testSHP15_aVeryLongWordWrapsByCharacter() {
        let word = String(repeating: "abcdefghij", count: 50)
        let h = EditorHarness(raw: "go " + word, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let n = (h.text as NSString).length
        let first = rect(h, at: 5)
        let last = rect(h, at: n)
        XCTAssertGreaterThan(last.midY, first.midY + bodyLine, "SHP-15: the word wraps over several lines, \(first) to \(last)")
        for o in stride(from: 3, to: n, by: 37) {
            let r = rect(h, at: o)
            XCTAssertTrue(r.minX >= 0 && r.maxX <= h.view.bounds.width, "SHP-15: caret at \(o) inside the page, got \(r)")
        }
        // A full line takes whole characters: the first line reaches the right margin.
        var o = 4
        while rect(h, at: o + 1).midY == first.midY, o < n - 1 { o += 1 }
        XCTAssertGreaterThan(rect(h, at: o).maxX, h.view.bounds.width - 60, "SHP-15: the first line is filled by character, ends at \(rect(h, at: o))")
        h.caret(n)
        h.left()
        XCTAssertEqual(h.view.selectedRange.location, n - 1, "SHP-15: caret movement works")
        h.view.selectedRange = NSRange(location: 3, length: 0)
        h.coordinator.textViewDidChange(h.view)
        for _ in 0..<30 { h.right() }
        XCTAssertEqual(h.view.selectedRange.location, 33, "SHP-15: thirty Rights move thirty characters")
    }

    // MARK: TXT

    func testTXT07_arabicBulletReturnAndCaret() {
        let h = EditorHarness("- مرحبا|")
        defer { h.tearDown() }
        let start = rect(h, at: 2)
        XCTAssertGreaterThan(start.minX, h.view.bounds.width * 0.6, "TXT-07: the text starts at the right edge in an Arabic item, got \(start)")
        XCTAssertLessThan(h.caretRect.minX, start.minX, "TXT-07: the caret is left of the first glyph")
        h.ret()
        XCTAssertEqual(h.text, "- مرحبا\n- ", "TXT-07: Return continues the list")
        XCTAssertGreaterThanOrEqual(h.caretRect.height, bodyLine * 0.9, "TXT-07: a full caret on the new item")
    }

    func testTXT08_hebrewWithNumbersAndPunctuation() {
        let text = "שלום 123, עולם (45) 6.7!"
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let n = (text as NSString).length
        var seen = Set<Int>()
        for o in 0...n {
            let r = rect(h, at: o)
            XCTAssertTrue(r.minX >= 0 && r.maxX <= h.view.bounds.width && r.height > 0, "TXT-08: caret at \(o) valid, got \(r)")
            seen.insert(Int(r.minX))
        }
        XCTAssertGreaterThanOrEqual(seen.count, n - 4, "TXT-08: stops are distinct, \(seen.count) for \(n + 1) offsets")
        h.select(NSRange(location: 2, length: 8))
        let rects = h.view.selectionRects(for: h.view.selectedTextRange!).map(\.rect)
        XCTAssertFalse(rects.isEmpty, "TXT-08: selection handles have rects")
        XCTAssertTrue(rects.allSatisfy { $0.minX >= 0 && $0.maxX <= h.view.bounds.width }, "TXT-08: selection rects inside the page, \(rects)")
    }

    func testTXT09_wikiLinkWithLatinAndArabic() {
        let h = EditorHarness("see |")
        defer { h.tearDown() }
        h.type("[[Café مرحبا")
        XCTAssertTrue(h.text.hasPrefix("see [[Café مرحبا"), "TXT-09: typed intact, got \(h.text.debugDescription)")
        XCTAssertGreaterThanOrEqual(h.caretRect.height, bodyLine * 0.9, "TXT-09: the caret is full height")
        h.type("]]")
        XCTAssertTrue(h.text.contains("[[Café مرحبا]]"), "TXT-09: the link closes, got \(h.text.debugDescription)")
        h.caret(0)
        let target = h.view.textStorage.attribute(.koreLink, at: 8, effectiveRange: nil) as? String
        XCTAssertEqual(target, "Café مرحبا", "TXT-09: the link target is the whole mixed title")
    }

    func testTXT10_cjkInAHeadingAndATask() {
        let h = EditorHarness(raw: "## 日本語の見出し\n- [ ] 日本語のタスク", selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.caret(6)
        XCTAssertGreaterThanOrEqual(h.caretRect.height, bodyLine * 0.9, "TXT-10: the heading's caret is full height, got \(h.caretRect)")
        h.caret((h.text as NSString).length)
        XCTAssertGreaterThanOrEqual(h.caretRect.height, bodyLine * 0.9, "TXT-10: the task's caret is full height, got \(h.caretRect)")
        XCTAssertGreaterThan(h.caretRect.minY, rect(h, at: 3).maxY - 2, "TXT-10: lines do not overlap")
        let long = String(repeating: "日本語のテキスト", count: 30)
        let w = EditorHarness(raw: long, selection: NSRange(location: 0, length: 0))
        defer { w.tearDown() }
        let n = (long as NSString).length
        let y0 = rect(w, at: 0).midY
        var o = 1
        while rect(w, at: o).midY == y0, o < n { o += 1 }
        XCTAssertLessThan(o, n, "TXT-10: the line wraps")
        // Less room left than one more character takes.
        let glyph = rect(w, at: 1).minX - rect(w, at: 0).minX, inset = rect(w, at: 0).minX
        XCTAssertGreaterThan(glyph, 10, "TXT-10: a character's width")
        XCTAssertLessThan(w.view.bounds.width - inset - (rect(w, at: o - 1).minX + glyph), glyph, "TXT-10: wraps by character, the first line fills the width, its last one at \(rect(w, at: o - 1))")
    }

    func testTXT11_cjkCompositionInATask() {
        let h = EditorHarness("- [ ] |")
        defer { h.tearDown() }
        for s in ["に", "にほ", "にほん", "日本"] {
            h.view.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0))
            EditorHarness.spin(0)
        }
        XCTAssertNotNil(h.view.markedTextRange, "TXT-11: composing")
        h.view.unmarkText()
        h.coordinator.textViewDidChange(h.view)
        EditorHarness.spin(0)
        XCTAssertEqual(h.marked, "- [ ] 日本|", "TXT-11: committed after the task marker")
        h.save()
        XCTAssertEqual(h.file, "- [ ] 日本", "TXT-11: saved intact")
    }

    func testTXT14_rightToLeftOverrideCharacters() {
        let rlo = "\u{202E}"
        let h = EditorHarness(raw: "a\(rlo)bc **d\(rlo)e**\nplain", selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        XCTAssertTrue(h.text.contains(rlo), "TXT-14: the character stays in the text")
        h.caret((h.text as NSString).length)
        let plain = EditorHarness(raw: "abc **de**\nplain", selection: NSRange(location: 0, length: 0))
        defer { plain.tearDown() }
        plain.caret((plain.text as NSString).length)
        XCTAssertEqual(h.caretRect.minX, plain.caretRect.minX, accuracy: 1, "TXT-14: the next line is not mirrored by the override, got \(h.caretRect) vs \(plain.caretRect)")
        XCTAssertEqual(h.caretRect.height, plain.caretRect.height, accuracy: 1, "TXT-14: no layout bleed")
        let bold = (h.text as NSString).range(of: "d")
        let font = h.view.textStorage.attribute(.font, at: bold.location, effectiveRange: nil) as? UIFont
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.traitBold) == true, "TXT-14: Markdown around it is still read")
        h.save()
        XCTAssertEqual(h.file, h.text, "TXT-14: saved as typed")
    }

    // MARK: PST

    private func pngData() -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { c in
            UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return image.pngData()!
    }

    func testPST16_pasteAnImage() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        UIPasteboard.general.setItems([["public.png": pngData()]])
        h.view.paste(nil)
        EditorHarness.spin(0.2)
        let re = try! NSRegularExpression(pattern: #"^a\n!\[\]\(assets/pasted-\d+\.png\)$"#)
        XCTAssertNotNil(re.firstMatch(in: h.text, range: NSRange(location: 0, length: (h.text as NSString).length)), "PST-16: the embed is on its own line at the caret, got \(h.text.debugDescription)")
        let name = h.text.components(separatedBy: "(").last?.dropLast() ?? ""
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.root.appendingPathComponent(String(name)).path), "PST-16: the picture is saved at \(name)")
        let empty = EditorHarness("|")
        defer { empty.tearDown() }
        UIPasteboard.general.setItems([["public.png": pngData()]])
        empty.view.paste(nil)
        EditorHarness.spin(0.2)
        XCTAssertTrue(empty.text.hasPrefix("![](assets/pasted-") && !empty.text.hasPrefix("\n") && !empty.text.hasSuffix("\n\n"), "PST-16: no extra blank lines on an empty line, got \(empty.text.debugDescription)")
    }

    func testPST20_pasteWithAnEmptyPasteboard() {
        let h = EditorHarness("a|")
        defer { h.tearDown() }
        UIPasteboard.general.items = []
        XCTAssertFalse(h.view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil), "PST-20: Paste is hidden in the edit menu")
        h.view.paste(nil)
        EditorHarness.spin(0.1)
        XCTAssertEqual(h.marked, "a|", "PST-20: a no-op")
    }

    func testPST21_pasteOneMegabyteOfText() {
        let chunk = "Synthetic pasted line with a few words in it, repeated.\n"
        let big = String(repeating: chunk, count: 1_000_000 / chunk.utf8.count + 1)
        let h = EditorHarness("|")
        defer { h.tearDown() }
        UIPasteboard.general.string = big
        let t0 = Date()
        h.view.paste(nil)
        let deadline = Date().addingTimeInterval(5)
        while (h.text as NSString).length < (big as NSString).length, Date() < deadline { EditorHarness.spin(0.005) }
        let seconds = Date().timeIntervalSince(t0)
        XCTAssertEqual(h.text, big, "PST-21: the whole text arrived")
        XCTAssertLessThan(seconds, 1, "PST-21: completes under 1 s, took \(seconds)")
        h.save()
        XCTAssertEqual(h.file, big, "PST-21: saved")
    }

    func testPST29_holdingSelectedTextMovesItsBlockNotATextDrag() {
        // Decision: a hold is Kore's block drag (the margin handle of Tauri),
        // so the system text drag stays off; text leaves the note by Copy or Share.
        let h = EditorHarness("one [two] three")
        defer { h.tearDown() }
        XCTAssertEqual(h.view.textDragInteraction?.isEnabled ?? false, false, "PST-29: the system text drag is off, a hold lifts the block")
        XCTAssertTrue(h.view.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil), "PST-29: the selection can be copied out")
    }

    // MARK: KBD

    func testKBD02_dismissingTheKeyboardHidesTheCaretLineSyntax() {
        let text = longNote(lines: 120) + "## Heading"
        let h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
        defer { h.tearDown() }
        let last = (text as NSString).length - 10
        h.caret(last + 10)
        XCTAssertFalse(isHidden(h, at: last), "KBD-02: the `##` shows while the caret is on the line")
        h.view.setContentOffset(CGPoint(x: 0, y: 1200), animated: false)
        EditorHarness.spin(0.1)
        let before = h.view.contentOffset.y
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.3)
        XCTAssertTrue(isHidden(h, at: last), "KBD-02: the syntax of the caret line (`##`) hides once the keyboard is gone")
        XCTAssertEqual(h.view.contentOffset.y, before, accuracy: 2, "KBD-02: the scroll offset is unchanged")
    }

    func testKBD05_hardwareKeyboardFormatBarAndShortcuts() {
        let h = EditorHarness("[abc] def")
        defer { h.tearDown() }
        XCTAssertNotNil(h.view.inputAccessoryView, "KBD-05: the format bar is the input accessory")
        XCTAssertTrue(h.view.inputAccessoryView === h.coordinator.bar, "KBD-05: it is the editor's own bar")
        shortcut(h, "b", .command, id: "KBD-05")
        XCTAssertEqual(h.text, "**abc** def", "KBD-05: Cmd-B works")
    }

    func testKBD12_propertiesWrittenWhileTypingIsNotSaved() {
        let h = EditorHarness("---\ntags: [a]\n---\nbody|", page: true)
        defer { h.tearDown() }
        h.save()
        h.type(" typed")
        h.diskChange("---\ntags: [a, b]\n---\nbody")
        EditorHarness.spin(0.1)
        XCTAssertTrue(h.text.contains("typed"), "KBD-12: the typing is kept, got \(h.text.debugDescription)")
        XCTAssertTrue(h.text.contains("tags: [a, b]"), "KBD-12: the property change is kept, got \(h.text.debugDescription)")
        h.save()
        XCTAssertTrue(h.file.contains("typed") && h.file.contains("tags: [a, b]"), "KBD-12: both in the file, got \(h.file.debugDescription)")
    }

    func testKBD15_smallestDynamicTypeSizeKeepsTheLayout() {
        let saved = Tokens.bodySize
        defer { Tokens.bodySize = saved }
        Tokens.bodySize = Tokens.scaledBody(.extraSmall)
        XCTAssertLessThan(Tokens.bodySize, 17, "KBD-15: the smallest category is smaller than the default")
        let h = EditorHarness("- a\n- [ ] b\n## c|")
        defer { h.tearDown() }
        let line = Tokens.prose(Tokens.bodySize).lineHeight
        XCTAssertGreaterThanOrEqual(h.caretRect.height, line * 0.9, "KBD-15: the caret tracks the smaller text, got \(h.caretRect)")
        h.caret(0)
        XCTAssertGreaterThan(h.view.contentSize.height, 20, "KBD-15: the layout does not collapse")
        h.caret(14)
        for o in [0, 1] {
            let a = h.view.textStorage.attributes(at: o, effectiveRange: nil)
            let hiddenKern = (a[.kern] as? CGFloat) ?? 0
            // Out of sight in the line's own font it gives back its width; before the words it is a hair wide.
            let isHair = ((a[.font] as? UIFont)?.pointSize ?? 99) < 1
            XCTAssertTrue(isHidden(h, at: o) && (isHair || hiddenKern < 0), "KBD-15: the list marker at \(o) is still hidden at zero width, kern \(hiddenKern)")
        }
    }

    func testKBD16_textSizePrefScalesKeylinesAndColumns() {
        for size in EditorPrefs.sizes {
            EditorPrefs.textSize = size
            XCTAssertEqual(Tokens.bodySize, size, accuracy: 2, "KBD-16: the pref \(size) sets the body, got \(Tokens.bodySize)")
            let h = EditorHarness("- a|")
            let r = h.caretRect
            let column = (Tokens.leadingRelaxed * Tokens.bodySize).rounded()
            XCTAssertEqual(r.height, Tokens.prose(Tokens.bodySize).lineHeight / Tokens.leadingRelaxed * 1.2, accuracy: 6, "KBD-16: caret height scales at \(size), got \(r)")
            let marker = rect(h, at: 2)
            XCTAssertEqual(marker.minX - keyline(h), column, accuracy: 4, "KBD-16: the list column scales at \(size), got \(marker.minX - keyline(h)) want \(column)")
            h.tearDown()
        }
    }

    private func luminance(_ c: UIColor, _ style: UIUserInterfaceStyle) -> CGFloat {
        let t = UITraitCollection(userInterfaceStyle: style)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.resolvedColor(with: t).getRed(&r, green: &g, blue: &b, alpha: &a)
        func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }

    func testKBD17_lightAndDarkSwitchWhileEditing() {
        let theme = Appearance.theme
        Appearance.theme = .system
        defer { Appearance.theme = theme }
        let h = EditorHarness("one [two] three")
        defer { h.tearDown() }
        let sel = h.view.selectedRange
        let color = h.view.textStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        h.window.overrideUserInterfaceStyle = .light
        EditorHarness.spin(0.1)
        h.window.overrideUserInterfaceStyle = .dark
        EditorHarness.spin(0.2)
        XCTAssertEqual(h.view.selectedRange, sel, "KBD-17: the selection survives the switch")
        XCTAssertTrue(h.view.isFirstResponder, "KBD-17: editing continues")
        let light = color?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let dark = color?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertNotEqual(light, dark, "KBD-17: the text colour has a light and a dark value")
        // pnpm lint:colors floors: text and secondary 4.5, muted meta text 3.
        for (name, fg, floor) in [("text", Tokens.text, 4.5), ("textSecondary", Tokens.textSecondary, 4.5), ("textMuted", Tokens.textMuted, 3.0)] {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let a = luminance(fg, style), b = luminance(Tokens.surfaceApp, style)
                let ratio = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                XCTAssertGreaterThanOrEqual(ratio, floor, "KBD-17: \(name) on the page clears \(floor) in \(style.rawValue), ratio \(ratio)")
            }
        }
    }

    func testKBD18_rotationMidEditKeepsTheCaretLine() {
        let text = longNote(lines: 150)
        let h = EditorHarness(raw: text, selection: NSRange(location: 3000, length: 0))
        defer { h.tearDown() }
        h.caret(3000)
        h.view.layoutIfNeeded()
        h.view.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange) }
        h.view.revealCaret()
        EditorHarness.spin(0.1)
        let width = h.coordinator.styler.contentWidth
        let before = h.caretRect
        XCTAssertTrue(before.minY >= h.view.contentOffset.y - 2 && before.maxY <= h.view.contentOffset.y + h.view.bounds.height + 2, "KBD-18: setup, the caret line is on screen before the turn: caret \(before) offset \(h.view.contentOffset.y) page \(h.view.bounds.height)")
        h.window.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        h.window.rootViewController?.view.setNeedsLayout()
        h.window.rootViewController?.view.layoutIfNeeded()
        h.view.layoutIfNeeded()
        EditorHarness.spin(0.3)
        h.view.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange) }
        XCTAssertGreaterThan(h.coordinator.styler.contentWidth, width + 100, "KBD-18: the text width change reaches the styler (textWidthChanged), \(width) to \(h.coordinator.styler.contentWidth)")
        XCTAssertEqual(h.view.selectedRange, NSRange(location: 3000, length: 0), "KBD-18: the caret stays")
        let r = h.caretRect
        XCTAssertTrue(r.minY >= h.view.contentOffset.y - 2 && r.maxY <= h.view.contentOffset.y + h.view.bounds.height + 2, "KBD-18: the caret line is still on screen, caret \(r) offset \(h.view.contentOffset.y) page \(h.view.bounds.height)")
    }

    func testKBD19_editorWidthFollowsTheScene() {
        let h = EditorHarness("a long enough line to carry a caret in the middle|")
        defer { h.tearDown() }
        for width in [1024.0, 678.0, 320.0, 402.0] {
            h.window.frame = CGRect(x: 0, y: 0, width: width, height: 800)
            h.window.rootViewController?.view.setNeedsLayout()
            h.window.rootViewController?.view.layoutIfNeeded()
            h.view.layoutIfNeeded()
            EditorHarness.spin(0.2)
            let want = h.view.textContainer.size.width - 2 * h.view.textContainer.lineFragmentPadding
            XCTAssertEqual(h.coordinator.styler.contentWidth, want, accuracy: 1, "KBD-19: the styler's width follows a \(Int(width)) pt scene, got \(h.coordinator.styler.contentWidth) want \(want)")
            XCTAssertEqual(h.view.selectedRange.location, (h.text as NSString).length, "KBD-19: the caret is kept at \(Int(width)) pt")
        }
    }

    func testKBD23_outlineJumpScrollsToTheHeading() {
        let text = (0..<8).map { "## Section \($0)\n" + longNote(lines: 12) }.joined()
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        h.view.layoutIfNeeded()
        let target = (text as NSString).range(of: "## Section 6").location
        h.view.reveal(target)
        EditorHarness.spin(0.7)
        let r = rect(h, at: target + 3)
        XCTAssertTrue(r.minY >= h.view.contentOffset.y - 2 && r.maxY <= h.view.contentOffset.y + h.view.bounds.height, "KBD-23: the heading is on screen after the jump, rect \(r) offset \(h.view.contentOffset.y)")
        XCTAssertGreaterThan(h.view.contentOffset.y, 500, "KBD-23: the page scrolled")
        let caret = h.view.selectedRange.location
        XCTAssertFalse(isHidden(h, at: min(caret, (text as NSString).length - 1)) && caret < (text as NSString).length, "KBD-23: the caret is not left inside hidden syntax, at \(caret)")
    }

    func testKBD28_theBarNamesTheSectionOnScreen() {
        let text = longNote(lines: 60) + (0..<4).map { "## Section \($0)\n" + longNote(lines: 40) }.joined()
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let chrome = h.coordinator.chrome
        XCTAssertNil(chrome.section, "KBD-28: none while the keyboard is up")
        _ = h.view.resignFirstResponder()
        EditorHarness.spin(0.1)
        XCTAssertEqual(chrome.section, "Outline", "KBD-28: above the first section")
        h.view.reveal((text as NSString).range(of: "## Section 2").location)
        EditorHarness.spin(0.7)
        XCTAssertEqual(chrome.section, "Section 2", "KBD-28: the section jumped to")
    }

    func testKBD28b_aShortSectionJumpedToKeepsItsName() {
        let text = longNote(lines: 60) + (0..<4).map { "## Section \($0)\nA line.\n" }.joined() + longNote(lines: 60)
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        _ = h.view.resignFirstResponder()
        h.view.reveal((text as NSString).range(of: "## Section 1").location)
        EditorHarness.spin(0.7)
        XCTAssertEqual(h.coordinator.chrome.section, "Section 1", "KBD-28: the next ones are in the page's top third too")
        _ = h.view.accessibilityScroll(.down)
        XCTAssertNil(h.view.picked, "KBD-28: a scroll takes over from the jump")
    }

    func testKBD24_headingFoldHidesTheSectionAndUnfoldsWhenTheCaretEntersIt() {
        let text = "# T\n## A\nbody1\nbody2\n## B\nbodyB\n"
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let ns = text as NSString
        let sections = HeadingFolds.sections(ns)
        guard let a = sections.first(where: { $0.key.contains(":A:") }) else { return XCTFail("KBD-24: no section A") }
        h.coordinator.styler.folded.insert(a.key)
        h.view.textStorage.beginEditing()
        h.coordinator.styler.restyleAll(h.view.textStorage)
        h.view.textStorage.endEditing()
        h.caret(ns.range(of: "bodyB").location)
        EditorHarness.spin(0.05)
        let body1 = ns.range(of: "body1").location
        XCTAssertTrue(isHidden(h, at: body1), "KBD-24: the folded section is hidden")
        XCTAssertFalse(isHidden(h, at: ns.range(of: "bodyB").location), "KBD-24: the next section stays")
        h.caret(body1 + 2)
        EditorHarness.spin(0.05)
        XCTAssertFalse(isHidden(h, at: body1), "KBD-24: the section unfolds when the caret moves into it")
        XCTAssertFalse(isHidden(h, at: ns.range(of: "body2").location), "KBD-24: the whole section unfolds")
    }

    /// Every heading with something under it shows its chevron, caret or not
    /// (Tauri's iPhone); an empty one and the title have none.
    func testKBD24b_everyFoldableHeadingHasItsChevron() {
        let text = "# T\n## A\nbody\n## Empty\n## B\nbodyB"
        let h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
        defer { h.tearDown() }
        let ns = text as NSString
        let fold = { (words: String) in h.view.textStorage.attribute(.koreFold, at: ns.range(of: words).location, effectiveRange: nil) as? FoldMark }
        XCTAssertNotNil(fold("## A"), "KBD-24b: a heading away from the caret has its chevron")
        XCTAssertNotNil(fold("## B"), "KBD-24b: the caret's section heading has it too")
        XCTAssertNil(fold("## Empty"), "KBD-24b: a heading with nothing under it has none")
        XCTAssertNil(fold("# T"), "KBD-24b: the title has none")
    }

    /// A bullet with children folds as a heading does (Tauri's collapsed
    /// item, written `+ ` as Tauri and the Mac save it): its chevron at the
    /// line's end, its children hidden until the caret goes in, its dot on
    /// Tauri's accent ring; a childless bullet and a leaf have no chevron.
    func testKBD24c_aFoldedBulletHidesItsChildren() {
        let open = "# T\n- Parent\n  - child one\n    - grandchild\n- Alone\nAfter\n"
        let text = open.replacingOccurrences(of: "- Parent", with: "+ Parent")
        let h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
        defer { h.tearDown() }
        let ns = text as NSString
        let at = { (words: String) in ns.range(of: words).location }
        let fold = { (words: String) in h.view.textStorage.attribute(.koreFold, at: at(words), effectiveRange: nil) as? FoldMark }
        EditorHarness.spin(0.05)
        XCTAssertEqual(fold("+ Parent")?.key, "list:Parent:0", "KBD-24c: a parent bullet has its chevron")
        XCTAssertEqual(fold("+ Parent")?.folded, true, "KBD-24c: `+ ` reads as folded")
        XCTAssertNil(fold("- Alone"), "KBD-24c: a bullet with nothing under it has none")
        XCTAssertTrue(isHidden(h, at: at("child one")), "KBD-24c: the children fold away")
        XCTAssertTrue(isHidden(h, at: at("grandchild")), "KBD-24c: all the way down")
        XCTAssertFalse(isHidden(h, at: at("Parent")), "KBD-24c: the bullet stays")
        XCTAssertFalse(isHidden(h, at: at("Alone")), "KBD-24c: its sibling stays")
        let marker = h.view.textStorage.attribute(.koreMarker, at: at("+ Parent"), effectiveRange: nil) as? ListMarker
        XCTAssertEqual(marker?.folded, true, "KBD-24c: the bullet wears the folded ring")
        h.caret(at("grandchild") + 2)
        EditorHarness.spin(0.05)
        XCTAssertFalse(isHidden(h, at: at("child one")), "KBD-24c: the caret going in opens it")
    }

    /// A fold changed by an edit away from the chevron shows or hides every
    /// line under the bullet, not only the next one.
    func testKBD24d_aFoldUndoneOrSplitShowsAllItsLines() {
        let text = "# T\n- Parent\n  - one\n  - two\n  - three\nAfter\n"
        let h = EditorHarness(raw: text, selection: NSRange(location: (text as NSString).length, length: 0))
        defer { h.tearDown() }
        let hidden = { ["one", "two", "three"].map { self.isHidden(h, at: (h.text as NSString).range(of: $0).location) } }
        h.coordinator.toggleFold("list:Parent:0", in: h.view)
        XCTAssertTrue(h.text.contains("+ Parent"), h.text)
        XCTAssertEqual(hidden(), [true, true, true], "KBD-24d: folded")
        EditorHarness.spin(0.05)
        h.view.undoManager?.undo()
        XCTAssertTrue(h.text.contains("- Parent"), h.text)
        XCTAssertEqual(hidden(), [false, false, false], "KBD-24d: undone")
        h.view.undoManager?.redo()
        XCTAssertEqual(hidden(), [true, true, true], "KBD-24d: redone")
        h.caret((h.text as NSString).range(of: "rent").location)
        h.ret()
        XCTAssertTrue(h.text.contains("+ Pa\n- rent\n  - one"), h.text)
        XCTAssertEqual(hidden(), [false, false, false], "KBD-24d: split")
    }

    /// The note ends inside a fold: the caret there opens it, so typing shows.
    func testKBD24e_theCaretAtTheNotesEndOpensTheFoldItIsIn() {
        let text = "# T\n+ Parent\n  - child"
        let h = EditorHarness(raw: text, selection: NSRange(location: 2, length: 0))
        defer { h.tearDown() }
        let child = (text as NSString).range(of: "child").location
        EditorHarness.spin(0.05)
        XCTAssertTrue(isHidden(h, at: child), "KBD-24e: folded")
        h.caret((text as NSString).length)
        EditorHarness.spin(0.05)
        XCTAssertFalse(isHidden(h, at: child), "KBD-24e: open with the caret at the end")
        h.caret(2)
        EditorHarness.spin(0.05)
        XCTAssertTrue(isHidden(h, at: child), "KBD-24e: folded again")
    }

    func testKBD25_zoomIntoABlockKeepsTheWholeNote() {
        let prefix = "# T\n" + String(repeating: "Before the block.\n", count: 300)
        let text = prefix + "## A\nbody\n## B\nother\n"
        let h = EditorHarness(raw: text, selection: NSRange(location: 0, length: 0))
        defer { h.tearDown() }
        let ns = text as NSString
        h.coordinator.zoomBlock(at: ns.range(of: "## A").location)
        XCTAssertTrue(isHidden(h, at: 3100), "KBD-25: the preceding text is hidden before the first frame")
        EditorHarness.spin(0.1)
        XCTAssertTrue(isHidden(h, at: ns.range(of: "other").location), "KBD-25: lines outside the block are hidden")
        XCTAssertFalse(isHidden(h, at: ns.range(of: "body").location), "KBD-25: the block's lines show")
        _ = h.view.becomeFirstResponder()
        h.caret(ns.range(of: "body").location + 4)
        h.type("X")
        XCTAssertEqual(h.text, prefix + "## A\nbodyX\n## B\nother\n", "KBD-25: an edit inside keeps the Markdown of the whole note")
        h.save()
        XCTAssertEqual(h.file, prefix + "## A\nbodyX\n## B\nother\n", "KBD-25: the file has the whole note")
    }
}

extension EditorHarness {
    var undoManagerCanUndo: Bool { view.undoManager?.canUndo ?? false }
}
