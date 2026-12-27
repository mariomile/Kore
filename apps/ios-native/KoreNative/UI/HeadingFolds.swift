import UIKit

/// Folding a heading, as Tauri's heading-fold plugin: its section (down to
/// the next heading at its level or above) folds away behind a chevron at
/// the end of the heading line. A bullet with lines under it folds the same
/// way (Tauri's collapsed item): its children go, the bullet stays. Its fold
/// is in the file, as Tauri and the Mac write it: a `+ ` marker. A page opens
/// and closes where it is the same way, closed until it is opened. Only the
/// drawing changes, never the file.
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
        var heads: [(line: NoteLine, key: String)] = []
        var seen: [String: Int] = [:]
        var fenced = false
        for line in scan.lines {
            let raw = text.substring(with: line).trimmingCharacters(in: .newlines)
            if raw.hasPrefix("```") { fenced.toggle(); continue }
            guard !fenced, BlockModel.isHeading(raw), case let head = NoteLine(line, in: text), head.isTitle, let level = head.level else { continue }
            if level == 1, line.location == 0 || line.location == title?.location { continue }
            let words = raw.drop { " \t#".contains($0) }.trimmingCharacters(in: .whitespaces)
            let base = "\(level):\(words)"
            let n = seen[base, default: 0]
            seen[base] = n + 1
            heads.append((head, "\(base):\(n)"))
        }
        let rest = callouts(text, scan: scan) + items(text, scan: scan, protected: protected) + PageBlocks.all(in: text, skipping: protected).compactMap(\.fold)
        guard !heads.isEmpty else { return rest }
        let fences = protected?.fences ?? BlockModel.fences(in: text)
        let headings = heads.enumerated().map { i, head in
            let start = NSMaxRange(head.line.range)
            let end = BlockModel.sectionEnd(of: head.line, before: heads[(i + 1)...].map(\.line), in: text, fences: fences)
            return Section(line: head.line.range, body: NSRange(location: start, length: max(0, end - start)), key: head.key)
        }
        return headings + rest
    }

    /// Bullets with children, pages aside: folded when written `+ ` (never in
    /// `folded`). Keyed by their words, counted like headings.
    private static func items(_ text: NSString, scan: NoteScan, protected: (frontmatter: NSRange?, fences: [NSRange])?) -> [Section] {
        guard scan.hasListItem else { return [] }
        var seen: [String: Int] = [:]
        return BlockModel.parentItems(in: text, skipping: protected).compactMap { item in
            let raw = text.substring(with: item.line)
            guard BlockModel.isBullet(raw), !PageBlocks.isTitle(item.line, in: text) else { return nil }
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

/// An X post's byline: the round face, the name in ink over the @handle and
/// the day, and X's logo on the right, the button that opens the post there.
/// Read from the line Kore writes:
/// `- ![|40](assets/x-avatar-me.jpg) **Name** [@me](…) [8 Dec 2026](…) [[X posts]]`.
final class XByline: NSObject {
    let avatar: String?
    let name: String
    let handle: String
    /// Nil too for a post saved without one.
    let date: String?
    /// The post's words are open: Done stands where the logo is.
    var isEditing = false

    static let height: CGFloat = 48
    private static let face: CGFloat = 40
    private static let button: CGFloat = 32
    private static let mark: CGFloat = 14

    init?(_ line: String) {
        guard let parts = EditorSyntax.xBylineParts(line) else { return nil }
        avatar = parts.avatar
        name = parts.name
        handle = parts.handle
        date = parts.date
    }

    /// The logo's button in a byline drawn in `rect`; nil while Done has its place.
    func logoButton(in rect: CGRect) -> CGRect? {
        isEditing ? nil : CGRect(x: rect.maxX - Self.button, y: rect.midY - Self.button / 2, width: Self.button, height: Self.button)
    }

    /// `showsLogo`: false in a preview, which takes no touches.
    func draw(in rect: CGRect, showsLogo: Bool, images: EditorImages?, traits: UITraitCollection) {
        let ink = { (c: UIColor) in c.resolvedColor(with: traits) }
        // The face, or the author's initials until (or unless) its picture is on disk.
        let face = CGRect(x: rect.minX, y: rect.midY - Self.face / 2, width: Self.face, height: Self.face)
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
        let x = face.maxX + Tokens.space3

        var right = rect.maxX
        if isEditing {
            right -= PostWords.doneWidth + Tokens.space2
        } else if showsLogo, let button = logoButton(in: rect) {
            ink(Tokens.surfaceActive).setFill()
            UIBezierPath(ovalIn: button).fill()
            UIImage.kore("BrandX", size: Self.mark)?.withTintColor(ink(Tokens.text), renderingMode: .alwaysOriginal)
                .draw(in: button.insetBy(dx: (Self.button - Self.mark) / 2, dy: (Self.button - Self.mark) / 2))
            right = button.minX - Tokens.space2
        }

        // The name over the handle and the day. A long handle is cut, the day never.
        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        let nameFont = Tokens.inter(Tokens.bodySize - 1, .semibold)
        let handleFont = Tokens.inter(13)
        let width = max(0, right - x)
        let top = rect.midY - (nameFont.lineHeight + handleFont.lineHeight) / 2
        NSAttributedString(string: name, attributes: [.font: nameFont, .foregroundColor: ink(Tokens.text), .paragraphStyle: truncating])
            .draw(with: CGRect(x: x, y: top, width: width, height: nameFont.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        let small: [NSAttributedString.Key: Any] = [.font: handleFont, .foregroundColor: ink(Tokens.textSecondary)]
        let day = date.map { NSAttributedString(string: " · \($0)", attributes: small) }
        let dayWidth = (day?.size().width ?? 0).rounded(.up)
        let label = NSAttributedString(string: handle, attributes: small.merging([.paragraphStyle: truncating]) { $1 })
        let labelWidth = min(label.size().width.rounded(.up), max(0, width - dayWidth))
        label.draw(with: CGRect(x: x, y: top + nameFont.lineHeight, width: labelWidth, height: handleFont.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        day?.draw(at: CGPoint(x: x + labelWidth, y: top + nameFont.lineHeight))
    }
}
