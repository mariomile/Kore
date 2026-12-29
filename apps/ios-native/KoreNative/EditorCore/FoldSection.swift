import Foundation

/// Lines that fold away under the one above them, for iPhone and Mac. Folding
/// only changes the drawing, never the file.
struct FoldSection: Equatable {
    /// The line that stays in sight.
    var line: NSRange
    /// The lines under it, which fold away.
    var body: NSRange
    /// What a fold is remembered by: its words, counted among equal ones above
    /// it, or a page's id.
    let key: String
    /// A `> [!kind]-` callout and a page: folded until a press opens it.
    var startsFolded = false

    var whole: NSRange { NSUnionRange(line, body) }

    /// Folded now: a remembered press flips how it starts.
    func isFolded(_ toggled: Set<String>) -> Bool { toggled.contains(key) != startsFolded }

    /// Folds it, or opens it, in what is remembered.
    func fold(_ shut: Bool, in toggled: inout Set<String>) {
        if isFolded(toggled) != shut { toggled.formSymmetricDifference([key]) }
    }

    /// The callouts with a fold sign after their kind (`> [!note]-` starts
    /// folded, `> [!note]+` open, as in Obsidian and Tauri) whose first line
    /// is one of `lines`, in text order and without the lines of code.
    static func callouts(in text: NSString, heads lines: some Sequence<NSRange>) -> [FoldSection] {
        var folds: [FoldSection] = []
        var seen: [String: Int] = [:]
        var end = 0
        for line in lines where line.location >= end {
            let raw = text.substring(with: line).trimmingCharacters(in: .newlines) as NSString
            guard let m = EditorSyntax.calloutHead.firstMatch(in: raw as String, range: NSRange(location: 0, length: raw.length)),
                  m.range(at: 2).length == 1,
                  let callout = EditorSyntax.callout(text, line), callout.first else { continue }
            end = NSMaxRange(callout.block)
            let name = "callout:\(raw.substring(with: m.range(at: 1)).lowercased()):\(raw.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces))"
            let count = seen[name, default: 0]
            seen[name] = count + 1
            let start = NSMaxRange(line)
            folds.append(FoldSection(line: line, body: NSRange(location: start, length: max(0, end - start)),
                                     key: "\(name):\(count)", startsFolded: raw.substring(with: m.range(at: 2)) == "-"))
        }
        return folds
    }
}

extension NSRange {
    /// The caret at `offset` stands in this folded body or fence: at the
    /// note's end too, after the last line's words, where what is typed would
    /// not show.
    func holds(caret offset: Int, in text: NSString) -> Bool {
        NSLocationInRange(offset, self)
            || offset == NSMaxRange(self) && offset == text.length && length > 0 && text.character(at: offset - 1) != 10
    }
}

/// What a page draws of its folds: a chevron on each section's line, and the
/// bodies put away.
struct DrawnFolds {
    var sections: [FoldSection] = []
    var hidden: [NSRange] = []

    /// Whether an edit changed more of them than it moved: lines that hide or
    /// show, or a chevron outside `styled` (the lines styled with the edit)
    /// that came, went or folds by another key. `edited` is the edit's range
    /// in the new text, `delta` what it added.
    func changed(to now: DrawnFolds, by edited: NSRange, delta: Int, outside styled: NSRange) -> Bool {
        let replacedEnd = NSMaxRange(edited) - delta
        func moved(_ offset: Int) -> Int {
            if offset <= edited.location { return offset }
            return offset < replacedEnd ? edited.location : offset + delta
        }
        let stillHidden = hidden.elementsEqual(now.hidden) { old, new in
            moved(old.location) == new.location && moved(NSMaxRange(old)) == NSMaxRange(new)
        }
        guard stillHidden else { return true }
        let before = sections.lazy.map { (line: moved($0.line.location), key: $0.key) }.filter { !NSLocationInRange($0.line, styled) }
        let after = now.sections.lazy.map { (line: $0.line.location, key: $0.key) }.filter { !NSLocationInRange($0.line, styled) }
        return !before.elementsEqual(after, by: ==)
    }
}

/// The folds a person turned in each note, as last left (by the fold's key).
enum FoldMemory {
    private static let storageKey = "kore.headingFolds"

    static func read(_ path: String) -> Set<String> {
        let all = UserDefaults.standard.dictionary(forKey: storageKey) as? [String: [String]] ?? [:]
        return Set(all[path] ?? [])
    }

    static func write(_ folded: Set<String>, for path: String) {
        var all = UserDefaults.standard.dictionary(forKey: storageKey) as? [String: [String]] ?? [:]
        all[path] = folded.isEmpty ? nil : folded.sorted()
        UserDefaults.standard.set(all, forKey: storageKey)
    }
}
