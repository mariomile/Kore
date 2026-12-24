import XCTest
@testable import Kore_Native

/// Writing moves nothing but the words being written, on the real, laid out
/// editor. Every pair of block kinds with none, one or two empty lines
/// between them, and every kind at the end of a note, with the caret on each
/// empty line and at the end of each line of words:
///
/// 1. a letter leaves every other line, and the caret's own row, where they were;
/// 2. that letter deleted gives the page back;
/// 3. the caret leaving an empty line leaves the page as it was.
@MainActor
final class EditorStillnessTests: XCTestCase {
    private struct Case { let text: String; let label: String }

    private static let kinds: [(name: String, text: String)] = [
        ("text", "abc"), ("bullet", "- abc"), ("nested bullet", "- a\n  - b"), ("task", "- [ ] abc"), ("number", "1. abc"),
        ("heading", "## abc"), ("quote", "> abc"), ("callout", "> [!note] T\n> b"), ("code", "```\nx\n```"),
        ("table", "| a | b |\n|---|---|\n| 1 | 2 |"), ("divider", "***"), ("link", "[site](https://example.com)"),
        ("post", "- **Ada** [@ada](https://x.com/ada) [19 Dec 2025](https://x.com/ada/status/2) [[X posts]]\n\n  > words"),
    ]

    private static let cases: [Case] = kinds.flatMap { above in
        (0...3).map { Case(text: above.text + String(repeating: "\n", count: $0), label: "\(above.name), then \($0) newlines") }
            + kinds.flatMap { below in
                (1...3).map { Case(text: above.text + String(repeating: "\n", count: $0) + below.text, label: "\(above.name), \($0 - 1) empty, \(below.name)") }
            }
    }

    /// The top of every line of words but the caret's, and the caret's own middle.
    private struct Page {
        let lines: [(text: String, top: CGFloat)]
        let caret: CGFloat

        /// What moved by more than a point, in words; nil when nothing did.
        func moved(to other: Page) -> String? {
            guard lines.map(\.text) == other.lines.map(\.text) else { return "the other lines changed: \(lines.map(\.text)) became \(other.lines.map(\.text))" }
            for (old, new) in zip(lines, other.lines) where abs(old.top - new.top) > 1 {
                return "\(old.text.debugDescription) went from \(old.top) to \(new.top)"
            }
            return nil
        }
    }

    private func page(_ harness: EditorHarness) throws -> Page {
        let text = harness.text as NSString
        let layout = try XCTUnwrap(harness.view.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        let own = text.lineRange(for: harness.view.selectedRange).location
        var lines: [(String, CGFloat)] = []
        var start = 0
        while start < text.length {
            let line = text.lineRange(for: NSRange(location: start, length: 0))
            defer { start = NSMaxRange(line) }
            guard line.location != own, !BlockGaps.isBlank(text, line),
                  let begin = layout.location(layout.documentRange.location, offsetBy: line.location),
                  let fragment = layout.textLayoutFragment(for: begin) else { continue }
            let first = fragment.textLineFragments.first?.typographicBounds.minY ?? 0
            lines.append((text.substring(with: line).trimmingCharacters(in: .newlines), fragment.layoutFragmentFrame.minY + first))
        }
        return Page(lines: lines, caret: harness.caretRect.midY)
    }

    private enum Place { case words, emptyLine, blockBreak }

    /// The empty lines, the block breaks (which show only while the caret is
    /// on them), and the ends of lines that a letter leaves the block they
    /// are: not a table's, a divider's, a lone link's or code's, and never
    /// inside a saved post, where the caret cannot stand.
    private func carets(in text: NSString) -> [(at: Int, on: Place)] {
        let fences = BlockModel.protectedRanges(text).fences
        var places: [(Int, Place)] = []
        var start = 0
        while start <= text.length {
            let line = text.lineRange(for: NSRange(location: start, length: 0))
            let words = text.substring(with: line).trimmingCharacters(in: .newlines)
            let end = line.location + (words as NSString).length
            let caret = NSRange(location: end, length: 0)
            let changesBlock = ["|", "***", "[", "```"].contains { words.hasPrefix($0) }
            if !changesBlock, !fences.contains(where: { NSLocationInRange(line.location, $0) }),
               PostBlock.snap(caret, previous: caret, in: text, zoom: nil) == caret {
                places.append((end, !BlockGaps.isBlank(text, line) ? .words : BlockGaps.isBreak(line, in: text) ? .blockBreak : .emptyLine))
            }
            guard line.length > 0, NSMaxRange(line) > start else { break }
            start = NSMaxRange(line)
            if start == text.length, text.character(at: start - 1) != 10 { break }
        }
        return places
    }

    /// `text` in the same editor: what was typed is saved first, so no late save meets it.
    private func open(_ text: String, in harness: EditorHarness) throws {
        harness.save()
        try text.write(to: harness.root.appendingPathComponent(harness.path), atomically: true, encoding: .utf8)
        harness.reopen()
    }

    func testWritingMovesNothingElse() throws {
        let harness = EditorHarness("")
        defer { harness.tearDown() }
        var tried = 0
        var broken: [String: [String]] = [:]
        for note in Self.cases {
            for (at, place) in carets(in: note.text as NSString) {
                if harness.text != note.text { try open(note.text, in: harness) }
                guard harness.text == note.text else { XCTFail("could not open \(note.text.debugDescription)"); return }
                harness.caret(at)
                tried += 1
                let story = "\(note.label): \(harness.marked.debugDescription)"
                let before = try page(harness)
                harness.type("x")
                let typed = try page(harness)
                if let moved = before.moved(to: typed) { broken["a letter moves nothing", default: []].append("\(story) \(moved)") }
                if abs(before.caret - typed.caret) > 4 { broken["a letter keeps the caret's row", default: []].append("\(story) caret from \(before.caret) to \(typed.caret)") }
                harness.backspace()
                let back = try page(harness)
                if let moved = before.moved(to: back) { broken["a deleted letter gives the page back", default: []].append("\(story) \(moved)") }
                if abs(before.caret - back.caret) > 4 { broken["a deleted letter gives the caret back", default: []].append("\(story) caret from \(before.caret) to \(back.caret)") }
                if place == .emptyLine, let last = before.lines.last {
                    // Off the empty line, to the end of the first line of words that can hold the caret.
                    if harness.text != note.text { try open(note.text, in: harness) }
                    harness.caret(at)
                    let resting = try page(harness)
                    if let away = carets(in: note.text as NSString).first(where: { $0.on == .words })?.at {
                        harness.caret(away)
                        let left = try page(harness)
                        if let old = resting.lines.last, let new = left.lines.last, old.text == new.text, old.text == last.text, abs(old.top - new.top) > 1 {
                            broken["the caret leaving moves nothing", default: []].append("\(story) \(old.text.debugDescription) went from \(old.top) to \(new.top)")
                        }
                    }
                }
            }
        }
        print("stillness: \(tried) places tried")
        for (rule, all) in broken.sorted(by: { $0.key < $1.key }) {
            XCTFail("\(rule): broken in \(all.count) of \(tried) places\n" + all.prefix(40).joined(separator: "\n"))
        }
    }
}
