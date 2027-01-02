import UIKit

/// What each line reads as (`NoteLine.onPage`), and its look: titles, items,
/// quotes, and the words that run on under them.
extension MarkdownStyler {
    /// Keywords, strings, comments and numbers in a fenced code line, by the
    /// language its opener names (Tauri colours code blocks the same way).
    func colourCode(_ storage: NSTextStorage, _ text: NSString, fence: NSRange, line: NSRange) {
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        guard line.location != opener.location else { return }
        let content = text.substring(with: line).trimmingCharacters(in: .newlines)
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("```"), !trimmed.hasPrefix("~~~") else { return }
        let language = CodeHighlight.language(ofOpener: text.substring(with: opener))
        for span in CodeHighlight.spans(content, language: language) {
            let color: UIColor
            switch span.kind {
            case .keyword: color = Tokens.accent
            case .string: color = Tokens.success
            case .comment: color = Tokens.textMuted
            case .number: color = Tokens.warning
            }
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: line.location + span.range.location, length: span.range.length))
        }
    }

    func isActive(_ line: NSRange) -> Bool {
        guard let caret else { return false }
        return caret >= line.location && caret <= NSMaxRange(line)
    }

    /// A `**bold**` run's face (semibold or heavier).
    static func isHeavy(_ font: UIFont) -> Bool {
        if font.fontDescriptor.symbolicTraits.contains(.traitBold) { return true }
        let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        return ((traits?[.weight] as? CGFloat) ?? 0) >= UIFont.Weight.semibold.rawValue - 0.01
    }

    /// Anything but blank.
    static let ink = CharacterSet.whitespacesAndNewlines.inverted

    /// The note's `#` title line: its first line after the frontmatter, when
    /// that line is a level 1 heading (or a bare `#` being typed). Only a line
    /// drawn as a heading: the fields' room is the heading's spacing, and ` # `
    /// is plain text, so fields under it stood over the note's words.
    func titleLineRange(in text: NSString) -> NSRange? {
        let start = blocks.frontmatter.map { NSMaxRange($0) } ?? 0
        guard start <= text.length else { return nil }
        let first = text.rangeOfCharacter(from: Self.ink, options: [], range: NSRange(location: start, length: text.length - start))
        guard first.location != NSNotFound else { return nil }
        let line = text.lineRange(for: NSRange(location: first.location, length: 0))
        let content = text.substring(with: line)
        return content.hasPrefix("# ") || content.trimmingCharacters(in: .newlines) == "#" ? line : nil
    }

    /// Is `line` the note's first line after its frontmatter?
    private func isTitleLine(_ text: NSString, _ line: NSRange) -> Bool {
        let start = blocks.frontmatter.map { NSMaxRange($0) } ?? 0
        guard line.location >= start else { return false }
        // Only blank text above it: the first character that is not one
        // decides, without copying everything above each heading (an H1
        // deep in a 300 KB note copied the whole note above it).
        let found = text.rangeOfCharacter(from: Self.ink, options: [], range: NSRange(location: start, length: line.location - start))
        return found.location == NSNotFound
    }

    /// Tauri's section steps: H2 text-lg (18), H3 text-base (16), weight 650.
    private static func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: Tokens.subjectSize
        case 2: 18 + Tokens.bodySize - 17
        case 3: 16 + Tokens.bodySize - 17
        default: Tokens.bodySize
        }
    }

    /// How a heading's words look wherever else a page lists them.
    static func headingWords(_ level: Int) -> [NSAttributedString.Key: Any] {
        styleHeading(NSMutableParagraphStyle(), level, size: headingSize(level)).attributes
    }

    /// Tauri's heading: `1.25em 0 0.4em` around it on its paragraph, and the
    /// face of its words.
    private static func styleHeading(_ p: NSMutableParagraphStyle, _ level: Int, size: CGFloat) -> (font: UIFont, attributes: [NSAttributedString.Key: Any]) {
        let font = Tokens.prose(size, .semibold)
        p.paragraphSpacingBefore = (1.25 * size).rounded()
        p.paragraphSpacing = (0.4 * size).rounded()
        p.minimumLineHeight = 0
        p.lineHeightMultiple = (level == 1 ? 1.2 : 1.25) * size / font.lineHeight
        return (font, [.font: font, .kern: (level == 1 ? -0.02 : Tokens.trackingSnug) * size])
    }

    /// A heading inside a quote, a callout or a saved post (`> ### Words`):
    /// its face and room, as outside one, and its marker put away with the
    /// quote's. The face, nil when the line is not one.
    func styleQuotedHeading(_ s: NSTextStorage, _ line: NoteLine, _ p: NSMutableParagraphStyle, active: Bool) -> UIFont? {
        guard let quoted = line.quoted, quoted.isTitle, let level = quoted.level, let marks = quoted.heading else { return nil }
        let size = Self.headingSize(level)
        let font = Tokens.prose(size, .semibold)
        p.paragraphSpacingBefore += size.rounded()
        p.paragraphSpacing += (0.4 * size).rounded()
        s.addAttributes([.font: font, .foregroundColor: Tokens.text, .kern: Tokens.trackingSnug * size], range: NSRange(location: line.range.location, length: line.end - line.range.location))
        marker(s, NSRange(location: line.range.location, length: NSMaxRange(marks) - line.range.location), active: active)
        return font
    }

    /// A list item inside a callout or a saved post (`> - Words`): a real
    /// bullet, its lines hanging under it, `step` in for each level. Whether
    /// the line is one.
    func styleQuotedBullet(_ s: NSTextStorage, _ read: NoteLine, _ line: NSRange, _ p: NSMutableParagraphStyle, step: CGFloat) -> Bool {
        guard let item = read.quoted?.item, item.kind == .bullet else { return false }
        p.firstLineHeadIndent += CGFloat(ListColumns.depth(item.indent, in: s.string as NSString) + 1) * step
        p.headIndent = p.firstLineHeadIndent
        s.addAttributes(hidden, range: NSRange(location: read.range.location, length: NSMaxRange(item.marker) - read.range.location))
        s.addAttribute(.koreMarker, value: ListMarker(kind: .bullet, room: step), range: line)
        return true
    }

    func styleLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, active: Bool) {
        let lineText = text.substring(with: line)
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }

        // A footnote's definition, `[^1]: words`: its number small, its words
        // a size down and quieter, so the notes read as a list at the foot.
        if let note = NoteMarks.definition(lineText) {
            let small = Tokens.prose(Self.footnoteSize)
            s.addAttributes([.font: small, .foregroundColor: Tokens.textSecondary], range: line)
            marker(s, at(NSRange(location: 0, length: note.label.location)), active: active)
            marker(s, at(NSRange(location: NSMaxRange(note.label), length: note.words - NSMaxRange(note.label))), active: active)
            if !active {
                footnoteNumber(s, at(note.label))
                // A breath between the number and its words.
                s.addAttribute(.kern, value: Tokens.space1, range: at(NSRange(location: NSMaxRange(note.label) - 1, length: 1)))
            }
            styleInline(s, lineText, line, active: active)
            return
        }

        // What the line reads as in the item that holds it.
        let place = columns.line(at: line.location), lead = hiddenLead(of: line, in: text)
        let read = NoteLine.onPage(NSRange(location: line.location + lead, length: line.length - lead), in: text)

        if read.isTitle, let level = read.level, let marks = read.heading {
            let title = isTitleLine(text, line)
            let size = level == 1 && demotesTitleLine && title ? 24 + Tokens.bodySize - 17 : Self.headingSize(level)
            let p = NSMutableParagraphStyle()
            var face = Self.styleHeading(p, level, size: size)
            p.firstLineHeadIndent = place?.start ?? 0
            p.headIndent = p.firstLineHeadIndent
            // None above a heading that opens the note (after its frontmatter,
            // when it has one), less above one that opens an item.
            if title { p.paragraphSpacingBefore = 0 } else if place?.isFirst == true { p.paragraphSpacingBefore = Self.blockMargin }
            if title, level == 1, titleRoom > 0 { p.paragraphSpacing = titleRoom }
            var icon: TitleIcon?
            if title, level == 1, let titleGlyph {
                icon = TitleIcon(glyph: titleGlyph, size: size)
                p.firstLineHeadIndent = icon!.room
            }
            if let icon { s.addAttribute(.koreTitleIcon, value: icon, range: line) }
            face.attributes[.paragraphStyle] = p
            s.addAttributes(face.attributes, range: line)
            hideLead(s, NSRange(location: line.location, length: lead), p)
            marker(s, marks, active: active)
            styleInline(s, lineText, line, active: active, linkFont: face.font)
            return
        }

        // Where the item on this line starts, and its words.
        var column: (start: CGFloat, words: CGFloat) { columns.item(at: line.location) }

        // Before the lists: `* * *` and `- - -` are dividers too. The line
        // keeps its room, so nothing moves as the caret comes and goes.
        if EditorSyntax.isRule(lineText) {
            s.addAttribute(.foregroundColor, value: active ? Tokens.textMuted : UIColor.clear, range: line)
            if !active { s.addAttribute(.koreRule, value: true, range: line) }
            return
        }

        // A lone dash on the caret's line is one being typed.
        let item = read.item.flatMap { $0.isBare && active ? nil : $0 }
        if let item, let mark = item.mark {
            let rest = NSRange(location: NSMaxRange(item.marker), length: NSMaxRange(line) - NSMaxRange(item.marker))
            // The mark stays drawn on the caret's line too: the text never jumps.
            let p = listIndent(at: column.words, gap: !Self.continues(text, line, walks: walks))
            let heading = styleItemHeading(s, read, p, active: active)
            hideLead(s, NSRange(location: line.location, length: item.own.location - line.location), p)
            p.closeTabs(in: text.substring(with: NSRange(location: line.location, length: rest.location - line.location)))
            collapseMarker(s, item.own)
            s.addAttribute(.paragraphStyle, value: p, range: line)
            s.addAttribute(.koreMarker, value: ListMarker(kind: mark, room: listStep, font: heading ?? body), range: line)
            styleInline(s, lineText, line, active: active, linkFont: heading)
            if let state = item.task {
                if state.isClosed {
                    // After the inline pass, so a link in a done task reads done
                    // too. Its strike is drawn by `MarkerFragment`, which can sweep it.
                    s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: rest)
                }
                // A dropped task is struck through, as Obsidian draws `[-]`.
                if state == .cancelled { s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest) }
            } else {
                // A bullet that is nothing but a web link draws as its card too,
                // inset with the list; its dot stays, beside the card's top (Tauri).
                styleLinkCard(s, text.substring(with: rest), line, active: active, indent: column.words)
            }
            return
        }

        if let item, item.kind == .number {
            // Tauri's numbers are the item's own text: body size and ink.
            s.addAttributes([.foregroundColor: Tokens.text, .font: body], range: item.own)
            // Nesting shows as indent, never as the raw tab or spaces.
            let p = listIndent(at: column.words, gap: !Self.continues(text, line, walks: walks))
            p.firstLineHeadIndent = column.start
            let heading = styleItemHeading(s, read, p, active: active)
            hideLead(s, NSRange(location: line.location, length: item.own.location - line.location), p)
            let number = text.substring(with: item.own)
            if number.contains("\t") { p.tabStops = p.tabStops.filter { $0.location < column.words } + [NSTextTab(textAlignment: .left, location: column.words)] }
            s.addAttribute(.paragraphStyle, value: p, range: line)
            styleInline(s, lineText, line, active: active, linkFont: heading)
            // All the room up to the words goes before its space: a caret
            // stands halfway through what follows a character.
            s.addAttribute(.kern, value: Tokens.trackingSnug * Tokens.bodySize + max(0, column.words - column.start - numberWidth(number)),
                           range: NSRange(location: NSMaxRange(item.own) - 2, length: 1))
            return
        }

        if let item {
            // A quote: muted prose 1em in, 0.6em above and below the whole
            // quote. Nothing is drawn beside it, as on the Mac.
            let isQuote = { (at: Int) in NoteLine.onPage(text.lineRange(for: NSRange(location: at, length: 0)), in: text).item?.kind == .quote }
            let end = NSMaxRange(text.paragraphRange(for: line))
            let first = line.location == 0 || !isQuote(line.location - 1), last = end >= text.length || !isQuote(end)
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = column.start + Tokens.space4
            p.headIndent = p.firstLineHeadIndent
            p.lineHeightMultiple = lineMultiple
            if first { p.paragraphSpacingBefore = Self.blockMargin }
            p.paragraphSpacing = last ? Self.blockMargin : 0
            s.addAttributes([.foregroundColor: Tokens.textSecondary, .font: body], range: line)
            let heading = styleQuotedHeading(s, read, p, active: active)
            s.addAttribute(.paragraphStyle, value: p, range: line)
            if heading == nil { marker(s, item.marker, active: active) }
            hideLead(s, NSRange(location: line.location, length: lead), p)
            styleInline(s, lineText, line, active: active, linkFont: heading)
            return
        }

        if styleEmbedLine(s, lineText, line, active: active) { return }
        let indent = textIndent(of: line, in: text, walks: walks)
        if indent > 0 {
            let p = listIndent(at: indent, gap: !Self.continues(text, line, walks: walks))
            hideLead(s, NSRange(location: line.location, length: lead), p)
            s.addAttribute(.paragraphStyle, value: p, range: line)
        }
        styleInline(s, lineText, line, active: active)
        styleLinkCard(s, lineText, line, active: active, indent: indent)
    }

    /// Where a line without a mark starts. An item's own words, set in under
    /// it, or written right under it with no blank line between (CommonMark's
    /// lazy continuation), are at the item's text column.
    func textIndent(of line: NSRange, in text: NSString, walks: LazyWalks?) -> CGFloat {
        if let held = columns.line(at: line.location), held.isHeld { return held.start }
        guard scan(text).hasListItem, let item = Self.lazyItem(text, line, walks: walks) else { return 0 }
        return columns.item(at: item).words
    }

    /// A title that is an item's own words (`- ## Words`): the look of one at
    /// the margin, beside the item's mark. Its face, nil when they are none.
    private func styleItemHeading(_ s: NSTextStorage, _ line: NoteLine, _ p: NSMutableParagraphStyle, active: Bool) -> UIFont? {
        guard let marks = line.heading, let level = line.level else { return nil }
        let face = Self.styleHeading(p, level, size: Self.headingSize(level)), text = s.string as NSString
        let whole = text.lineRange(for: line.range)
        if columns.line(at: whole.location)?.isFirst == true || isTitleLine(text, whole) { p.paragraphSpacingBefore = 0 }
        s.addAttributes(face.attributes, range: NSRange(location: marks.location, length: line.end - marks.location))
        marker(s, marks, active: active)
        return face.font
    }

    /// A page's title in the note (`PageRow`): the line's own words, its mark
    /// put away for the page's icon. The one being read full size is an
    /// ordinary item, with its lines under it.
    func stylePage(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, body: NSRange?, closed: Bool, active: Bool) {
        let lineText = text.substring(with: line), at = columns.item(at: line.location), font = PageRow.titleFont
        let row = PageRow(lineText, preview: body.map { PageBlocks.preview(of: $0, in: text) } ?? "", closed: closed, isEditing: active, start: at.start, words: at.words, width: contentWidth)
        let style = listIndent(at: at.words)
        row.space(style)
        s.addAttribute(.font, value: font, range: line)
        let read = NoteLine.onPage(line, in: text)
        if let item = read.listItem, let mark = read.marker {
            hideLead(s, NSRange(location: line.location, length: item.own.location - line.location), style)
            collapseMarker(s, NSRange(location: item.own.location, length: NSMaxRange(mark) - item.own.location))
        }
        s.addAttributes([.paragraphStyle: style, .korePage: row], range: line)
        styleInline(s, lineText, line, active: active, linkFont: font)
    }

    /// The last line of a page that is open where it is.
    func endPage(_ s: NSTextStorage, _ line: NSRange) {
        guard let style = s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle, style !== collapsedParagraph,
              style.paragraphSpacing < PageRow.foot, let ended = style.mutableCopy() as? NSMutableParagraphStyle else { return }
        ended.paragraphSpacing = PageRow.foot
        s.addAttribute(.paragraphStyle, value: ended, range: line)
    }

    /// Where the item starts whose lazy continuation `line` is: the item just
    /// above it, through any continuation lines between. Nil when the line
    /// is blank or the paragraph above is not a list item. A paragraph more
    /// than 30 lines below its item is prose, not the item's tail.
    static func lazyItem(_ text: NSString, _ line: NSRange, walks: LazyWalks? = nil) -> Int? {
        guard line.location > 0, !NoteLine.endsItem(text.substring(with: line)),
              let item = itemAbove(text, start: text.paragraphRange(for: line).location, walks: walks),
              item.steps <= 30 else { return nil }
        return item.location
    }

    /// The list item a walk up from the paragraph at `start` reaches before a
    /// line no list runs through: where it starts, and how many paragraphs up it is
    /// (1 for the paragraph right above). With `walks`, what one walk learnt
    /// serves the next line's, so a styling pass walks each line once.
    private static func itemAbove(_ text: NSString, start: Int, walks: LazyWalks?) -> LazyWalks.Item? {
        var walked: [Int] = [] // paragraph starts, nearest first
        var cursor = start
        var found: LazyWalks.Item?
        var settled = true // false: stopped at the cap, not at an answer
        while true {
            guard cursor > 0 else { break }
            guard walked.count < 30 else { settled = false; break }
            let above = text.paragraphRange(for: NSRange(location: cursor - 1, length: 0))
            if let walks, let known = walks.found[above.location] {
                found = known.map { LazyWalks.Item(location: $0.location, steps: $0.steps + walked.count) }
                break
            }
            walked.append(above.location)
            if NoteLine.endsItem(text.substring(with: above)) { break }
            let read = NoteLine.onPage(above, in: text)
            if let item = read.item {
                // A title ends with its line, and an empty item: what is right under them is a paragraph.
                if read.heading == nil, !item.isBare { found = LazyWalks.Item(location: above.location, steps: walked.count) }
                break
            }
            cursor = above.location
        }
        if let walks, settled {
            // Each paragraph walked through finds the same item, nearer.
            for (i, location) in walked.enumerated() {
                walks.found[location] = .some(found.map { LazyWalks.Item(location: $0.location, steps: $0.steps - i) })
            }
        }
        return found
    }

    /// Whether the paragraph under `line` is a lazy continuation of it.
    static func continues(_ text: NSString, _ line: NSRange, walks: LazyWalks? = nil) -> Bool {
        let next = NSMaxRange(text.paragraphRange(for: line))
        guard next < text.length else { return false }
        let below = text.paragraphRange(for: NSRange(location: next, length: 0))
        return NoteLine.onPage(below, in: text).item == nil && lazyItem(text, below, walks: walks) != nil
    }

    /// The line under a link's words (`Tokens.linkUnderline`).
    func underline(_ s: NSTextStorage, _ range: NSRange) {
        s.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Tokens.linkUnderline], range: range)
    }

    /// Syntax on the caret's line is muted; elsewhere it takes no space.
    func marker(_ s: NSTextStorage, _ range: NSRange, active: Bool) {
        guard range.length > 0 else { return }
        if active {
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: range)
        } else {
            s.addAttributes(hidden, range: range)
        }
    }

    /// A line of a list whose words start at `x`.
    func listIndent(at x: CGFloat, gap: Bool = true) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = x
        p.headIndent = x
        p.lineHeightMultiple = lineMultiple
        // An empty item ("- " just after Return) holds only its hidden
        // marker: without this its line collapsed to nothing, under the
        // footer, with a dot for a caret.
        p.minimumLineHeight = (body.lineHeight * p.lineHeightMultiple).rounded(.up)
        p.paragraphSpacing = gap ? blockGap : 0
        return p
    }

    /// The whitespace a line starts with to say which item it is in, out of
    /// sight. `p` is the line's own style, its indent set.
    func hideLead(_ storage: NSMutableAttributedString, _ range: NSRange, _ style: NSMutableParagraphStyle) {
        guard range.length > 0 else { return }
        storage.addAttributes(hidden, range: range)
        style.closeTabs(in: (storage.string as NSString).substring(with: range))
    }
}
