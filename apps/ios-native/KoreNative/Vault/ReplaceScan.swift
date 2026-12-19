import Foundation

/// Literal find-and-replace over one note's raw markdown: core
/// markdown/replace-scan.ts, rule for rule, in UTF-16 offsets so they line
/// up with the TypeScript and with NSString. The offsets go to a writer that
/// overwrites a file, so:
/// - case folding never changes a code point's UTF-16 length (`İ` stays raw
///   and simply does not fold-match `i`);
/// - word edges are read by code point, and `_` is a word character, so
///   "whole word" stops `cat` inside `cat_food` too;
/// - frontmatter, code, link addresses and the note's own title (a rename)
///   are counted but never rewritten.
enum ReplaceScan {
    struct Options: Equatable, Sendable {
        var needle: String
        var matchCase = true
        var wholeWord = true
    }

    enum Skip: String, Sendable { case code, link, frontmatter, title }

    struct Match: Equatable, Sendable {
        let from: Int
        let to: Int
        let skipped: Skip?
    }

    /// Lowercases without resizing any code point, so an offset into the
    /// folded text is an offset into the original.
    static func fold(_ text: String) -> String {
        if text.utf16.allSatisfy({ $0 < 0x80 }) { return text.lowercased() }
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let lower = String(scalar).lowercased()
            if lower.utf16.count == scalar.utf16.count { out.append(contentsOf: lower.unicodeScalars) } else { out.append(scalar) }
        }
        return String(out)
    }

    /// Every occurrence of the needle, each flagged with whether a replace
    /// may rewrite it. Skipped ones are kept: a preview showing fewer matches
    /// than the note visibly has would lie.
    static func matches(in text: String, _ options: Options) -> [Match] {
        guard !options.needle.isEmpty else { return [] }
        let haystack = Array((options.matchCase ? text : fold(text)).utf16)
        let wanted = Array((options.matchCase ? options.needle : fold(options.needle)).utf16)
        let raw = text as NSString
        guard haystack.count == raw.length, wanted.count == (options.needle as NSString).length else { return [] }
        let starts = occurrences(of: wanted, in: haystack)
        guard !starts.isEmpty else { return [] }

        let frontmatter = frontmatterRange(raw)
        let code = fencedCode(raw) + inlineCode(raw)
        let links = linkRanges(raw)
        let title = titleRange(raw, protected: (frontmatter.map { [$0] } ?? []) + code + links)

        var out: [Match] = []
        for from in starts {
            let to = from + wanted.count
            if options.wholeWord, isWord(before: from, in: raw) || isWord(after: to, in: raw) { continue }
            let skip: Skip? = if let frontmatter, frontmatter.contains(from) { .frontmatter }
                else if code.contains(where: { $0.contains(from) }) { .code }
                else if links.contains(where: { $0.contains(from) }) { .link }
                else if let title, title.contains(from) { .title }
                else { nil }
            out.append(Match(from: from, to: to, skipped: skip))
        }
        return out
    }

    /// `text` with each unskipped match replaced, literally (`$1` and
    /// backslashes go in as typed).
    static func applying(_ matches: [Match], to text: String, replacement: String) -> String {
        let live = matches.filter { $0.skipped == nil }.sorted { $0.from < $1.from }
        guard !live.isEmpty else { return text }
        let raw = text as NSString
        var out = "", cursor = 0
        for match in live {
            out += raw.substring(with: NSRange(location: cursor, length: match.from - cursor)) + replacement
            cursor = match.to
        }
        return out + raw.substring(from: cursor)
    }

    // MARK: - Matching

    /// Non-overlapping starts, left to right.
    private static func occurrences(of needle: [UInt16], in haystack: [UInt16]) -> [Int] {
        guard needle.count <= haystack.count, let first = needle.first else { return [] }
        var out: [Int] = [], index = 0
        let last = haystack.count - needle.count
        while index <= last {
            if haystack[index] == first, haystack[index..<(index + needle.count)].elementsEqual(needle) {
                out.append(index)
                index += needle.count
            } else {
                index += 1
            }
        }
        return out
    }

    private static func isWordScalar(_ scalar: Unicode.Scalar?) -> Bool {
        guard let scalar else { return false }
        if scalar == "_" { return true }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark, .enclosingMark, .privateUse: return true
        default: return false
        }
    }

    private static func isWord(before index: Int, in text: NSString) -> Bool {
        guard index > 0 else { return false }
        let unit = text.character(at: index - 1)
        let start = (0xDC00...0xDFFF).contains(unit) && index >= 2 ? index - 2 : index - 1
        return isWordScalar(text.substring(with: NSRange(location: start, length: index - start)).unicodeScalars.first)
    }

    private static func isWord(after index: Int, in text: NSString) -> Bool {
        guard index < text.length else { return false }
        let unit = text.character(at: index)
        let end = (0xD800...0xDBFF).contains(unit) && index + 2 <= text.length ? index + 2 : index + 1
        return isWordScalar(text.substring(with: NSRange(location: index, length: end - index)).unicodeScalars.first)
    }

    // MARK: - Protected ranges

    private static func regex(_ pattern: String, lines: Bool = false) -> NSRegularExpression {
        // The patterns are constants: a typo fails every test at once.
        try! NSRegularExpression(pattern: pattern, options: lines ? [.anchorsMatchLines] : [])
    }

    private static let openFence = regex(#"\A---[ \t]*\r?\n"#)
    private static let closeFence = regex(#"(?:^|\r?\n)---[ \t]*(?:\r?\n|$)"#)
    private static let fenceLine = regex(#"^[ \t]{0,3}(`{3,}|~{3,})([^\n]*)$"#, lines: true)
    private static let tickRun = regex("`+")
    private static let mdLink = regex(#"!?\[[^\]\n]*\]\((?:[^()\s]|\([^()\s]*\))*[^)\n]*\)"#)
    private static let wikiLink = regex(#"\[\[([^\]\n]+)\]\]"#)
    private static let wholeLinks = [
        regex(#"<(?:https?|mailto):[^>\s]+>"#),
        regex(#"\b(?:https?|mailto):\S+"#),
        regex(#"^ {0,3}\[[^\]\n]+\]:[ \t]*\S+"#, lines: true),
    ]
    private static let heading = regex(#"^#[ \t][^\n]*$"#, lines: true)

    private static func all(_ regex: NSRegularExpression, _ text: NSString, from: Int = 0) -> [NSTextCheckingResult] {
        regex.matches(in: text as String, range: NSRange(location: from, length: text.length - from))
    }

    private static func frontmatterRange(_ text: NSString) -> Range<Int>? {
        let start = text.length > 0 && text.character(at: 0) == 0xFEFF ? 1 : 0
        guard let open = openFence.firstMatch(in: text as String, range: NSRange(location: start, length: text.length - start)),
              open.range.location == start else { return nil }
        let afterOpen = start + open.range.length
        // `^` here is the start of the rest, as in the TypeScript.
        let rest = text.substring(from: afterOpen) as NSString
        guard let close = closeFence.firstMatch(in: rest as String, range: NSRange(location: 0, length: rest.length)) else { return nil }
        return 0..<(afterOpen + close.range.location + close.range.length)
    }

    /// Fenced code, pairing on the fence's run length as CommonMark does.
    private static func fencedCode(_ text: NSString) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var open: (from: Int, char: unichar, run: Int)?
        for match in all(fenceLine, text) {
            let fence = text.substring(with: match.range(at: 1)) as NSString
            let rest = match.range(at: 2).location == NSNotFound ? "" : text.substring(with: match.range(at: 2))
            let from = match.range.location
            if let current = open {
                if fence.character(at: 0) == current.char, fence.length >= current.run,
                   rest.trimmingCharacters(in: .whitespaces).isEmpty {
                    ranges.append(current.from..<(from + match.range.length))
                    open = nil
                }
            } else {
                if fence.character(at: 0) == 0x60, rest.contains("`") { continue }
                open = (from, fence.character(at: 0), fence.length)
            }
        }
        if let open { ranges.append(open.from..<text.length) }
        return ranges
    }

    /// Inline code spans, paired by backtick-run length.
    private static func inlineCode(_ text: NSString) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var open: (from: Int, length: Int)?
        for match in all(tickRun, text) {
            let from = match.range.location, length = match.range.length
            if let current = open {
                if length == current.length { ranges.append(current.from..<(from + length)); open = nil }
            } else {
                open = (from, length)
            }
        }
        return ranges
    }

    /// Link addresses only: a label is prose.
    private static func linkRanges(_ text: NSString) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        for match in all(mdLink, text) {
            let whole = text.substring(with: match.range) as NSString
            let open = whole.range(of: "](").location
            ranges.append((match.range.location + open + 2)..<(match.range.location + match.range.length))
        }
        for match in all(wikiLink, text) {
            let inner = text.substring(with: match.range(at: 1)) as NSString
            let pipe = inner.range(of: "|").location
            ranges.append(match.range.location..<(match.range.location + 2 + (pipe == NSNotFound ? inner.length : pipe)))
        }
        for pattern in wholeLinks {
            for match in all(pattern, text) { ranges.append(match.range.location..<(match.range.location + match.range.length)) }
        }
        return ranges
    }

    /// The first top-level heading outside protected ranges: the title.
    private static func titleRange(_ text: NSString, protected: [Range<Int>]) -> Range<Int>? {
        for match in all(heading, text) where !protected.contains(where: { $0.contains(match.range.location) }) {
            return match.range.location..<(match.range.location + match.range.length)
        }
        return nil
    }
}

// MARK: - Over the vault

/// One note in a replace preview.
struct ReplaceHits: Identifiable, Sendable {
    let path: String
    let title: String
    /// The bytes the preview came from: the write is gated on them.
    let source: String
    let matches: [ReplaceScan.Match]
    var id: String { path }
    var live: Int { matches.filter { $0.skipped == nil }.count }
}

struct ReplacePreview: Sendable {
    var notes: [ReplaceHits] = []
    var changeable: Int { notes.filter { $0.live > 0 }.count }
    var liveMatches: Int { notes.reduce(0) { $0 + $1.live } }
    var skippedMatches: Int { notes.reduce(0) { $0 + $1.matches.count - $1.live } }
}

/// What an apply wrote, for Undo.
struct ReplaceLog: Sendable {
    var writes: [(path: String, before: String, after: String)] = []
    var isEmpty: Bool { writes.isEmpty }
}

extension Vault {
    /// Reads every note (not an index shortlist: the index flattens syntax and
    /// cannot see a needle inside it). Never writes.
    func replacePreview(_ options: ReplaceScan.Options) -> ReplacePreview {
        guard !options.needle.isEmpty else { return ReplacePreview() }
        var notes: [ReplaceHits] = []
        for path in replaceablePaths().sorted() {
            guard let text = try? read(path) else { continue }
            let matches = ReplaceScan.matches(in: text, options)
            guard !matches.isEmpty else { continue }
            let title = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            notes.append(ReplaceHits(path: path, title: title, source: text, matches: matches))
        }
        return ReplacePreview(notes: notes)
    }

    /// Rewrites the previewed notes. A note whose bytes moved since the
    /// preview is refused and reported, never rewritten.
    func applyReplace(_ preview: ReplacePreview, replacement: String) -> (log: ReplaceLog, failures: [String]) {
        var log = ReplaceLog(), failures: [String] = []
        for note in preview.notes where note.live > 0 {
            let next = ReplaceScan.applying(note.matches, to: note.source, replacement: replacement)
            do { try rewriteReplaced(note.path, expected: note.source, next: next); log.writes.append((note.path, note.source, next)) }
            catch { failures.append("\(note.title): changed since the preview") }
        }
        return (log, failures)
    }

    /// Puts back what an apply wrote; a note edited since keeps its new text.
    func undoReplace(_ log: ReplaceLog) -> (restored: Int, failures: [String]) {
        var restored = 0, failures: [String] = []
        for write in log.writes {
            do { try rewriteReplaced(write.path, expected: write.after, next: write.before); restored += 1 }
            catch { failures.append("\(write.path): edited since the replace") }
        }
        return (restored, failures)
    }

    /// Every note's vault path, by Kore's one path rule, hidden folders left out.
    private func replaceablePaths() -> [String] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var paths: [String] = []
        for case let url as URL in walker {
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            if VaultPath.isNote(path) { paths.append(path) }
        }
        return paths
    }

    private func rewriteReplaced(_ path: String, expected: String, next: String) throws {
        guard (try? read(path)) == expected else { throw ReplaceError.editedMeanwhile }
        _ = try save(next, to: path, base: expected)
    }
}

/// A replace write refused: the note moved since its preview.
enum ReplaceError: Error {
    case editedMeanwhile
}
