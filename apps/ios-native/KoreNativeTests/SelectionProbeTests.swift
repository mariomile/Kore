import XCTest
import UIKit
import CoreText
@testable import Kore_Native

/// What a text selection looks like next to hidden Markdown: the rects
/// UIKit returns for it, the gaps between its lines, where it starts against
/// the first letter, and a picture of it in light and dark. A probe, not a
/// check: runs only with `KoreSelectionProbe=1`, and writes its pictures to
/// `KoreShotsDir` when that is set.
@MainActor
final class SelectionProbeTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    override func setUpWithError() throws {
        try XCTSkipUnless(env["KoreSelectionProbe"] == "1", "a probe run only")
    }

    private let cases: [(id: String, raw: String, from: String, to: String)] = [
        ("paragraphs", "First paragraph of plain words.\n\nSecond paragraph, a bit longer so that it wraps onto a second line on the phone.\n\nThird.", "paragraph of", "Thi"),
        ("heading-list", "## Plan\nSome words under it.\n- one item\n- two item\n  - nested item\n\nAfter the list.", "Plan", "nested"),
        ("marks", "Words with **bold** and *italic* and a [[Wiki link]] in one line.\nNext line with `code` here.", "bold", "code"),
        ("from-first-letter", "- Guarda questa riga\n- Seconda riga\n\n> A quote line\n> second quote", "Guarda", "second"),
        ("tasks", "- [ ] first task\n- [x] done task\n- [ ] third task", "first", "third"),
    ]

    func testWhatASelectionLooksLike() throws {
        for item in cases {
            for (after, dark) in [(false, false), (true, false), (true, true)] {
                NoteTextView.selectionStartsAtWords = after
                defer { NoteTextView.selectionStartsAtWords = true }
                let ns = item.raw as NSString
                let start = ns.range(of: item.from).location
                let end = NSMaxRange(ns.range(of: item.to))
                let h = EditorHarness(raw: item.raw, selection: NSRange(location: start, length: 0))
                defer { h.tearDown() }
                h.window.overrideUserInterfaceStyle = dark ? .dark : .light
                h.select(NSRange(location: start, length: end - start))
                EditorHarness.spin(0.3)
                h.view.layoutIfNeeded()
                let view = h.view
                if !dark { report("\(item.id)-\(after ? "after" : "before")", view, NSRange(location: start, length: end - start)) }
                shoot("\(item.id)-\(after ? "after" : "before")-\(dark ? "dark" : "light")", h.window)
            }
        }
    }

    private func report(_ id: String, _ view: NoteTextView, _ range: NSRange) {
        guard let a = view.position(from: view.beginningOfDocument, offset: range.location),
              let b = view.position(from: view.beginningOfDocument, offset: NSMaxRange(range)),
              let text = view.textRange(from: a, to: b) else { return }
        let rects = view.selectionRects(for: text).map(\.rect).filter { $0.width > 0.5 && $0.height > 0.5 }.sorted { $0.minY < $1.minY }
        print("[selection-probe] \(id) \(rects.count) rects")
        for (i, r) in rects.enumerated() {
            let gap = i > 0 ? r.minY - rects[i - 1].maxY : 0
            print(String(format: "[selection-probe] %@ rect x %.1f y %.1f w %.1f h %.1f gap-above %.1f", id, r.minX, r.minY, r.width, r.height, gap))
        }
        // Where UIKit draws the two handles (their bars) against the carets
        // at the selection's ends and the ink of the letters beside them.
        let startCaret = view.caretRect(for: a), endCaret = view.caretRect(for: b)
        print(String(format: "[selection-probe] %@ caret start x %.2f w %.2f, end x %.2f w %.2f", id, startCaret.minX, startCaret.width, endCaret.minX, endCaret.width))
        if let display = Self.display(in: view) {
            for handle in display.handleViews {
                let f = handle.convert(handle.bounds, to: view)
                let bars = handle.subviews.map { $0.convert($0.bounds, to: view) }.map { String(format: "(%.2f..%.2f h %.1f)", $0.minX, $0.maxX, $0.height) }.joined(separator: " ")
                print(String(format: "[selection-probe] %@ handle %.2f..%.2f y %.1f h %.1f bars %@", id, f.minX, f.maxX, f.minY, f.height, bars))
            }
        }
        for (label, offset) in [("start", range.location), ("before-end", NSMaxRange(range) - 1), ("after-end", NSMaxRange(range))] where offset < view.textStorage.length {
            if let ink = Self.ink(view, at: offset) {
                print(String(format: "[selection-probe] %@ ink %@ '%@' %.2f..%.2f", id, label, (view.textStorage.string as NSString).substring(with: NSRange(location: offset, length: 1)), ink.minX, ink.maxX))
            }
        }
        // Each line's first drawn letter in the selection, against the rect on that line.
        let storage = view.textStorage.string as NSString
        var at = range.location
        while at < NSMaxRange(range) {
            let line = storage.lineRange(for: NSRange(location: at, length: 0))
            let from = max(at, line.location)
            // The first letter that is drawn (a hidden marker's font is under 1 pt).
            var letter = from
            while letter < min(NSMaxRange(line), NSMaxRange(range)) {
                let font = view.textStorage.attribute(.font, at: letter, effectiveRange: nil) as? UIFont
                let ch = storage.character(at: letter)
                if (font?.pointSize ?? 0) > 1, ch != 32, ch != 9, ch != 10 { break }
                letter += 1
            }
            if letter < NSMaxRange(range), let p = view.position(from: view.beginningOfDocument, offset: letter),
               let q = view.position(from: p, offset: 1), let one = view.textRange(from: p, to: q) {
                let glyph = view.firstRect(for: one)
                let row = rects.first { $0.minY <= glyph.midY && $0.maxY >= glyph.midY }
                print(String(format: "[selection-probe] %@ line@%d first letter x %.1f (%@) rect starts x %.1f, letter y %.1f-%.1f",
                             id, line.location, glyph.minX, storage.substring(with: NSRange(location: letter, length: 1)), row?.minX ?? -1, glyph.minY, glyph.maxY))
            }
            at = NSMaxRange(line)
        }
    }

    private static func display(in view: UIView) -> UITextSelectionDisplayInteraction? {
        func search(_ node: UIView, depth: Int) -> UITextSelectionDisplayInteraction? {
            if let found = node.interactions.lazy.compactMap({ $0 as? UITextSelectionDisplayInteraction }).first { return found }
            guard depth < 3 else { return nil }
            for sub in node.subviews { if let found = search(sub, depth: depth + 1) { return found } }
            return nil
        }
        return search(view, depth: 0)
    }

    /// The drawn ink of the character at `offset`, in the view's coordinates:
    /// its glyph's bounding box set at where TextKit lays the character.
    private static func ink(_ view: NoteTextView, at offset: Int) -> CGRect? {
        guard let p = view.position(from: view.beginningOfDocument, offset: offset),
              let q = view.position(from: p, offset: 1), let one = view.textRange(from: p, to: q),
              let font = view.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont else { return nil }
        let ch = (view.textStorage.string as NSString).substring(with: NSRange(location: offset, length: 1))
        var chars = Array(ch.utf16), glyphs = [CGGlyph](repeating: 0, count: chars.count)
        guard CTFontGetGlyphsForCharacters(font as CTFont, &chars, &glyphs, chars.count) else { return nil }
        let box = CTFontGetBoundingRectsForGlyphs(font as CTFont, .horizontal, glyphs, nil, 1)
        let slot = view.firstRect(for: one)
        let advance = (ch as NSString).size(withAttributes: [.font: font]).width
        // firstRect's end less the advance: where the glyph's origin stands.
        let origin = slot.maxX - advance
        return CGRect(x: origin + box.minX, y: slot.minY, width: box.width, height: slot.height)
    }

    private func shoot(_ name: String, _ window: UIWindow) {
        guard let dir = env["KoreShotsDir"], !dir.isEmpty else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        // The harness's window has no scene, so it is never on screen: drawn
        // by its layers (the text's fragments and the selection are layers too).
        window.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(bounds: CGRect(x: 0, y: 0, width: window.bounds.width, height: 420), format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
}
