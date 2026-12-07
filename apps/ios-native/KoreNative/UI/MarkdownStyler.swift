import UIKit

/// Live Markdown styling for the native editor. The text stays the exact
/// Markdown on disk (no conversion, no round-trip loss); only its attributes
/// change. Away from the caret the syntax disappears (`#`, `**`, `[[ ]]`, list
/// and task markers) and tasks and bullets are drawn as real checkboxes and
/// dots by `MarkerFragment`; on the caret's line the Markdown shows, muted,
/// so it stays editable.
///
/// Speed: a keystroke restyles only its own paragraph. Multi-line blocks (code
/// fences, frontmatter) are cached and shifted on each edit; they are rebuilt
/// only when an edit can open or close one.
final class MarkdownStyler: NSObject, NSTextStorageDelegate {
    /// Caret offset while editing; its line shows its Markdown. Nil when the
    /// keyboard is down: the whole note reads clean.
    var caret: Int?

    /// Set by the editor when a replaced range held block syntax, so the next
    /// edit rebuilds the block cache.
    var needsFullRestyle = false

    private var blocks = Blocks(frontmatter: nil, fences: [])

    private let body = Tokens.prose(Tokens.bodySize)
    private static let hidden: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 0.01),
        .foregroundColor: UIColor.clear,
        .kern: 0,
    ]

    private lazy var paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = Tokens.lineHeight(1.15)
        p.paragraphSpacing = 2
        return p
    }()

    /// A blank line between blocks: a short gap, not a full empty line.
    private lazy var blankParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = 10
        p.maximumLineHeight = 10
        return p
    }()

    /// Collapsed frontmatter (shown in full when the caret is in it).
    private lazy var collapsedParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = 0.01
        p.maximumLineHeight = 0.01
        p.lineHeightMultiple = 0.01
        p.paragraphSpacing = 0
        p.paragraphSpacingBefore = 0
        return p
    }()

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: body,
            .foregroundColor: Tokens.text,
            .paragraphStyle: paragraph,
            .kern: Tokens.trackingSnug * Tokens.bodySize,
        ]
    }

    // MARK: Entry points

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let text = textStorage.string as NSString
        let lines = text.paragraphRange(for: editedRange)
        let touched = text.substring(with: lines)
        let inFrontmatter = blocks.frontmatter.map { lines.location < NSMaxRange($0) } ?? false
        let opensFrontmatter = lines.location == 0 && touched.hasPrefix("---")
        if needsFullRestyle || touched.contains("```") || inFrontmatter || opensFrontmatter {
            needsFullRestyle = false
            restyleAll(textStorage)
        } else {
            blocks.shift(at: editedRange.location, by: delta)
            style(textStorage, in: lines)
        }
    }

    func restyleAll(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        blocks = Self.blockRanges(text)
        style(storage, in: NSRange(location: 0, length: text.length))
    }

    /// Restyles the paragraphs holding `offsets` (old and new caret lines).
    func restyleLines(_ storage: NSTextStorage, at offsets: [Int]) {
        let text = storage.string as NSString
        guard text.length > 0 else { return }
        storage.beginEditing()
        for offset in Set(offsets) {
            let line = text.paragraphRange(for: NSRange(location: min(max(0, offset), text.length - 1), length: 0))
            style(storage, in: line)
        }
        storage.endEditing()
    }

    // MARK: Paragraphs

    private func style(_ storage: NSTextStorage, in range: NSRange) {
        let text = storage.string as NSString
        guard text.length > 0, range.length > 0 else { return }
        storage.setAttributes(baseAttributes, range: range)
        var location = range.location
        let end = NSMaxRange(range)
        while location < end {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let content = Self.trimmedLine(text, line)
            let active = isActive(content)
            if let fm = blocks.frontmatter, NSIntersectionRange(fm, line).length > 0 {
                let caretInside = caret.map { NSLocationInRange($0, fm) || $0 == NSMaxRange(fm) } ?? false
                if caretInside {
                    storage.addAttributes([.font: Tokens.mono(13), .foregroundColor: Tokens.textMuted], range: line)
                } else {
                    storage.addAttributes(Self.hidden, range: line)
                    storage.addAttribute(.paragraphStyle, value: collapsedParagraph, range: line)
                }
            } else if blocks.fences.contains(where: { NSIntersectionRange($0, line).length > 0 }) {
                storage.addAttributes([.font: Tokens.mono(15), .foregroundColor: Tokens.textSecondary], range: line)
            } else if content.length == 0 {
                if !active { storage.addAttribute(.paragraphStyle, value: blankParagraph, range: line) }
            } else {
                styleLine(storage, text, content, active: active)
            }
            location = NSMaxRange(line)
        }
    }

    private func isActive(_ line: NSRange) -> Bool {
        guard let caret else { return false }
        return caret >= line.location && caret <= NSMaxRange(line)
    }

    private static let heading = try! NSRegularExpression(pattern: #"^(#{1,6})\s+.*$"#)
    private static let task = try! NSRegularExpression(pattern: #"^(\s*)([-*]) \[( |x|X)\] "#)
    private static let bullet = try! NSRegularExpression(pattern: #"^(\s*)([-*+]) "#)
    private static let ordered = try! NSRegularExpression(pattern: #"^(\s*)(\d+)\. "#)
    // Indented too: Obsidian clippings nest quotes inside list items.
    private static let quote = try! NSRegularExpression(pattern: #"^\s*> ?"#)

    private func styleLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, active: Bool) {
        let lineText = text.substring(with: line)
        let local = NSRange(location: 0, length: line.length)
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }

        if let m = Self.heading.firstMatch(in: lineText, range: local) {
            let level = m.range(at: 1).length
            let (size, weight): (CGFloat, Tokens.Weight) = switch level {
            case 1: (Tokens.subjectSize, .bold)
            case 2: (22 + Tokens.bodySize - 17, .semibold)
            case 3: (19 + Tokens.bodySize - 17, .semibold)
            default: (Tokens.bodySize, .semibold)
            }
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = level == 1 ? 0 : 6
            p.paragraphSpacing = 4
            p.lineHeightMultiple = 1.05
            s.addAttributes([
                .font: Tokens.prose(size, weight),
                .kern: (level == 1 ? -0.02 : Tokens.trackingSnug) * size,
                .paragraphStyle: p,
            ], range: line)
            marker(s, NSRange(location: line.location, length: level + 1), active: active)
            styleInline(s, lineText, line, active: active)
            return
        }

        if let m = Self.task.firstMatch(in: lineText, range: local) {
            let depth = Self.depth(lineText, m.range(at: 1))
            let done = (lineText as NSString).substring(with: m.range(at: 3)).lowercased() == "x"
            let rest = NSRange(location: line.location + m.range.length, length: line.length - m.range.length)
            // The marker stays drawn on the caret's line too: the text never jumps.
            s.addAttributes(Self.hidden, range: at(m.range))
            s.addAttribute(.paragraphStyle, value: listIndent(depth: depth, gutter: 30), range: line)
            s.addAttribute(.koreMarker, value: ListMarker(kind: done ? .done : .todo, hiddenLength: m.range.length), range: line)
            styleInline(s, lineText, line, active: active)
            if done {
                // After the inline pass, so a link in a done task reads done
                // too. Its strike is drawn by `MarkerFragment`, which can sweep it.
                s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: rest)
            }
            return
        }

        if let m = Self.bullet.firstMatch(in: lineText, range: local) {
            // The marker stays drawn on the caret's line too: the text never jumps.
            s.addAttributes(Self.hidden, range: at(m.range))
            s.addAttribute(.paragraphStyle, value: listIndent(depth: Self.depth(lineText, m.range(at: 1)), gutter: 22), range: line)
            s.addAttribute(.koreMarker, value: ListMarker(kind: .bullet, hiddenLength: m.range.length), range: line)
            styleInline(s, lineText, line, active: active)
            return
        }

        if let m = Self.ordered.firstMatch(in: lineText, range: local) {
            let lead = m.range(at: 1)
            s.addAttributes([.foregroundColor: Tokens.textMuted, .font: Tokens.prose(Tokens.bodySize, .medium)], range: at(m.range))
            // Nesting shows as indent, never as the raw tab or spaces.
            if lead.length > 0 { s.addAttributes(Self.hidden, range: at(lead)) }
            let number = (lineText as NSString).substring(with: NSRange(location: lead.length, length: m.range.length - lead.length))
            s.addAttribute(.paragraphStyle, value: hanging(prefix: number, depth: Self.depth(lineText, lead)), range: line)
            styleInline(s, lineText, line, active: active)
            return
        }

        if let m = Self.quote.firstMatch(in: lineText, range: local) {
            // Quotes read as quieter, indented prose: no side bar (house rule).
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = Tokens.space4
            p.headIndent = Tokens.space4
            p.lineHeightMultiple = Tokens.lineHeight(1.15)
            p.paragraphSpacing = 2
            s.addAttributes([.foregroundColor: Tokens.textSecondary, .font: Tokens.proseItalic(Tokens.bodySize)], range: line)
            s.addAttribute(.paragraphStyle, value: p, range: line)
            marker(s, at(m.range), active: active)
            styleInline(s, lineText, line, active: active)
            return
        }

        if lineText == "---" || lineText == "***" {
            s.addAttribute(.foregroundColor, value: Tokens.rule, range: line)
            return
        }

        styleInline(s, lineText, line, active: active)
    }

    /// Syntax on the caret's line is muted; elsewhere it takes no space.
    private func marker(_ s: NSTextStorage, _ range: NSRange, active: Bool) {
        guard range.length > 0 else { return }
        if active {
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: range)
        } else {
            s.addAttributes(Self.hidden, range: range)
        }
    }

    /// Two spaces or a tab per nesting level, as Kore and Obsidian write lists.
    static func depth(_ lineText: String, _ indent: NSRange) -> Int {
        (lineText as NSString).substring(with: indent).reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
    }

    /// List items with a drawn marker: the gutter holds the checkbox or dot.
    private func listIndent(depth: Int, gutter: CGFloat) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = gutter + CGFloat(depth) * 22
        p.headIndent = p.firstLineHeadIndent
        p.lineHeightMultiple = Tokens.lineHeight(1.15)
        p.paragraphSpacing = 4
        return p
    }

    /// While editing a list line, it wraps under its text, not under the marker.
    private func hanging(prefix: String, depth: Int = 0) -> NSParagraphStyle {
        let width = (prefix as NSString).size(withAttributes: [.font: body]).width
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = CGFloat(depth) * 22
        p.headIndent = p.firstLineHeadIndent + width
        p.lineHeightMultiple = Tokens.lineHeight(1.15)
        p.paragraphSpacing = 4
        return p
    }

    // MARK: Inline

    private static let code = try! NSRegularExpression(pattern: #"`[^`\n]+`"#)
    private static let bold = try! NSRegularExpression(pattern: #"\*\*[^*\n]+\*\*"#)
    private static let italic = try! NSRegularExpression(pattern: #"(?<![*\w])([*_])(?!\s)[^*_\n]+(?<!\s)\1(?![*\w])"#)
    private static let strike = try! NSRegularExpression(pattern: #"~~[^~\n]+~~"#)
    private static let wiki = try! NSRegularExpression(pattern: #"\[\[([^\]|\n]+)(\|[^\]\n]+)?\]\]"#)
    private static let link = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\n]+)\)"#)
    private static let tag = try! NSRegularExpression(pattern: #"(?<![\w#/])#[\p{L}\p{N}_/-]+"#)

    private func styleInline(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool) {
        let local = NSRange(location: 0, length: line.length)
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }
        let ends = { (r: NSRange, n: Int) in
            [NSRange(location: r.location, length: n), NSRange(location: NSMaxRange(r) - n, length: n)]
        }

        for m in Self.code.matches(in: lineText, range: local) {
            s.addAttributes([.font: Tokens.mono(Tokens.bodySize - 2), .backgroundColor: Tokens.surfaceActive], range: at(m.range))
            ends(m.range, 1).forEach { marker(s, at($0), active: active) }
        }
        for m in Self.bold.matches(in: lineText, range: local) {
            s.addAttribute(.font, value: Tokens.prose(Tokens.bodySize, .semibold), range: at(m.range))
            ends(m.range, 2).forEach { marker(s, at($0), active: active) }
        }
        for m in Self.italic.matches(in: lineText, range: local) {
            s.addAttribute(.font, value: Tokens.proseItalic(Tokens.bodySize), range: at(m.range))
            ends(m.range, 1).forEach { marker(s, at($0), active: active) }
        }
        for m in Self.strike.matches(in: lineText, range: local) {
            s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: at(m.range))
            ends(m.range, 2).forEach { marker(s, at($0), active: active) }
        }
        for m in Self.wiki.matches(in: lineText, range: local) {
            let target = (lineText as NSString).substring(with: m.range(at: 1))
            s.addAttributes([.foregroundColor: Tokens.accent, .font: Tokens.prose(Tokens.bodySize, .medium), .koreLink: target], range: at(m.range))
            ends(m.range, 2).forEach { marker(s, at($0), active: active) }
            // [[target|alias]] reads as "alias".
            if m.range(at: 2).location != NSNotFound {
                let targetAndPipe = NSRange(location: m.range(at: 1).location, length: m.range(at: 1).length + 1)
                marker(s, at(targetAndPipe), active: active)
            }
        }
        for m in Self.link.matches(in: lineText, range: local) {
            s.addAttributes([.foregroundColor: Tokens.accent, .font: Tokens.prose(Tokens.bodySize, .medium)], range: at(m.range(at: 1)))
            marker(s, at(NSRange(location: m.range.location, length: 1)), active: active)
            marker(s, at(NSRange(location: NSMaxRange(m.range(at: 1)), length: NSMaxRange(m.range) - NSMaxRange(m.range(at: 1)))), active: active)
        }
        for m in Self.tag.matches(in: lineText, range: local) {
            s.addAttribute(.foregroundColor, value: Tokens.accentSoftText, range: at(m.range))
        }
        // Image embeds are not drawn yet: show their syntax small and quiet
        // instead of a half-hidden link with a stray "!".
        for m in Self.image.matches(in: lineText, range: local) {
            s.addAttributes([.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted, .kern: 0], range: at(m.range))
        }
    }

    private static let image = try! NSRegularExpression(pattern: #"!\[[^\]\n]*\]\([^)\n]+\)|!\[\[[^\]\n]+\]\]"#)

    // MARK: Multi-line blocks

    private struct Blocks {
        var frontmatter: NSRange?
        var fences: [NSRange]

        /// Moves the cached ranges with an edit of `delta` characters at `location`.
        mutating func shift(at location: Int, by delta: Int) {
            guard delta != 0 else { return }
            func moved(_ r: NSRange) -> NSRange {
                if r.location >= location { return NSRange(location: r.location + delta, length: r.length) }
                if NSMaxRange(r) >= location { return NSRange(location: r.location, length: max(0, r.length + delta)) }
                return r
            }
            frontmatter = frontmatter.map(moved)
            fences = fences.map(moved)
        }
    }

    private static func blockRanges(_ text: NSString) -> Blocks {
        var blocks = Blocks(frontmatter: nil, fences: [])
        var location = 0
        var fenceStart: Int?
        var lineIndex = 0
        var inFrontmatter = false
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let content = text.substring(with: trimmedLine(text, line))
            if lineIndex == 0, content == "---" {
                inFrontmatter = true
            } else if inFrontmatter, content == "---" {
                blocks.frontmatter = NSRange(location: 0, length: NSMaxRange(line))
                inFrontmatter = false
            } else if !inFrontmatter, content.hasPrefix("```") {
                if let start = fenceStart {
                    blocks.fences.append(NSRange(location: start, length: NSMaxRange(line) - start))
                    fenceStart = nil
                } else {
                    fenceStart = line.location
                }
            }
            location = NSMaxRange(line)
            lineIndex += 1
        }
        if let start = fenceStart { blocks.fences.append(NSRange(location: start, length: text.length - start)) }
        return blocks
    }

    private static func trimmedLine(_ text: NSString, _ line: NSRange) -> NSRange {
        var length = line.length
        while length > 0 {
            let c = text.character(at: line.location + length - 1)
            if c == 10 || c == 13 { length -= 1 } else { break }
        }
        return NSRange(location: line.location, length: length)
    }
}

