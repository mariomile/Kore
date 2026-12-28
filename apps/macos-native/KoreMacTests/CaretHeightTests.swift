import AppKit
import SwiftUI
import XCTest
@testable import Kore_Native

/// A line that is only hidden marks (a heading or a quote with no words yet,
/// a table's row with empty cells) stands as tall as its first letter will:
/// the caret shows there, and the letter moves nothing. In a key window, where
/// the caret shows. And in Arabic and Hebrew, beside the words.
@MainActor final class CaretHeightTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kore-caret-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    /// `marked` in the note's editor, the caret at its `^`.
    private func editor(_ marked: String) async throws -> MacNoteTextView {
        let text = marked.replacingOccurrences(of: "^", with: ""), caret = (marked as NSString).range(of: "^").location
        let vault = Vault(root: root), path = "\(UUID().uuidString).md"
        try text.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
        let window = LiveWindow.make(MacEditor(path: path, vault: vault, header: Color.clear.frame(height: 24)), size: NSSize(width: 760, height: 520), isAlwaysKey: true, in: self)
        try await LiveWindow.live(0.5)
        let view = try XCTUnwrap(MacSession.descendants(of: XCTUnwrap(window.contentView)).compactMap { $0 as? MacNoteTextView }.first)
        window.makeFirstResponder(view)
        // From another line, as a person comes to it.
        view.setSelectedRange(NSRange(location: 0, length: 0))
        try await LiveWindow.live(0.1)
        view.setSelectedRange(NSRange(location: caret, length: 0))
        try await LiveWindow.live(0.3)
        return view
    }

    /// Where the caret stands, with what AppKit and the gliding bar say of it.
    private func caret(in view: MacNoteTextView, _ step: String) throws -> NSRect {
        let rect = try XCTUnwrap(view.caretRect(), step)
        let system = MacSession.descendants(of: view).compactMap { $0 as? NSTextInsertionIndicator }.map { view.convert($0.frame, from: $0.superview) }
        print("Executed caret \(step): \(rect), AppKit's \(system), the bar \(view.smoothCaret.map { "\($0.frame) hidden \($0.isHidden)" } ?? "none"), key \(view.window?.isKeyWindow == true)")
        return rect
    }

    private func bottom(of view: MacNoteTextView) -> CGFloat {
        view.textLayoutManager.map { $0.ensureLayout(for: $0.documentRange); return $0.usageBoundsForTextContainer.maxY } ?? 0
    }

    func testTheCaretIsAsTallAsTheFirstLetterWillBe() async throws {
        for marked in ["Tide\n\n# ^\n\nEnd", "Tide\n\n## ^\n\nEnd", "Tide\n\n### ^", "Tide\n\n> ^\n\nEnd", "Tide\n\n> ^", "Tide\n\n- ^\n\nEnd",
                       "- a\n  b\n  ^\n- c", "- a\n  b\n  ^", "- a\n  ```\n  x\n  ^\n  ```\n- c",
                       "| a | b |\n|---|---|\n|^ |\n\nEnd", "| a | b |\n|---|---|\n| ^ | |", "|^ | |\n|---|---|\n| 1 | 2 |",
                       "| a | |\n|---|---|\n| | ^|"] {
            let view = try await editor(marked), name = marked.debugDescription
            let empty = try caret(in: view, name), page = bottom(of: view)
            view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
            try await LiveWindow.live(0.3)
            let typed = try caret(in: view, name + ", a letter")
            XCTAssertGreaterThan(typed.height, 14, "\(name): a letter's caret")
            XCTAssertEqual(empty.height, typed.height, accuracy: 1, "\(name): the caret's height")
            XCTAssertEqual(empty.minY, typed.minY, accuracy: 1, "\(name): the caret's place")
            XCTAssertEqual(page, bottom(of: view), accuracy: 1, "\(name): the lines under it stay")
        }
    }

    /// The bar a person sees, after a third Return at the end of a note: the
    /// first letter leaves it on its row, at every text size.
    func testTheBarStaysOnItsRowAfterThreeReturns() async throws {
        let kept = MacAppearance.textScale
        defer { MacAppearance.textScale = kept }
        for size in NoteTextSize.allCases {
            MacAppearance.textScale = size.scale
            for above in ["Tide", "- a", "- a\n  - b", "1. a", "> a", "> [!note] T\n> b", "[site](https://example.com)"] {
                let name = "\(size), \(above.debugDescription)", view = try await editor(above + "\n\n\n^")
                let empty = try caret(in: view, name), bar = try XCTUnwrap(view.smoothCaret)
                XCTAssertFalse(bar.isHidden, "\(name): the bar shows")
                // It glides there in 0.11 s: on a busy Mac it may have just set off.
                for _ in 0..<20 where abs(bar.frame.midY - empty.midY) > 1 { try await LiveWindow.live(0.05) }
                XCTAssertEqual(bar.frame.midY, empty.midY, accuracy: 1, "\(name): the bar on the empty line")
                view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
                try await LiveWindow.live(0.3)
                XCTAssertEqual(try caret(in: view, name + ", a letter").midY, empty.midY, accuracy: 1, "\(name): the caret's row")
                XCTAssertEqual(bar.frame.midY, empty.midY, accuracy: 1, "\(name): the bar's row")
            }
        }
    }

    /// Sent off and called back before its first frame, on a busy Mac or by
    /// two quick keys, the bar landed on the line it was called back from.
    func testTheBarComesBackBeforeItsFirstFrame() async throws {
        let view = try await editor("Tide^"), bar = MacSmoothCaret()
        view.addSubview(bar)
        let here = NSRect(x: 40, y: 180, width: 2, height: 20), there = here.offsetBy(dx: 0, dy: -72)
        bar.move(to: here)
        try await LiveWindow.live(0.2)
        bar.move(to: there)
        bar.move(to: here)
        try await LiveWindow.live(0.4)
        XCTAssertEqual(bar.frame, here, "called back while it glides")
        bar.move(to: there)
        bar.hide()
        bar.move(to: here)
        try await LiveWindow.live(0.4)
        XCTAssertEqual(bar.frame, here, "hidden while it glides")
    }

    /// PROBE ONLY, never merge: the case that went red in two full passes, many
    /// times, by turns without a cure, with the one in `move`, and with both.
    func testProbeTheBarUnderACallout() async throws {
        let kept = MacAppearance.textScale
        defer {
            MacAppearance.textScale = kept
            MacSmoothCaret.variant = 1
        }
        var stuck = [0, 0, 0], cameBack = [0, 0, 0], corrected = [0, 0, 0], asked = [0, 0, 0]
        for round in 0..<40 {
            for size in NoteTextSize.allCases {
                for variant in 0..<3 {
                    MacAppearance.textScale = size.scale
                    MacSmoothCaret.variant = variant
                    MacSmoothCaret.moves = []
                    let view = try await editor("> [!note] T\n> b\n\n\n^"), bar = try XCTUnwrap(view.smoothCaret), window = view.window
                    asked[variant] += 1
                    for _ in 0..<20 where abs(bar.frame.minY - (view.caretRect()?.minY ?? 0)) > 1 { try await LiveWindow.live(0.05) }
                    let wants = try XCTUnwrap(view.caretRect()).minY, at = bar.frame.minY
                    let story = MacSmoothCaret.moves.joined(separator: " | ")
                    if abs(at - wants) > 1 {
                        stuck[variant] += 1
                        view.followCaretSoon()
                        try await LiveWindow.live(0.4)
                        let back = abs(bar.frame.minY - wants) <= 1
                        if back { cameBack[variant] += 1 }
                        print("Executed probe STUCK variant \(variant) round \(round) \(size): bar \(at), wants \(wants), asked again it came back \(back): \(story)")
                    } else if MacSmoothCaret.moves.contains(where: { $0.contains("02, frame") }) {
                        corrected[variant] += 1
                        print("Executed probe corrected variant \(variant) round \(round) \(size): \(story)")
                    }
                    window?.orderOut(nil)
                    window?.contentView = NSView()
                }
            }
        }
        for variant in 0..<3 {
            print("Executed probe TOTAL variant \(variant): \(stuck[variant]) stuck of \(asked[variant]), \(cameBack[variant]) came back when asked again, \(corrected[variant]) had a wrong place on the way")
        }
        XCTAssertEqual(stuck[2], 0)
    }

    /// On an item or a quote with no words yet, where the first letter goes.
    func testTheFirstLetterStandsWhereTheCaretWas() async throws {
        for marked in ["Tide\n\n- ^\n\nEnd", "Tide\n\n- ^", "Tide\n\n- [ ] ^", "- a\n  - ^\n- b", "Tide\n\n1. ^", "Tide\n\n> ^"] {
            let view = try await editor(marked), name = marked.debugDescription, start = view.selectedRange()
            let empty = try caret(in: view, name)
            view.insertText("M", replacementRange: NSRange(location: NSNotFound, length: 0))
            view.setSelectedRange(start)
            try await LiveWindow.live(0.3)
            XCTAssertEqual(empty.minX, try caret(in: view, name + ", before the letter").minX, accuracy: 1, name)
        }
    }

    /// The bar on screen ends where the line's first letter starts, read from
    /// the page's picture. The first line of a day's note is a bullet.
    func testTheCaretDoesNotTouchTheFirstLetter() async throws {
        for marked in ["- ^Dinner", "- a\n- ^Dinner", "- a\n  - ^Dinner", "- [ ] ^Dinner", "Tide\n\n1. ^Dinner", "> ^Dinner", "^Dinner", "Tide\n\n## ^Dinner"] {
            let view = try await editor(marked), name = marked.debugDescription
            let row = try caret(in: view, name), bar = try XCTUnwrap(view.smoothCaret)
            XCTAssertFalse(bar.isHidden, "\(name): the bar shows")
            let end = bar.frame.maxX
            view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
            try await LiveWindow.live(0.3)
            // From just before the caret: a number stands there, before the words.
            let letter = try ink(of: view, on: row, from: row.minX - 3).lowerBound
            print("Executed caret \(name): the bar ends at \(end), the letter starts at \(letter)")
            XCTAssertLessThanOrEqual(end, letter + 0.25, "\(name): the caret stands on its first letter")
        }
    }

    /// AppKit takes its caret away around a key, and may then have no input
    /// rect either: on a note's empty last line the caret stands without both.
    func testTheCaretOfTheEmptyLastLineNeedsNoneOfAppKits() async throws {
        for marked in ["Tide\n^", "Tide\n\n^", "- a\n^", "> abc\n^", "## Tide\n^", "```\nx\n```\n^", "| a |\n|---|\n| b |\n^"] {
            let view = try await editor(marked), name = marked.debugDescription
            let there = try caret(in: view, name)
            for indicator in MacSession.descendants(of: view).compactMap({ $0 as? NSTextInsertionIndicator }) { indicator.removeFromSuperview() }
            let gone = try withoutInputRects {
                XCTAssertEqual(view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil), .zero, "AppKit has no input rect")
                return try caret(in: view, name + ", AppKit's away")
            }
            XCTAssertEqual(gone.midY, there.midY, accuracy: 1, "\(name): the caret's line")
            XCTAssertEqual(gone.height, there.height, accuracy: 1, "\(name): the caret's height")
            XCTAssertEqual(gone.minX, there.minX, accuracy: 2, "\(name): the caret's side")
        }
    }

    /// `body` while AppKit answers every text view with an empty input rect.
    private func withoutInputRects<Result>(_ body: () throws -> Result) throws -> Result {
        let method = try XCTUnwrap(class_getInstanceMethod(NSTextView.self, #selector(NSTextInputClient.firstRect(forCharacterRange:actualRange:))))
        let empty: @convention(block) (AnyObject, NSRange, NSRangePointer?) -> NSRect = { _, _, _ in .zero }
        let appKits = method_setImplementation(method, imp_implementationWithBlock(empty))
        defer { imp_removeBlock(method_setImplementation(method, appKits)) }
        return try body()
    }

    /// Every cell of a row emptied at once (random keys, seed 1908496).
    func testTheCaretStaysInARowWhoseCellsAreEmptied() async throws {
        let view = try await editor("| a | b |\n|---|---|\n| ^1 | 2 |"), full = try caret(in: view, "a row with words")
        view.setSelectedRange((view.string as NSString).range(of: "1 | 2 "))
        view.deleteBackward(nil)
        try await LiveWindow.live(0.3)
        XCTAssertEqual(view.string, "| a | b |\n|---|---|\n| |")
        let empty = try caret(in: view, "the row emptied")
        XCTAssertEqual(empty.height, full.height, accuracy: 1)
        XCTAssertEqual(empty.minY, full.minY, accuracy: 1)
    }

    /// Random keys, 2026-12-24: beside the words, in the column. The text
    /// before the key, its caret at `^`, and what is done there.
    func testTheCaretStaysInTheColumnOfALineFromRightToLeft() async throws {
        let yaml = "---\ntitle: Note\ntags:\n  - one\n---\n"
        typealias Step = @MainActor (MacNoteTextView) -> Void
        func type(_ words: String) -> Step {
            { view in for letter in words { view.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) } }
        }
        func backspace(_ times: Int) -> Step { { view in for _ in 0..<times { view.deleteBackward(nil) } } }
        let cases: [(String, Step)] = [
            ("---\ntitle:^ Note\ntags:\n  - one\n---\n- 👨👩👧عربىa\n**[ntmat]**ter\n", { _ in }),
            ("^" + yaml + "- عKore\n- é", { _ in }),
            ("- [ ] Emoji 😀 family pasted👨👩👧 accent é café\n## Kore\nعربى עברית 中文 日本語^\n", type("  ")),
            ("Emoji 😀 family 👨👩👧 accent é café\n- [ ] عربى עברית 中文 日本pasted^\n", type("- [ ] ")),
            ("- > 👨👩👧 accent é café\n- Emoji 😀 famil\n- [ ] عربى עברית 中文 日本語^\n", backspace(3)),
            ("## Meetings\n1. عربى^\n", type("- [ ] ")),
            (yaml + "### عربى^\n", type("  ")),
            ("- [ ] Emoji 😀 family 👨👩👧 ac- item\n      - item2cent é café\n- [ ] عر  本語^\n", backspace(2)),
            ("- Emoji 😀 family 👨👩👧 accent é café\n^- عربى עברית 中文 日本語\n", { _ = $0.onMoveBlock?(true) }),
        ]
        for (marked, step) in cases {
            let view = try await editor(marked), name = marked.debugDescription
            step(view)
            try await LiveWindow.live(0.3)
            let rect = try caret(in: view, name), left = view.textContainerOrigin.x, right = left + (view.textContainer?.size.width ?? 0)
            XCTAssertTrue(rect.minX >= left - 0.5 && rect.minX <= right + 0.5, "\(name): the caret at \(rect.minX), the column \(left)...\(right)")
        }
    }

    /// Where the words are drawn, read from the page's picture.
    func testTheCaretStandsBesideTheWordsOfALineFromRightToLeft() async throws {
        for (marker, words) in [("", "עברית"), ("", "عربى עברית"), ("", String(repeating: "عربى עברית ", count: 14) + "عربى"), ("- ", "عربى עברית"),
                                ("- [ ] ", "عربى"), ("### ", "عربى"), ("> ", "عربى"), ("", "Kore"), ("- ", "Kore")] {
            let line = marker + words, name = line.prefix(30).debugDescription
            let view = try await editor("Tide\n\n" + line + "^"), end = view.selectedRange().location, isFromRight = words != "Kore"
            let stop = try caret(in: view, name + ", the end")
            view.setSelectedRange(NSRange(location: end - (words as NSString).length, length: 0))
            try await LiveWindow.live(0.3)
            let start = try caret(in: view, name + ", the first letter")
            view.setSelectedRange(NSRange(location: end - (line as NSString).length, length: 0))
            try await LiveWindow.live(0.3)
            let before = try caret(in: view, name + ", before the marker")
            view.setSelectedRange(NSRange(location: 0, length: 0))
            try await LiveWindow.live(0.3)
            let first = try ink(of: view, on: start), last = try ink(of: view, on: stop)
            XCTAssertEqual(start.minX, isFromRight ? first.upperBound : first.lowerBound, accuracy: 4, "\(name): the caret before the first letter")
            XCTAssertEqual(stop.minX, isFromRight ? last.lowerBound : last.upperBound, accuracy: 4, "\(name): the caret after the last one")
            XCTAssertEqual(before.minX, start.minX, accuracy: 1, "\(name): the caret before the marker, out of sight")
            guard let mark = marks(in: view).first else { continue }
            XCTAssertTrue(isFromRight ? mark.minX > first.upperBound : mark.maxX < first.lowerBound, "\(name): the mark \(mark) before the words \(first)")
        }
    }

    /// The bullets and boxes on the page, in the view.
    private func marks(in view: MacNoteTextView) -> [CGRect] {
        var marks: [CGRect] = []
        view.textLayoutManager?.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            guard let frame = (fragment as? MacMarkerFragment)?.markerFrame else { return true }
            marks.append(frame.offsetBy(dx: fragment.layoutFragmentFrame.minX + view.textContainerOrigin.x, dy: fragment.layoutFragmentFrame.minY + view.textContainerOrigin.y))
            return true
        }
        return marks
    }

    /// From where to where there is ink on the row of `caret`, a bullet or a
    /// box left out: in the line's words, or `from` a place on.
    private func ink(of view: MacNoteTextView, on caret: NSRect, from first: CGFloat? = nil) throws -> ClosedRange<CGFloat> {
        let page = try XCTUnwrap(view.window?.contentView), picture = try XCTUnwrap(page.bitmapImageRepForCachingDisplay(in: page.bounds))
        page.cacheDisplay(in: page.bounds, to: picture)
        let scale = CGFloat(picture.pixelsWide) / page.bounds.width, boxes = marks(in: view)
        let style = view.textStorage?.attribute(.paragraphStyle, at: (view.string as NSString).length - 1, effectiveRange: nil) as? NSParagraphStyle
        let indent = style?.headIndent ?? 0, left = view.textContainerOrigin.x, right = left + (view.textContainer?.size.width ?? 0)
        func color(_ x: CGFloat, _ y: CGFloat) -> NSColor? {
            let point = view.convert(NSPoint(x: x, y: y), to: page), top = page.isFlipped ? point.y : page.bounds.height - point.y
            return picture.colorAt(x: Int(point.x * scale), y: Int(top * scale))?.usingColorSpace(.sRGB)
        }
        let paper = try XCTUnwrap(color(2, caret.midY))
        let inked = stride(from: first ?? left + indent - 1, to: right - indent + 1, by: 1 / scale).filter { x in
            guard !boxes.contains(where: { $0.minX - 1 <= x && x <= $0.maxX + 1 }) else { return false }
            return stride(from: caret.minY + 1, to: caret.maxY - 1, by: 1).contains { y in
                guard let ink = color(x, y) else { return false }
                // The editor paints no ground of its own: on a clear one, dark
                // words differ from it in their alpha.
                return abs(ink.redComponent - paper.redComponent) + abs(ink.greenComponent - paper.greenComponent) + abs(ink.blueComponent - paper.blueComponent)
                    + abs(ink.alphaComponent - paper.alphaComponent) > 0.6
            }
        }
        return try XCTUnwrap(inked.first, "no ink on the row of \(caret)")...XCTUnwrap(inked.last)
    }
}
