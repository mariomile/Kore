import Foundation

/// When a note *is* a #tag rather than only mentions it (core's
/// membershipLineTags and memberTags, migration 0026): the tag sits in its
/// frontmatter `tags:` or in a paragraph made only of `#tag` tokens that
/// opens the body (or follows its leading H1) or closes it. Collections, the
/// Types counts and the tag list read members; a `#tag` in prose is a mention.
enum TagMembership {
    static func fold(_ tag: String) -> String { TextRules.lowercase(tag) }

    /// The folded tags of the body's membership lines.
    static func lineTags(_ body: [UInt16]) -> [String] { lineTagNames(body).map(fold) }

    /// The tags of the body's membership lines as written, each once.
    static func lineTagNames(_ body: String) -> [String] { lineTagNames(Array(body.utf16)) }

    private static func lineTagNames(_ body: [UInt16]) -> [String] {
        let blocks = paragraphs(body)
        var candidates: [ArraySlice<UInt16>] = []
        if let first = blocks.first {
            if first.count > 1, first.first == 35, first[first.startIndex + 1] != 10, Unit.isWhite(Int(first[first.startIndex + 1])) {
                let rest = first.firstIndex(of: 10).map { trim(first[$0...]) } ?? []
                candidates.append(!rest.isEmpty ? rest : (blocks.count > 1 ? blocks[1] : []))
            } else {
                candidates.append(first)
            }
        }
        if blocks.count > 1, let last = blocks.last { candidates.append(last) }
        var names: [String] = []
        var keys: Set<String> = []
        for candidate in candidates where candidate.contains(35) {
            let tags = TextRules.tags(in: candidate)
            var pos = candidate.startIndex
            let gaps = tags.map { tag in
                defer { pos = tag.to }
                return candidate[pos..<tag.from]
            } + [candidate[pos...]]
            guard gaps.allSatisfy({ $0.allSatisfy { Unit.isWhite(Int($0)) } }) else { continue }
            for tag in tags where keys.insert(fold(tag.name)).inserted { names.append(tag.name) }
        }
        return names
    }

    /// The blocks between blank lines, trimmed, none empty.
    private static func paragraphs(_ text: [UInt16]) -> [ArraySlice<UInt16>] {
        var blocks: [ArraySlice<UInt16>] = []
        var start = 0, i = 0
        while i < text.count {
            guard text[i] == 10 else { i += 1; continue }
            var next = i + 1
            while next < text.count, text[next] == 32 || text[next] == 9 { next += 1 }
            if next < text.count, text[next] == 10 {
                blocks.append(trim(text[start..<i]))
                i = next + 1
                start = i
            } else {
                i = next
            }
        }
        blocks.append(trim(text[start...]))
        return blocks.filter { !$0.isEmpty }
    }

    private static func trim(_ text: ArraySlice<UInt16>) -> ArraySlice<UInt16> {
        guard let first = text.firstIndex(where: { !Unit.isWhite(Int($0)) }), let last = text.lastIndex(where: { !Unit.isWhite(Int($0)) }) else { return [] }
        return text[first...last]
    }

    /// A note's member tags, folded: frontmatter first, then membership lines.
    static func memberTags(frontmatter: [String], body: String) -> [String] {
        var keys: [String] = []
        for tag in frontmatter.map(fold) + lineTagNames(body).map(fold) where !tag.isEmpty && !keys.contains(tag) { keys.append(tag) }
        return keys
    }
}
