import UIKit

/// Folding a heading, as Tauri's heading-fold plugin: its section (down to
/// the next heading at its level or above) folds away behind a chevron at
/// the end of the heading line. A bullet with lines under it folds the same
/// way (Tauri's collapsed item): its children go, the bullet stays. Its fold
/// is in the file, as Tauri and the Mac write it: a `+ ` marker. Only the drawing changes, never the file.
/// A fold is remembered by the heading's key (level, words and how many
/// identical headings come before it), so it survives edits elsewhere,
/// reloads and syncs; renaming a folded heading unfolds it.
enum HeadingFolds {
    struct Section: Equatable {
        /// The heading's line.
        let line: NSRange
        /// The lines under it, up to the next heading at its level or above.
        let body: NSRange
        let key: String
        /// A `> [!kind]-` callout: folded until a tap opens it.
        var startsFolded = false

        /// Folded now: a remembered tap flips how it starts.
        func isFolded(_ toggled: Set<String>) -> Bool { toggled.contains(key) != startsFolded }
    }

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
            guard !fenced, let level = level(raw) else { continue }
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

    /// Callouts with a fold marker: the head line, the rest of the callout
    /// as the body. Keyed by kind and title, counted like headings.
    private static func callouts(_ text: NSString, scan: NoteScan) -> [Section] {
        guard scan.hasCallout else { return [] }
        var out: [Section] = []
        var seen: [String: Int] = [:]
        var fenced = false
        var location = 0
        for line in scan.lines where line.location >= location {
            let raw = text.substring(with: line).trimmingCharacters(in: .newlines)
            if raw.hasPrefix("```") { fenced.toggle(); continue }
            guard !fenced, raw.contains("[!"),
                  let m = EditorSyntax.calloutHead.firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)),
                  m.range(at: 2).length == 1,
                  let callout = EditorSyntax.callout(text, line), callout.first else { continue }
            let marker = (raw as NSString).substring(with: m.range(at: 2))
            let base = "callout:" + (raw as NSString).substring(with: m.range(at: 1)).lowercased() + ":" + (raw as NSString).substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
            let n = seen[base, default: 0]
            seen[base] = n + 1
            let start = NSMaxRange(line)
            out.append(Section(line: line, body: NSRange(location: start, length: max(0, NSMaxRange(callout.block) - start)), key: "\(base):\(n)", startsFolded: marker == "-"))
            location = NSMaxRange(callout.block)
        }
        return out
    }

    private static func level(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    // MARK: Memory

    private static let storageKey = "kore.headingFolds"

    /// The keys folded in `path`, as last left.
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

/// On a heading's paragraph: its chevron, and whether its section is folded.
final class FoldMark: NSObject {
    let key: String
    let folded: Bool
    init(key: String, folded: Bool) {
        self.key = key
        self.folded = folded
    }
}

/// An X post's byline as X and Tauri draw it: the round face, the name in
/// ink over the @handle, the day and an "X posts" pill on the right. Read
/// from the line Kore writes:
/// `- ![|40](assets/x-avatar-me.jpg) **Name** [@me](…) [8 Dec 2026](…) [[X posts]]`.
final class XByline: NSObject {
    let avatar: String?
    let name: String
    let handle: String
    let date: String?
    let pill: String?
    /// The post's words are open: Done stands where the day and the pill are.
    var isEditing = false

    static let height: CGFloat = 48
    private static let face: CGFloat = 40
    private static let pattern = try! NSRegularExpression(pattern:
        #"^\s*(?:[-*+]\s+)?(?:!\[[^\]]*\]\((?:<([^>]+)>|([^)\s]+))\)\s*)?\*\*(.+?)\*\*\s*\[(@[^\]]+)\]\([^)]*\)\s*(?:\[([^\]]+)\]\([^)]*\))?\s*(?:\[\[([^\]|]+)(?:\|([^\]]+))?\]\])?"#)

    init?(_ line: String) {
        let ns = line as NSString
        guard let m = Self.pattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        // A path with spaces is written in angle brackets, as Markdown allows.
        avatar = group(1) ?? group(2)
        name = group(3) ?? ""
        handle = group(4) ?? ""
        date = group(5)
        pill = group(7) ?? group(6)
    }

    func draw(in rect: CGRect, images: EditorImages?, traits: UITraitCollection) {
        let ink = { (c: UIColor) in c.resolvedColor(with: traits) }
        var x = rect.minX
        // The face, or the author's initials until (or unless) its picture is on disk.
        let face = CGRect(x: x, y: rect.midY - Self.face / 2, width: Self.face, height: Self.face)
        let disc = UIBezierPath(ovalIn: face)
        if let avatar, images?.size(avatar) != nil, let image = images?.image(avatar, filling: CGSize(width: Self.face, height: Self.face)) {
            UIGraphicsGetCurrentContext()?.saveGState()
            disc.addClip()
            let scale = max(face.width / image.size.width, face.height / image.size.height)
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: face.midX - drawn.width / 2, y: face.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
            UIGraphicsGetCurrentContext()?.restoreGState()
        } else {
            Initials.drawDisc(Initials.of(name.isEmpty ? String(handle.dropFirst()) : name), in: face, traits: traits)
        }
        x = face.maxX + Tokens.space3

        // Tauri's right column: the day over the pill (accent ink one step
        // above the card), each right-aligned; the name stops short of the wider.
        var right = rect.maxX
        let dateLabel = date.map { NSAttributedString(string: $0, attributes: [.font: Tokens.inter(13), .foregroundColor: ink(Tokens.textMuted)]) }
        let pillLabel = pill.map { NSAttributedString(string: $0, attributes: [.font: Tokens.inter(12, .medium), .foregroundColor: ink(Tokens.accent)]) }
        let dateSize = dateLabel?.size() ?? .zero
        let pillSize = pillLabel.map { CGSize(width: $0.size().width + 2 * Tokens.space2, height: 20) } ?? .zero
        let column = max(dateSize.width, pillSize.width)
        if isEditing {
            right -= PostWords.doneWidth + Tokens.space2
        } else if column > 0, right - column > x + 60 {
            let gap: CGFloat = dateLabel != nil && pillLabel != nil ? 2 : 0
            var y = rect.midY - (dateSize.height + gap + pillSize.height) / 2
            if let dateLabel {
                dateLabel.draw(at: CGPoint(x: right - dateSize.width, y: y))
                y += dateSize.height + gap
            }
            if let pillLabel {
                let frame = CGRect(x: right - pillSize.width, y: y, width: pillSize.width, height: pillSize.height)
                ink(Tokens.surfaceActive).setFill()
                UIBezierPath(roundedRect: frame, cornerRadius: frame.height / 2).fill()
                let size = pillLabel.size()
                pillLabel.draw(at: CGPoint(x: frame.minX + Tokens.space2, y: frame.midY - size.height / 2))
            }
            right -= column + Tokens.space2
        }

        // The name over the handle, cut short before the day.
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let nameFont = Tokens.inter(Tokens.bodySize - 1, .semibold)
        let handleFont = Tokens.inter(13)
        let width = max(0, right - x)
        let top = rect.midY - (nameFont.lineHeight + handleFont.lineHeight) / 2
        NSAttributedString(string: name, attributes: [.font: nameFont, .foregroundColor: ink(Tokens.text), .paragraphStyle: truncating])
            .draw(with: CGRect(x: x, y: top, width: width, height: nameFont.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        NSAttributedString(string: handle, attributes: [.font: handleFont, .foregroundColor: ink(Tokens.textMuted), .paragraphStyle: truncating])
            .draw(with: CGRect(x: x, y: top + nameFont.lineHeight, width: width, height: handleFont.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }
}
