import XCTest
@testable import Kore_Native

/// An open note as the stillness rules use it: each app hands over its own editor.
@MainActor
protocol StillEditor {
    var text: String { get }
    /// `text` opened in place of the note shown.
    func open(_ text: String) throws
    func caret(_ at: Int)
    func letter()
    func backspace()
    func page() throws -> EditorStillness.Page
}

/// Writing moves nothing but the words being written, on the real, laid out
/// editor. Every pair of block kinds with none, one or two empty lines
/// between them, and every kind at the end of a note, with the caret on each
/// empty line and at the end of each line of words:
///
/// 1. a letter leaves every other line, and the caret's own row, where they were;
/// 2. that letter deleted gives the page back;
/// 3. the caret leaving an empty line leaves the page as it was; the break
///    under a block is not one, it opens for the caret alone.
@MainActor
enum EditorStillness {
    struct Case { let text: String; let label: String }

    static let kinds: [(name: String, text: String)] = [
        ("text", "abc"), ("bullet", "- abc"), ("nested bullet", "- a\n  - b"), ("task", "- [ ] abc"), ("number", "1. abc"),
        ("heading", "## abc"), ("quote", "> abc"), ("callout", "> [!note] T\n> b"), ("code", "```\nx\n```"),
        ("table", "| a | b |\n|---|---|\n| 1 | 2 |"), ("divider", "***"), ("link", "[site](https://example.com)"),
        ("post", "- **Ada** [@ada](https://x.com/ada) [19 Dec 2025](https://x.com/ada/status/2) [[X posts]]\n\n  > words"),
    ]

    static let cases: [Case] = kinds.flatMap { above in
        (0...3).map { Case(text: above.text + String(repeating: "\n", count: $0), label: "\(above.name), then \($0) newlines") }
            + kinds.flatMap { below in
                (1...3).map { Case(text: above.text + String(repeating: "\n", count: $0) + below.text, label: "\(above.name), \($0 - 1) empty, \(below.name)") }
            }
    }

    /// The top of every line of words but the caret's, and the caret's own middle,
    /// nil when the editor has none to draw.
    struct Page {
        let lines: [(start: Int, text: String, top: CGFloat)]
        let caret: CGFloat?

        /// What moved by more than a point, in words; nil when nothing did.
        func moved(to other: Page) -> String? {
            guard lines.map(\.text) == other.lines.map(\.text) else { return "the other lines changed: \(lines.map(\.text)) became \(other.lines.map(\.text))" }
            for (old, new) in zip(lines, other.lines) where abs(old.top - new.top) > 1 {
                return "\(old.text.debugDescription) went from \(old.top) to \(new.top)"
            }
            return nil
        }
    }

    /// The empty lines, and the ends of lines that a letter leaves the block
    /// they are: not a table's, a divider's, a lone link's or code's, and
    /// never inside a saved post, where the caret cannot stand.
    static func carets(in text: NSString) -> [(at: Int, empty: Bool, isBreak: Bool)] {
        let fences = BlockModel.protectedRanges(text).fences
        var places: [(Int, Bool, Bool)] = []
        var start = 0
        while start <= text.length {
            let line = text.lineRange(for: NSRange(location: start, length: 0))
            let words = text.substring(with: line).trimmingCharacters(in: .newlines)
            let end = line.location + (words as NSString).length
            let caret = NSRange(location: end, length: 0)
            let changesBlock = ["|", "***", "[", "```"].contains { words.hasPrefix($0) }
            if !changesBlock, !fences.contains(where: { NSLocationInRange(line.location, $0) }),
               PostBlock.snap(caret, previous: caret, in: text, zoom: nil) == caret {
                let empty = BlockGaps.isBlank(text, line)
                places.append((end, empty, empty && BlockGaps.isBreak(line, in: text)))
            }
            guard line.length > 0, NSMaxRange(line) > start else { break }
            start = NSMaxRange(line)
            if start == text.length, text.character(at: start - 1) != 10 { break }
        }
        return places
    }

    /// How far a caret may be from where it was and still stand on its row.
    private static let near: CGFloat = 4

    static func check(_ editor: some StillEditor) throws {
        var tried = 0, late = 0
        /// The page once a key is done, its lines as they stand at once. The
        /// system may say where the caret is a turn after the key: one off its
        /// row has two frames to come back, and one that stays off is a fault.
        func page(after before: Page) throws -> Page {
            let now = try editor.page()
            func isOff(_ page: Page) -> Bool {
                guard let old = before.caret, let new = page.caret else { return true }
                return abs(old - new) > near
            }
            guard isOff(now) else { return now }
            var caret = now
            let end = Date().addingTimeInterval(0.03)
            while isOff(caret), Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.004))
                caret = try editor.page()
            }
            if !isOff(caret) { late += 1 }
            return Page(lines: now.lines, caret: caret.caret)
        }
        var broken: [String: [String]] = [:]
        func hold(_ rule: String, _ place: String, _ before: Page, _ after: Page, caretToo: Bool = true) {
            if let moved = before.moved(to: after) { broken[rule, default: []].append("\(place) \(moved)") }
            guard caretToo else { return }
            guard let old = before.caret, let new = after.caret else {
                broken[rule, default: []].append("\(place) no caret \(before.caret == nil ? "before" : "after")")
                return
            }
            if abs(old - new) > near { broken[rule, default: []].append("\(place) caret from \(old) to \(new)") }
        }
        for note in cases {
            let places = carets(in: note.text as NSString)
            for (at, empty, isBreak) in places {
                if editor.text != note.text { try editor.open(note.text) }
                guard editor.text == note.text else { XCTFail("could not open \(note.text.debugDescription)"); return }
                editor.caret(at)
                tried += 1
                let marked = NSMutableString(string: note.text)
                marked.insert("|", at: at)
                let place = "\(note.label): \((marked as String).debugDescription)"
                let before = try editor.page()
                editor.letter()
                hold("a letter moves nothing", place, before, try page(after: before))
                editor.backspace()
                hold("a deleted letter gives the page back", place, before, try page(after: before))
                guard empty, !isBreak, let away = places.first(where: { !$0.empty })?.at else { continue }
                if editor.text != note.text { try editor.open(note.text) }
                editor.caret(at)
                let resting = try editor.page()
                editor.caret(away)
                // The line the caret goes to is no longer among the others: compare the rest.
                let left = try editor.page(), kept = Set(left.lines.map(\.start))
                let still = Page(lines: resting.lines.filter { kept.contains($0.start) }, caret: nil)
                hold("the caret leaving moves nothing", place, still, left, caretToo: false)
            }
        }
        print("stillness: \(tried) places tried, the caret a turn late in \(late)")
        for (rule, all) in broken.sorted(by: { $0.key < $1.key }) {
            // The log holds every one, the failure the first few.
            for line in all { print("stillness, \(rule): \(line)") }
            XCTFail("\(rule): broken \(all.count) times in \(tried) places: " + all.prefix(40).joined(separator: " · "))
        }
    }
}
