import Foundation

/// Finds the people (or clients, or places) a text names in full. Notes
/// mostly write a name as plain text, not as a link, so a link is not enough;
/// a first name alone is not either, since two people may share it.
///
/// Letters are compared without case or accents, as full-text search does.
/// The longest name wins (`Ada Ferri Rossi` is not `Ada Ferri`), and a name
/// two notes share belongs to neither: only a link tells them apart.
struct NameFinder {
    struct Word {
        let key: String
        /// Written with a capital.
        let isCapital: Bool
        /// Nothing but a space, a dot, a hyphen or an apostrophe before it.
        let follows: Bool
    }

    /// A step along a name: the words that may come next, and whose name ends here.
    private struct Step {
        var next: [String: Int] = [:]
        var owner: Owner?
    }

    private enum Owner: Equatable { case one(Int), shared }

    private var steps = [Step()]
    private var firsts: [Int: String] = [:]

    /// Teaches a name of `owner`. A single word is no full name and is left out.
    mutating func learn(_ name: String, owner: Int) {
        let words = Self.words(name)
        guard words.count > 1 else { return }
        var at = 0
        for word in words {
            if let next = steps[at].next[word.key] { at = next } else {
                steps.append(Step())
                steps[at].next[word.key] = steps.count - 1
                at = steps.count - 1
            }
        }
        if firsts[owner] == nil { firsts[owner] = words[0].key }
        steps[at].owner = steps[at].owner == nil || steps[at].owner == .one(owner) ? .one(owner) : .shared
    }

    /// The owners named in `words`, each once, in the order they appear.
    func owners(in words: [Word]) -> [Int] {
        var found: [Int] = []
        var i = 0
        while i < words.count {
            var at = 0, j = i, best: (owner: Owner, end: Int)?
            while j < words.count, j == i || words[j].follows, let next = steps[at].next[words[j].key] {
                at = next
                j += 1
                if let owner = steps[at].owner { best = (owner, j) }
            }
            if case .one(let owner)? = best?.owner, !found.contains(owner) { found.append(owner) }
            i = best?.end ?? i + 1
        }
        return found
    }

    /// The first word of the name `owner` goes by first.
    func firstWord(of owner: Int) -> String? { firsts[owner] }

    /// The words of a text, folded.
    static func words(_ text: String) -> [Word] {
        var words: [Word] = []
        var key = String.UnicodeScalarView()
        var isCapital = false, gap = false, joins = true
        func isJoint(_ scalar: Unicode.Scalar) -> Bool {
            TextRules.isWhite(scalar) || [".", "-", "'", "’", "\u{2011}"].contains(scalar)
        }
        func close() {
            guard !key.isEmpty else { return }
            words.append(Word(key: TextRules.lowercase(String(key)), isCapital: isCapital, follows: !words.isEmpty && joins))
            (key, joins) = (String.UnicodeScalarView(), true)
        }
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
            let category = scalar.properties.generalCategory
            if category.isLetter || category.isNumber {
                if key.isEmpty { isCapital = category == .uppercaseLetter || category == .titlecaseLetter }
                key.append(scalar)
                gap = false
            } else if category == .nonspacingMark {
                continue
            } else {
                if !gap { close(); gap = true }
                if !isJoint(scalar) { joins = false }
            }
        }
        close()
        return words
    }
}
