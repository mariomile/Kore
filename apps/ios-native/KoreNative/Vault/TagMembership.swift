import Foundation

/// When a note *is* a #tag rather than only mentions it (core's
/// membershipLineTags and memberTags, migration 0026): the tag sits in its
/// frontmatter `tags:` or in a paragraph made only of `#tag` tokens that
/// opens the body (or follows its leading H1) or closes it. Collections, the
/// Types counts and the tag list read members; a `#tag` in prose is a mention.
enum TagMembership {
    /// Kore's TAG_RE: `#` after the start or a space, a letter, then letters,
    /// digits, `/`, `_` or `-`.
    private static let tagPattern = try! NSRegularExpression(pattern: #"(^|\s)#(\p{L}[\p{L}\p{N}/_-]*)"#)

    static func fold(_ tag: String) -> String { tag.precomposedStringWithCanonicalMapping.lowercased() }

    /// The folded tags of the body's membership lines.
    static func lineTags(_ body: String) -> [String] {
        let blocks = body.split(separator: #/\n[ \t]*\n/#, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var candidates: [String] = []
        if let first = blocks.first {
            let lines = first.components(separatedBy: "\n")
            if let head = lines.first, head.range(of: #"^#\s"#, options: .regularExpression) != nil {
                let rest = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                candidates.append(!rest.isEmpty ? rest : (blocks.count > 1 ? blocks[1] : ""))
            } else {
                candidates.append(first)
            }
        }
        if blocks.count > 1, let last = blocks.last { candidates.append(last) }
        var keys: [String] = []
        for candidate in candidates where !candidate.isEmpty {
            let ns = candidate as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard tagPattern.stringByReplacingMatches(in: candidate, range: range, withTemplate: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            for match in tagPattern.matches(in: candidate, range: range) {
                let key = fold(ns.substring(with: match.range(at: 2)))
                if !keys.contains(key) { keys.append(key) }
            }
        }
        return keys
    }

    /// A note's member tags, folded: frontmatter first, then membership lines.
    static func memberTags(frontmatter: [String], body: String) -> [String] {
        var keys: [String] = []
        for tag in frontmatter.map(fold) + lineTags(body) where !tag.isEmpty && !keys.contains(tag) { keys.append(tag) }
        return keys
    }
}