// MARK: Drawn list markers

extension NSAttributedString.Key {
    /// On a list paragraph whose Markdown marker is hidden: what to draw in its gutter.
    static let koreMarker = NSAttributedString.Key("app.kore.marker")
    /// On a `[[wiki link]]`: its target as written (before `|` and any `#heading`).
    static let koreLink = NSAttributedString.Key("app.kore.link")
}

final class ListMarker: NSObject {
    enum Kind { case todo, done, bullet }
    let kind: Kind
    /// Hidden marker characters at the start of the line (`- [ ] `, `- `).
    let hiddenLength: Int

    init(kind: Kind, hiddenLength: Int) {
        self.kind = kind
        self.hiddenLength = hiddenLength
    }
}

/// Hands TextKit 2 a `MarkerFragment` for every list paragraph with a hidden marker.
final class EditorLayout: NSObject, NSTextLayoutManagerDelegate {
    weak var host: UITextView?

    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager,
        textLayoutFragmentFor location: NSTextLocation,
        in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        let range = textElement.elementRange
        if let paragraph = textElement as? NSTextParagraph,
           paragraph.attributedString.length > 0,
           let marker = paragraph.attributedString.attribute(.koreMarker, at: 0, effectiveRange: nil) as? ListMarker {
            let fragment = MarkerFragment(textElement: textElement, range: range)
            fragment.marker = marker
            fragment.host = host
            return fragment
        }
        return NSTextLayoutFragment(textElement: textElement, range: range)
    }
}

