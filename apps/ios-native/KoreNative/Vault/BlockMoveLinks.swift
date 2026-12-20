import Foundation

/// Links to blocks that moved to another note (move-branch.ts): every
/// `[[Source#^id]]` (or `![[…]]`, aliased or not) naming one of `ids` is
/// pointed at the note they went to, and so is a same-note `[[#^id]]` left
/// in the source; inside the moved text a `[[#^id]]` to a line that stayed
/// names the source. The id is matched whole, so moving `^abcd` leaves
/// `[[Source#^abcd2]]` alone; links in code, the fragment, the alias, the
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

    /// How a link in the moved text names the source: bare when its name
    /// means it, else by its path.
    var sourceName: String {
        let path = (source as NSString).deletingPathExtension
        return bareNamesMeanSource ? (path as NSString).lastPathComponent : path
    }

    /// `[[name#^id` up to the alias bar or the closing brackets; the name is
    /// empty for a same-note link.
    private static let link = try! NSRegularExpression(pattern: #"\[\[([^\[\]|#\r\n]*)#\^([A-Za-z0-9-]+)[ \t]*(?=[|\]])"#)

    /// A code span on one line, opened and closed by as many backticks.
    private static let code = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`)[^\r\n]*?(?<!`)\1(?!`)"#)

    /// The note-name replacements `retarget` asks for, last first, so each
    /// can be applied without moving the ones before it. `retarget` gets a
    /// link's note part (empty for `[[#^id]]`) and its lowercased id, and
    /// returns the new note part (empty for a same-note link) or nil.
    private func edits(_ text: String, _ retarget: (String, String) -> String?) -> [(range: NSRange, name: String)] {
        guard text.contains("#^") else { return [] }
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        let code = BlockModel.protectedRanges(ns).fences + Self.code.matches(in: text, range: all).map(\.range)
        return Self.link.matches(in: text, range: all).reversed().compactMap { match in
            guard !code.contains(where: { NSLocationInRange(match.range.location, $0) }) else { return nil }
            let note = ns.substring(with: match.range(at: 1))
            guard let name = retarget(note, ns.substring(with: match.range(at: 2)).lowercased()) else { return nil }
            return (match.range(at: 1), name)
        }
    }

    private func applying(_ edits: [(range: NSRange, name: String)], to text: String) -> String {
        guard !edits.isEmpty else { return text }
        let ns = NSMutableString(string: text)
        for edit in edits { ns.replaceCharacters(in: edit.range, with: edit.name) }
        return ns as String
    }

    private func isSelf(_ note: String) -> Bool { note.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Another note's links: `[[Source#^id]]` follows the block. Its own
    /// `[[#^id]]` are its own lines, never the source's.
    func rewrite(_ text: String) -> String {
        guard !ids.isEmpty else { return text }
        return applying(edits(text) { note, id in ids.contains(id) && names(source: note) ? targetName : nil }, to: text)
    }

    /// The source note once the blocks are out: its links to them, written
    /// `[[#^id]]` or by its own name, now name the target. Edits last first.
    func leaving(_ text: String) -> [(range: NSRange, name: String)] {
        guard !ids.isEmpty else { return [] }
        return edits(text) { note, id in ids.contains(id) && (isSelf(note) || names(source: note)) ? targetName : nil }
    }

    /// The target note before the text lands: its links to the blocks become
    /// same-note ones.
    func receiving(_ target: String) -> String {
        guard !ids.isEmpty else { return target }
        return applying(edits(target) { note, id in ids.contains(id) && names(source: note) ? "" : nil }, to: target)
    }

    /// The moved text as it lands: a same-note link to a line that stayed
    /// names the source; a link to a moved line becomes same-note.
    func landing(_ moved: String) -> String {
        applying(edits(moved) { note, id in
            if isSelf(note) { return ids.contains(id) ? nil : sourceName }
            return ids.contains(id) && names(source: note) ? "" : nil
        }, to: moved)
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
    /// Without an index every bare name counts as its own; a target an index
    /// does not know yet goes by its path, which names no other note.
    /// `waiting` is for every thread but the main one.
    static func moved(_ ids: [String], from source: String, to target: String, in vault: Vault, waiting: Bool = true) -> BlockMoveLinks {
        let stem = { (path: String) in ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
        let targetStem = stem(target)
        let bareTarget = vault.resolve(link: targetStem, waiting: waiting).map { $0 == target } ?? (vault.index == nil)
        return BlockMoveLinks(source: source, targetName: bareTarget ? targetStem : (target as NSString).deletingPathExtension,
                              ids: ids, bareNamesMeanSource: vault.resolve(link: stem(source), waiting: waiting).map { $0 == source } ?? true)
    }
}
