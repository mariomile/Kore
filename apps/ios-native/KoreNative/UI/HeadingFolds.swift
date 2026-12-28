import Foundation

/// Folding a heading, as Tauri's heading-fold plugin: its section (down to
/// the next heading at its level or above) folds away behind a chevron at
/// the end of the heading line. A bullet with lines under it folds the same
/// way (Tauri's collapsed item): its children go, the bullet stays. Its fold
/// is in the file, as Tauri and the Mac write it: a `+ ` marker. Only the drawing changes, never the file.
/// A fold is remembered by the heading's key (level, words and how many
/// identical headings come before it), so it survives edits elsewhere,
/// reloads and syncs; renaming a folded heading unfolds it.
enum HeadingFolds {
    typealias Section = FoldSection

    /// The title line's chevron: it folds the note's properties, not its text.
    static let properties = "properties"

    /// Every heading's section, fences skipped. The note's `title` line (a
    /// leading `# `, after any frontmatter) has none: folding the whole note
    /// away under its own name helps nobody.
    static func sections(_ text: NSString, title: NSRange? = nil, scan: NoteScan? = nil,
                         protected: (frontmatter: NSRange?, fences: [NSRange])? = nil) -> [Section] {
        let scan = scan ?? NoteScan(text)
        var heads: [(line: NSRange, level: Int, key: String)] = []
        var seen: [String: Int] = [:]
        var fenced = false
        for line in scan.lines {
            let raw = text.substring(with: line).trimmingCharacters(in: .newlines)
            if raw.hasPrefix("```") { fenced.toggle(); continue }
            guard !fenced, let level = BlockModel.headingLevel(raw) else { continue }
            if level == 1, line.location == 0 || line.location == title?.location { continue }
            let words = raw.dropFirst(level).trimmingCharacters(in: .whitespaces)
            let base = "\(level):\(words)"
            let n = seen[base, default: 0]
            seen[base] = n + 1
            heads.append((line, level, "\(base):\(n)"))
        }
        let headings = heads.enumerated().map { i, head in
            let start = NSMaxRange(head.line)
            let end = heads[(i + 1)...].first { $0.level <= head.level }?.line.location ?? text.length
            return Section(line: head.line, body: NSRange(location: start, length: max(0, end - start)), key: head.key)
        }
        return headings + callouts(text, scan: scan) + items(text, scan: scan, protected: protected)
    }

    /// Bullets with children: folded when written `+ ` (never in `folded`,
    /// which is the headings'). Keyed by their words, counted like headings.
    private static func items(_ text: NSString, scan: NoteScan, protected: (frontmatter: NSRange?, fences: [NSRange])?) -> [Section] {
        guard scan.hasListItem else { return [] }
        var seen: [String: Int] = [:]
        return BlockModel.parentItems(in: text, skipping: protected).compactMap { item in
            let raw = text.substring(with: item.line)
            guard BlockModel.isBullet(raw) else { return nil }
            let words = raw.replacingOccurrences(of: BlockModel.listPattern, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let base = "\(listKey)\(words)"
            let n = seen[base, default: 0]
            seen[base] = n + 1
            return Section(line: item.line, body: item.children, key: "\(base):\(n)", startsFolded: BlockModel.isFoldedBullet(raw))
        }
    }

    /// The start of a bullet's key: its fold is its marker, not a memory.
    static let listKey = "list:"

    /// Callouts with a fold sign, fences skipped.
    private static func callouts(_ text: NSString, scan: NoteScan) -> [Section] {
        guard scan.hasCallout else { return [] }
        var fenced = false
        let heads = scan.lines.filter { line in
            let raw = text.substring(with: line)
            if raw.hasPrefix("```") { fenced.toggle(); return false }
            return !fenced && raw.contains("[!")
        }
        return FoldSection.callouts(in: text, heads: heads)
    }
}

/// On a heading's paragraph: its chevron, and whether its section is folded.
final class FoldMark: NSObject {
    let key: String
    let folded: Bool
    init(key: String, folded: Bool) {
        self.key = key
        self.folded = folded
    }
}