/// A list paragraph that draws its checkbox or bullet dot in the gutter left
/// of the text, centred on the first line's cap height, and a done task's
/// strike. Just after a tick the box springs and the strike sweeps across.
final class MarkerFragment: NSTextLayoutFragment {
    var marker: ListMarker?
    weak var host: UITextView?

    private static let box: CGFloat = 20

    /// The gutter sits left of the text, outside the glyph bounds TextKit
    /// would otherwise clip the drawing to; a springing box reaches a little
    /// above and below the line.
    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(CGRect(x: -60, y: -4, width: 120, height: layoutFragmentFrame.height + 8))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let marker, let line = textLineFragments.first else { return }
        let traits = host?.traitCollection ?? UITraitCollection.current
        let bounds = line.typographicBounds
        let textStart = line.locationForCharacter(at: marker.hiddenLength)
        let baseline = point.y + bounds.minY + line.glyphOrigin.y
        let centerY = baseline - Tokens.prose(Tokens.bodySize).capHeight / 2
        let textX = point.x + bounds.minX + textStart.x

        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        switch marker.kind {
        case .todo, .done:
            let done = marker.kind == .done
            let age = (host as? NoteTextView)?.tickAge(at: rangeInElement.location)
            let color = (done ? Tokens.accent : Tokens.textMuted).resolvedColor(with: traits)
            // Squeezed at the tap, a touch over, then still.
            let size = Self.box * (age.map { 1 - 0.3 * exp(-7 * $0) * cos(12 * $0) } ?? 1)
            // Kore's task glyphs, as in the Tasks tab and on the Mac.
            let image = UIImage.kore(done ? "CheckCircle" : "Circle", size: Self.box)?
                .withTintColor(color, renderingMode: .alwaysOriginal)
            image?.draw(in: CGRect(x: textX - Self.box / 2 - 8 - size / 2, y: centerY - size / 2, width: size, height: size))
            if done {
                let p = age.map { min(1, max(0, ($0 - 0.04) / 0.3)) } ?? 1
                strike(upTo: 1 - (1 - p) * (1 - p), from: marker.hiddenLength, at: point, in: context, color: Tokens.textMuted.resolvedColor(with: traits))
            }
        case .bullet:
            let d: CGFloat = 6
            context.setFillColor(Tokens.textMuted.resolvedColor(with: traits).cgColor)
            context.fillEllipse(in: CGRect(x: textX - 14 - d / 2, y: centerY - d / 2, width: d, height: d))
        }
    }

    /// Strikes the task's words line by line, through the middle of the
    /// lower-case letters, `progress` of the way along all of them.
    private func strike(upTo progress: CGFloat, from start: Int, at point: CGPoint, in context: CGContext, color: UIColor) {
        guard progress > 0 else { return }
        let words = textLineFragments.compactMap { line -> (y: CGFloat, from: CGFloat, to: CGFloat)? in
            let text = line.attributedString.string as NSString
            let first = max(line.characterRange.location, start)
            var last = NSMaxRange(line.characterRange)
            while last > first, let scalar = UnicodeScalar(text.character(at: last - 1)),
                  CharacterSet.whitespacesAndNewlines.contains(scalar) { last -= 1 }
            guard last > first else { return nil }
            let bounds = line.typographicBounds
            let x = point.x + bounds.minX
            let baseline = point.y + bounds.minY + line.glyphOrigin.y
            return (baseline - Tokens.prose(Tokens.bodySize).xHeight / 2, x + line.locationForCharacter(at: first).x, x + line.locationForCharacter(at: last).x)
        }
        var left = words.reduce(0) { $0 + $1.to - $1.from } * progress
        context.setFillColor(color.cgColor)
        for word in words where left > 0 {
            let width = min(word.to - word.from, left)
            left -= width
            context.fill(CGRect(x: word.from, y: word.y - 0.5, width: width, height: 1))
        }
    }
}
