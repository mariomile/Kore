import Foundation

/// Writes one link again so that it reaches its note or file at a new place,
/// and leaves the rest of it as the person wrote it: the `#heading`, the
/// words shown, an explicit `.md`, the quotes around a property.
enum LinkRespelling {
    /// A note's name that changed.
    struct Renaming: Equatable {
        let old: String
        /// What the words of a link that repeat the old name become.
        let new: String
        /// What a link by name says now: in a vault that names files after
        /// titles, the file's name (Obsidian knows no other).
        let target: String

        func isOld(_ name: String) -> Bool { TextRules.fold(name) == TextRules.fold(old) }
    }

    /// `[[target|words]]` without its brackets, in its own characters.
    struct Wiki {
        /// The target as written, up to `#` or the bar.
        let name: String
        let fragment: String
        /// The bar as written: `\|` in a table's cell.
        let bar: String
        let words: String?
        /// The `.md` the person wrote.
        let suffix: String

        init(_ inner: String) {
            var target = inner, bar = "", words: String?
            if let at = inner.range(of: "|", options: .literal) {
                target = String(inner[..<at.lowerBound])
                bar = "|"
                words = String(inner[at.upperBound...])
                if target.utf8.last == 92 { (target, bar) = (String(target.unicodeScalars.dropLast()), "\\|") }
            }
            let hash = target.unicodeScalars.firstIndex(of: "#") ?? target.unicodeScalars.endIndex
            let written = TextRules.unescape(TextRules.trim(String(target.unicodeScalars[..<hash])))
            name = TextRules.withoutExtension(written)
            suffix = String(written.unicodeScalars.dropFirst(name.unicodeScalars.count))
            fragment = String(target.unicodeScalars[hash...])
            self.bar = bar
            self.words = words
        }

        func inner(name: String, words: String?) -> String {
            name + suffix + fragment + (words.map { (bar.isEmpty ? "|" : bar) + $0 } ?? "")
        }
    }

    /// The first spelling of a `[[link]]` that `reaches` the note at `path`:
    /// `name`, else the file's name, else its path. Nil when none does.
    /// `isPath` says the link named the file by its path; `addsWords` that a
    /// name that gives way to another may go on showing.
    static func wiki(_ link: Wiki, name: String, to path: String, renaming: Renaming?, isPath: Bool, addsWords: Bool, reaches: (String) -> Bool) -> String? {
        let place = TextRules.withoutExtension(path)
        var spellings = [place, "/" + place]
        if link.suffix.isEmpty { spellings.append(place + ".md") }
        if !isPath { spellings = [name, TextRules.stem(path)] + spellings } else if link.name.unicodeScalars.first == "/" { spellings.removeFirst() }
        guard let next = spellings.first(where: { reaches($0 + link.suffix + link.fragment) }) else { return nil }
        var words = link.words
        if let renaming, let written = words, TextRules.unescape(TextRules.trim(written)) == renaming.old, isWritable(renaming.new) {
            words = renaming.new
        } else if words == nil, addsWords, link.fragment.isEmpty, !isPath, next != name, isWritable(name) {
            words = name
        }
        return link.inner(name: next, words: words)
    }

    private static func isWritable(_ words: String) -> Bool { !words.unicodeScalars.contains { "[]|\\\r\n".unicodeScalars.contains($0) } }

    /// A property's `"[[link]]"` with `inner` in it: the quotes around it
    /// change when the new name has the same ones. Nil when no quotes can
    /// hold it. `quote` is the one right around the link, `line` what is
    /// written before it.
    static func property(_ inner: String, quote: Character?, after line: String) -> String? {
        guard let quote else {
            return ["\"", "'"].contains { inner.contains($0) && line.contains($0) } ? nil : "[[\(inner)]]"
        }
        let holds = [quote, quote == "\"" ? "'" : "\""].first { !inner.contains($0) }
        return holds.map { "\($0)[[\(inner)]]\($0)" }
    }

    // MARK: Markdown links

    /// An `href` that leads from the note at `source` to `path`, spelled as
    /// `old` was: from the vault's top or from beside the note, with or
    /// without `.md`, and as much of it percent-encoded.
    static func href(_ old: String, angled: Bool, from source: String, to path: String, fromTop: Bool) -> String {
        let hash = old.unicodeScalars.firstIndex(of: "#") ?? old.unicodeScalars.endIndex
        let written = String(old.unicodeScalars[..<hash]), fragment = String(old.unicodeScalars[hash...])
        var next: String
        if written.unicodeScalars.first == "/" {
            next = "/" + path
        } else if fromTop {
            next = path
        } else {
            next = relative(path, from: source)
            if written.utf8.starts(with: "./".utf8), !next.utf8.starts(with: "../".utf8) { next = "./" + next }
        }
        let stem = TextRules.withoutExtension(next)
        if VaultPath.isNote(path), TextRules.withoutExtension(written) == written, !TextRules.contains(TextRules.stem(path), ".") { next = stem }
        return encoded(next, angled: angled, accents: written.range(of: "%[89A-Fa-f]", options: .regularExpression) != nil) + fragment
    }

    private static func relative(_ path: String, from source: String) -> String {
        let folder = TextRules.split(source, "/").dropLast(), parts = TextRules.split(path, "/")
        var shared = 0
        while shared < folder.count, shared < parts.count - 1, folder[shared] == parts[shared] { shared += 1 }
        return (Array(repeating: "..", count: folder.count - shared) + parts[shared...]).joined(separator: "/")
    }

    private static func encoded(_ path: String, angled: Bool, accents: Bool) -> String {
        let special = angled ? "%#?<>" : "%#?<> ()\"\\`*[]\t"
        return path.unicodeScalars.map { scalar in
            guard special.unicodeScalars.contains(scalar) || accents && !scalar.isASCII else { return String(scalar) }
            return String(scalar).utf8.map { String(format: "%%%02X", $0) }.joined()
        }.joined()
    }
}
