import Foundation

/// Telling that the note gone from one path is the one now at another
/// (packages/core/src/cloud/same-note.ts, the Worker's rule too). A sync sees
/// two files, one gone and one new, and only their text ties them. What
/// follows can't be undone (a private note takes the history of its earlier
/// paths along), so when in doubt they are two notes.
enum SameNote {
    /// Letters and digits a line needs to say something of its own: shorter ones are in many notes.
    private static let lineLetters = 6
    /// Letters and digits two notes need to have in common, unless they are equal.
    private static let sharedLetters = 10
    /// A note with fewer has too little text for an edit to leave enough of it.
    private static let littleLetters = 40
    /// How much of a longer note has to be left after an edit.
    private static let shareLeft = 0.6

    /// Text compared as JavaScript does, letter by letter as written: for
    /// Swift the two spellings of an accent are equal, and Kore Cloud would
    /// see another note where this device sees the same one.
    struct Exact: Hashable {
        private let bytes: Data
        init(_ text: String) { bytes = Data(text.utf8) }
    }

    /// What JavaScript's `trim` takes off.
    private static let space = CharacterSet(charactersIn: "\t\n\u{0B}\u{0C}\r \u{A0}\u{1680}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")
        .union(CharacterSet(charactersIn: "\u{2000}"..."\u{200A}"))

    /// A note's text ready to be compared, without its properties.
    struct Text {
        let source: String
        let body: Exact
        /// The lines that say something, each with its letters and digits counted.
        let lines: [Exact: Int]
        /// All of them counted.
        let letters: Int
        /// Whether it has a line of any length that is no part of a template.
        let hasContent: Bool

        init(_ source: String) {
            self.source = source
            let body = NoteText.splitFrontmatter(source).1.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: SameNote.space)
            self.body = Exact(body)
            var lines: [Exact: Int] = [:]
            var hasContent = false
            for line in NoteMerge.lines(body) {
                let words = SameNote.words(line), count = SameNote.letters(words)
                // Headings, labels such as `Attendees:` and questions come with a template.
                if count == 0 || words.hasSuffix(":") || words.hasSuffix("?") || SameNote.isHeading(words) { continue }
                hasContent = true
                if count >= SameNote.lineLetters { lines[Exact(words)] = count }
            }
            self.lines = lines
            self.hasContent = hasContent
            letters = lines.values.reduce(0, +)
        }
    }

    /// A note at its path.
    typealias Placed = (path: String, source: String)

    /// Whether the note with the text `now` is the one that had the text `gone`, renamed and maybe edited.
    static func isSame(_ now: Text, as gone: Text) -> Bool {
        (gone.hasContent && now.body == gone.body) || lettersKept(now, gone) > 0
    }

    /// The notes in `gone` that are now in `made`, in the order of `gone`:
    /// first those with the same text, then those edited on the way, each with
    /// the one that kept most of it.
    static func pair(gone: [Placed], made: [Placed]) -> [(from: String, to: String)] {
        guard !gone.isEmpty, !made.isEmpty else { return [] }
        var target: [String: String] = [:]
        var taken = Set<String>()
        func pairEqual(_ from: [(path: String, key: Exact)], _ into: [(path: String, key: Exact)]) {
            var byKey: [Exact: [String]] = [:]
            for note in into.reversed() { byKey[note.key, default: []].append(note.path) }
            for note in from {
                guard let path = byKey[note.key]?.popLast() else { continue }
                target[note.path] = path
                taken.insert(path)
            }
        }
        // A note with nothing of its own is known by its file name and text together.
        let nameAndText = { (note: Placed) in (path: note.path, key: Exact((note.path as NSString).lastPathComponent + "\0" + note.source)) }
        pairEqual(gone.map(nameAndText), made.map(nameAndText))
        let edited = gone.filter { target[$0.path] == nil }.map { (path: $0.path, text: Text($0.source)) }.filter(\.text.hasContent)
        if !edited.isEmpty {
            let candidates = made.filter { !taken.contains($0.path) }.map { (path: $0.path, text: Text($0.source)) }
            pairEqual(edited.map { ($0.path, $0.text.body) }, candidates.map { ($0.path, $0.text.body) })
            for note in edited where target[note.path] == nil {
                var best: String?
                var most = 0
                for candidate in candidates where !taken.contains(candidate.path) {
                    let kept = lettersKept(candidate.text, note.text)
                    if kept > most { (best, most) = (candidate.path, kept) }
                }
                guard let best else { continue }
                target[note.path] = best
                taken.insert(best)
            }
        }
        return gone.compactMap { note in target[note.path].map { (note.path, $0) } }
    }

    /// How many letters and digits of `gone` are in `now` when both are one note, or 0 when they are two.
    private static func lettersKept(_ now: Text, _ gone: Text) -> Int {
        let kept = gone.lines.reduce(0) { now.lines[$1.key] == nil ? $0 : $0 + $1.value }
        let needed = gone.letters < littleLetters ? Double(gone.letters) : Double(gone.letters) * shareLeft
        // One that merely quotes the other holds more text of its own.
        return kept >= sharedLetters && Double(kept) >= needed && kept * 2 >= now.letters ? kept : 0
    }

    private static func letters(_ line: String) -> Int {
        line.unicodeScalars.reduce(0) { count, scalar in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber, .letterNumber, .otherNumber: count + 1
            default: count
            }
        }
    }

    /// A list's marks are no words, so a task is the same once it is done.
    private static let marks = try! NSRegularExpression(pattern: #"^[\s>]*(?:(?:[-*+]|[0-9]+[.)])\s+(?:\[.\](?=\s|$))?)?"#)
    /// A link's folder changes when the folder is renamed.
    private static let linkFolder = try! NSRegularExpression(pattern: #"\[\[[^\]|]*/"#)
    private static let heading = try! NSRegularExpression(pattern: #"^#{1,6}\s"#)

    private static func words(_ line: String) -> String {
        var words = replace(marks, in: line, with: "")
        if words.contains("[[") { words = replace(linkFolder, in: words, with: "[[") }
        return words.trimmingCharacters(in: space)
    }

    private static func isHeading(_ words: String) -> Bool {
        words.hasPrefix("#") && heading.firstMatch(in: words, range: NSRange(location: 0, length: words.utf16.count)) != nil
    }

    private static func replace(_ pattern: NSRegularExpression, in line: String, with text: String) -> String {
        pattern.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: line.utf16.count), withTemplate: text)
    }
}
