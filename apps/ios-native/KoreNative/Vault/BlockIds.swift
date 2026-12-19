import Foundation

/// Obsidian block ids, as Kore's core has them (packages/core/src/markdown/
/// block-ids.ts, Plan 33 C3): a `^id` at the end of a line names that line,
/// so `[[Note#^id]]` links to it. A `^id` alone on a line names the block
/// just above it. The marker stays in the file; Kore hides it when it has
/// four or more characters (a shorter `x ^2` reads as prose or math).
/// Also finds the line a link's `#Heading` or `#^id` points at.
enum BlockIds {
    private static let lineId = try! NSRegularExpression(pattern: #"(?:^|[ \t])\^([\da-z-]+)[ \t]*$"#, options: .caseInsensitive)
    private static let hidden = try! NSRegularExpression(pattern: #"(?:^|[ \t])\^[\da-z-]{4,}[ \t]*$"#, options: .caseInsensitive)

    /// Where the hidden `^id` starts in `line` (the one space before `^`, or
    /// 0 when the id stands alone), and whether it stands alone. `line` has
    /// no newline.
    static func hiddenTail(_ line: String) -> (start: Int, idOnly: Bool)? {
        let ns = line as NSString
        guard let m = hidden.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (m.range.location, ns.substring(to: m.range.location).trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// The id a line ends with, if any.
    static func id(of line: String) -> String? {
        let ns = line as NSString
        guard let m = lineId.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// Six lowercase letters or digits: short, and unlikely to repeat in a note.
    static func newId() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<6).map { _ in alphabet.randomElement()! })
    }

    /// A link target's fragment: `Plan#^a1b2` → `^a1b2`, `Plan#Goals` →
    /// `Goals`, `Plan#Goals#Next` → `Next` (Obsidian's nested headings).
    static func fragment(of target: String) -> String? {
        let name = target.split(separator: "|", maxSplits: 1).first.map(String.init) ?? target
        guard let hash = name.firstIndex(of: "#") else { return nil }
        let last = name[name.index(after: hash)...].split(separator: "#").last.map { $0.trimmingCharacters(in: .whitespaces) }
        return last?.isEmpty == false ? last : nil
    }

    /// The offset of the line `fragment` names in `text`: the line ending in
    /// `^id` (for an id alone on its line, the line above), or the heading
    /// whose words match. Nil when the note has no such line.
    static func offset(of fragment: String, in text: String) -> Int? {
        let ns = text as NSString
        var lines: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, range, _, _ in
            lines.append(range)
        }
        if fragment.hasPrefix("^") {
            let wanted = String(fragment.dropFirst()).lowercased()
            guard let index = lines.firstIndex(where: { id(of: ns.substring(with: $0))?.lowercased() == wanted }) else { return nil }
            let line = ns.substring(with: lines[index])
            let alone = line.trimmingCharacters(in: .whitespaces).hasPrefix("^")
            return alone && index > 0 ? lines[index - 1].location : lines[index].location
        }
        let wanted = fragment.lowercased()
        return lines.first { range in
            let line = ns.substring(with: range)
            guard let words = line.range(of: #"^#{1,6} +"#, options: .regularExpression) else { return false }
            return line[words.upperBound...].trimmingCharacters(in: .whitespaces).lowercased() == wanted
        }?.location
    }

    /// The edit that gives `line` (no newline) an id when it has none, and
    /// the id it then ends with.
    static func ensured(_ line: String) -> (append: String?, id: String) {
        if let id = id(of: line) { return (nil, id) }
        let id = newId()
        return (line.hasSuffix(" ") || line.isEmpty ? "^\(id)" : " ^\(id)", id)
    }
}

/// Links to blocks that moved to another note (move-branch.ts): every
/// `[[Source#^id]]` (or `![[…]]`, aliased or not) naming one of `ids` is
/// pointed at the note they went to. The id is matched whole, so moving
/// `^abcd` leaves `[[Source#^abcd2]]` alone; the fragment, the alias, the
/// line endings and everything else in the file stay as written.
struct BlockMoveLinks: Sendable {
    /// The vault path the blocks left (`Projects/Plan.md`).
    let source: String
    /// How the rewritten links name the note the blocks went to.
    let targetName: String
    let ids: Set<String>
    /// Whether a bare `[[Plan#^id]]` means `source`: false when another
    /// note of that name is the one it resolves to, so only links that
    /// spell out the folder are followed.
    let bareNamesMeanSource: Bool

    init(source: String, targetName: String, ids: [String], bareNamesMeanSource: Bool) {
        self.source = source
        self.targetName = targetName
        self.ids = Set(ids.map { $0.lowercased() })
        self.bareNamesMeanSource = bareNamesMeanSource
    }

    /// `[[name#^id` up to the alias bar or the closing brackets.
    private static let link = try! NSRegularExpression(pattern: #"\[\[([^\[\]|#\r\n]+)#\^([A-Za-z0-9-]+)[ \t]*(?=[|\]])"#)

    func rewrite(_ text: String) -> String {
        guard !ids.isEmpty, text.contains("#^") else { return text }
        let ns = NSMutableString(string: text)
        let matches = Self.link.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let id = ns.substring(with: match.range(at: 2)).lowercased()
            guard ids.contains(id), names(source: ns.substring(with: match.range(at: 1))) else { continue }
            ns.replaceCharacters(in: match.range(at: 1), with: targetName)
        }
        return ns as String
    }

    /// Whether a link's note part names `source`: its path, a tail of its
    /// path (`Projects/Plan`), or its bare name when that means it.
    private func names(source name: String) -> Bool {
        func key(_ s: String) -> String {
            let trimmed = s.trimmingCharacters(in: .whitespaces).lowercased()
            return trimmed.hasSuffix(".md") ? String(trimmed.dropLast(3)) : trimmed
        }
        let wanted = key(name), path = key(source)
        guard !wanted.isEmpty else { return false }
        if wanted == path { return true }
        if wanted.contains("/") { return path.hasSuffix("/" + wanted) }
        return bareNamesMeanSource && wanted == ((path as NSString).lastPathComponent)
    }

    /// The links for blocks moved from `source` to `target` in `vault`:
    /// bare names are followed only when they resolve to `source`, and the
    /// target is named bare when its name is its own, else by its path.
    /// Without an index every bare name counts as its own.
    static func moved(_ ids: [String], from source: String, to target: String, in vault: Vault) -> BlockMoveLinks {
        let stem = { (path: String) in ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
        let targetStem = stem(target)
        let bareTarget = vault.resolve(link: targetStem).map { $0 == target } ?? true
        return BlockMoveLinks(source: source, targetName: bareTarget ? targetStem : (target as NSString).deletingPathExtension,
                              ids: ids, bareNamesMeanSource: vault.resolve(link: stem(source)).map { $0 == source } ?? true)
    }
}
