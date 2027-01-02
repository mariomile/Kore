import AppKit

/// What each line reads as (`NoteLine.onPage`), and its look: code, titles,
/// items, quotes, and the lines kept out of sight.
extension MacMarkdownStyler {
    /// One line of a code block's card: `padding: 0.75em 1em`, monospaced
    /// at 0.9em, the fences out of sight unless the caret is in the block
    /// (or it has no code yet).
    private func styleCodeLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ content: NSRange, fence: NSRange) {
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        let end = text.lineRange(for: NSRange(location: max(fence.location, NSMaxRange(fence) - 1), length: 0))
        let closer = BlockModel.isClosed(fence, in: text) ? end : nil
        let bodyEnd = closer?.location ?? NSMaxRange(fence)
        // The caret anywhere from the opener to the closer's last character.
        let stop = NSMaxRange(Self.trimmingNewline(end, text))
        let editing = caret.map { $0 >= fence.location && $0 <= stop } ?? false
        let showsFences = editing || bodyEnd <= NSMaxRange(opener)
        let isFence = line.location == opener.location || line.location == closer?.location
        if isFence, !showsFences {
            return hideLine(s, line)
        }
        let first = line.location == (showsFences ? opener.location : NSMaxRange(opener))
        let last = showsFences && closer != nil ? line.location == closer?.location : NSMaxRange(line) >= bodyEnd
        // In an item its card starts where the item's words do.
        let inset = column(at: fence.location).start
        let style = paragraph(head: inset + MacBlock.padding, before: first ? MacBlock.outer + MacBlock.codeInner : 0,
                              after: last ? MacBlock.outer + MacBlock.codeInner : 0, spacing: 5).mutableCopy() as! NSMutableParagraphStyle
        style.tailIndent = -MacBlock.padding
        s.addAttributes([.font: MacTokens.mono(Self.smallSize), .paragraphStyle: style,
                         .foregroundColor: MacTokens.ns(isFence ? .textMuted : .textSecondary),
                         .macBlock: MacBlock(kind: MacBlock.code, first: first, last: last, inset: inset)], range: line)
        if !isFence { colourCode(s, text, fence: fence, content) }
    }

    /// Keywords, strings, comments and numbers in a code line, by the
    /// language its fence names (the shared CodeHighlight, as the iPhone).
    private func colourCode(_ s: NSTextStorage, _ text: NSString, fence: NSRange, _ content: NSRange) {
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        let language = CodeHighlight.language(ofOpener: text.substring(with: opener))
        for span in CodeHighlight.spans(text.substring(with: content), language: language) {
            let ink: NSColor
            switch span.kind {
            case .keyword: ink = MacTokens.ns(.accent)
            case .string: ink = NSColor(MacTokens.success)
            case .comment: ink = MacTokens.ns(.textMuted)
            case .number: ink = NSColor(MacTokens.warning)
            }
            s.addAttribute(.foregroundColor, value: ink, range: NSRange(location: content.location + span.range.location, length: span.range.length))
        }
    }

    /// An Obsidian `^id` stays in the file, out of sight (block-id-plugin):
    /// the end of a line, or a whole line when the id stands alone.
    func hideBlockId(_ s: NSTextStorage, _ text: NSString, _ line: NSRange) {
        guard line.length > 4 else { return }
        let content = Self.trimmingNewline(line, text)
        let raw = text.substring(with: content)
        guard raw.contains("^"), let hidden = BlockIds.hiddenTail(raw),
              !fences.contains(where: { NSLocationInRange(line.location, $0) }) else { return }
        if let tail = BlockIds.tail(of: raw) {
            s.addAttributes(Self.hidden, range: NSRange(location: content.location + tail.location, length: tail.length))
        } else if hidden.idOnly {
            hideLine(s, line)
        }
    }

    /// A line kept in the file and out of sight.
    func hideLine(_ s: NSTextStorage, _ line: NSRange) {
        var hide = Self.hidden
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = 0.01; p.maximumLineHeight = 0.01; p.paragraphSpacing = 0
        hide[.paragraphStyle] = p
        hide[.macUnseen] = true
        s.addAttributes(hide, range: line)
    }

    /// The whitespace that only nests a line takes no room: the line was
    /// styled as if without it, so its paragraph (its shape, its card) starts
    /// on the first of it.
    func hideLead(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ lead: Int) {
        guard lead > 0 else { return }
        let hidden = NSRange(location: line.location, length: lead), font = s.attribute(.font, at: line.location, effectiveRange: nil) as? NSFont
        if NSMaxRange(hidden) < NSMaxRange(line) {
            var attributes = s.attributes(at: NSMaxRange(hidden), effectiveRange: nil)
            attributes.merge(Self.hidden) { _, hidden in hidden }
            attributes[.macChip] = nil
            attributes[.macTask] = nil
            attributes[.macHiddenMark] = nil
            attributes[.macMarkPair] = nil
            s.setAttributes(attributes, range: hidden)
        }
        // With no words after it yet, the caret keeps its height.
        if lead == Self.trimmingNewline(line, text).length { collapse(s, hidden, in: font) }
        let spaces = text.substring(with: hidden)
        // An interval of its own says an item's marks closed theirs with these.
        guard spaces.contains("\t"), let style = (s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle,
              style.defaultTabInterval == 0 else { return }
        style.closeTabs(in: spaces)
        s.addAttribute(.paragraphStyle, value: style, range: line)
    }

    /// The list item the zoom shows, or nil.
    func zoomedItem(in text: NSString) -> ZoomedItem? { ZoomedItem(zoom, in: text) }

    /// Whether `line` is the zoomed item's own: the title of what is shown.
    func isZoomedTitle(_ line: NSRange, in text: NSString) -> Bool { zoomedItem(in: text)?.root.location == line.location }

    /// How many characters at the start of `line` only nest it, in a list or
    /// in an open page: out of sight, and never a place for the caret.
    func hiddenLead(of line: NSRange, in text: NSString) -> Int { lead(of: line, in: text, under: zoomedItem(in: text)) }

    func lead(of line: NSRange, in text: NSString, under zoomed: ZoomedItem?) -> Int {
        max(columns.lead(of: line, in: text), zoomed?.lead(of: line, in: text) ?? 0)
    }

    /// The hidden `^id` at the end of the line holding `location`: from the
    /// caret's visible end of the line to the line's end.
    func hiddenIdTail(at location: Int, in text: NSString) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        let content = Self.trimmingNewline(line, text)
        let raw = text.substring(with: content)
        guard raw.contains("^"), let tail = BlockIds.tail(of: raw),
              !fences.contains(where: { NSLocationInRange(line.location, $0) }) else { return nil }
        return NSRange(location: content.location + tail.location, length: tail.length)
    }

    /// The zoomed block's own line reads as the page's title, whatever it is
    /// (block-zoom.css `.kore-zoom-title`): 1.5× the body, semibold, its
    /// bullet or number gone (they mean nothing out of context); a task keeps
    /// its box. Inline marks keep their own faces, at the title's size.
    func styleZoomTitle(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, lead: Int) {
        let content = Self.words(of: line, after: lead, in: text)
        guard content.length > 0 else { return }
        let read = NoteLine.onPage(content, in: text)
        var words = content
        if let item = read.listItem {
            let marker = item.marker
            words = NSRange(location: NSMaxRange(marker), length: read.end - NSMaxRange(marker))
            if isActive(line) {
                // The caret shows the marker as typed, muted, at the line's start.
                s.addAttribute(.paragraphStyle, value: paragraph(after: MacTokens.space3), range: content)
                showMark(s, marker, room: 0)
            } else if let task = item.task {
                s.removeAttribute(.macMarker, range: content)
                s.addAttribute(.paragraphStyle, value: paragraph(head: listStep, first: listStep, after: MacTokens.space3), range: content)
                s.addAttribute(.macMarker, value: MacListMarker(kind: .task(task), start: 0), range: NSRange(location: content.location, length: 1))
            } else {
                s.removeAttribute(.macMarker, range: content)
                s.addAttributes(Self.hidden, range: marker)
                s.addAttribute(.paragraphStyle, value: paragraph(after: MacTokens.space3), range: content)
            }
        } else if read.isTitle {
            s.addAttribute(.paragraphStyle, value: paragraph(after: MacTokens.space3), range: content)
        }
        let size = (Self.bodySize * 1.5).rounded()
        let title = MacAppearance.noteFont(size, .semibold)
        s.enumerateAttributes(in: words) { attributes, range, _ in
            guard (attributes[.foregroundColor] as? NSColor) != NSColor.clear, let font = attributes[.font] as? NSFont else { return }
            let plain = font.fontName == body.fontName || font.fontName == MacAppearance.noteFont(font.pointSize, .semibold).fontName
            s.addAttributes([.font: plain ? title : NSFontManager.shared.convert(font, toSize: size), .kern: MacTokens.trackingSnug * size], range: range)
        }
    }

    static let cardHeight: CGFloat = 64
    /// With the page's picture across its top.
    static func cardHeight(under picture: MacCardPicture?) -> CGFloat { cardHeight + (picture?.height ?? 0) }

    /// The address of a line that is nothing but one http(s) link.
    static func cardURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"), !trimmed.contains(" "),
              let url = URL(string: trimmed), url.host != nil else { return nil }
        return trimmed
    }

    private func isActive(_ line: NSRange) -> Bool {
        // Settings > Writing > Markdown syntax: Hide never shows the marks,
        // Show always does, Hybrid only on the caret's line.
        switch marks {
        case .hide: return false
        case .show: return true
        case .hybrid: return hasCaret(line)
        }
    }

    /// Whether the caret is on `line`, whatever the syntax setting.
    private func hasCaret(_ line: NSRange) -> Bool {
        guard let caret else { return false }
        return caret >= line.location && (caret < NSMaxRange(line) || (caret == NSMaxRange(line) && !(lineEndsWithNewline(line))))
    }

    private func lineEndsWithNewline(_ line: NSRange) -> Bool {
        line.length > 0 && NSMaxRange(line) <= currentText.length && currentText.character(at: NSMaxRange(line) - 1) == 10
    }

    /// A line that is only pictures, laid out: each fitted to the column
    /// (and its list indent), stacked above the line's hidden text.
    private func picturesLine(_ text: NSString, _ content: NSRange, raw: String) -> (embed: MacImageEmbed, paragraph: NSParagraphStyle)? {
        guard raw.contains("!["), let atoms = ImageAtoms.pictureLine(content, in: text) else { return nil }
        let line = text.paragraphRange(for: NSRange(location: content.location, length: 0))
        let indent = column(at: line.location).start
        var pictures: [MacImageEmbed.Picture] = []
        for atom in atoms {
            guard let url = imageURL?(atom.source), let natural = MacImages.shared.size(url) else { return nil }
            let pulled = stretched.flatMap { $0.at == atom.range.location ? $0.width : nil }
            let size = MacImages.fitted(natural, width: pulled ?? atom.width, column: max(1, columnWidth - indent))
            pictures.append(.init(url: url, size: size, offset: atom.range.location - line.location, length: atom.range.length, source: atom.source))
        }
        let embed = MacImageEmbed(stacked: pictures, indent: indent)
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = blockGap + embed.height
        p.paragraphSpacing = blockGap
        p.firstLineHeadIndent = indent; p.headIndent = indent
        return (embed, p)
    }

    /// `line` without its newline and the `lead` characters that only nest it.
    private static func words(of line: NSRange, after lead: Int, in text: NSString) -> NSRange {
        let content = trimmingNewline(line, text), lead = min(lead, content.length)
        return NSRange(location: content.location + lead, length: content.length - lead)
    }

    func styleLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, lead: Int) {
        currentText = text
        let active = isActive(line)
        editingLine = hasCaret(line)
        // The line reads as if it were not nested (`hideLead`).
        let content = Self.words(of: line, after: lead, in: text)
        let raw = text.substring(with: content)
        /// A footnote set in under an item is the item's words.
        let isItemText = columns.line(at: line.location)?.isHeld == true && lead > zoomed?.lead(of: line, in: text) ?? 0
        let column = self.column(at: line.location)

        // Frontmatter: the properties under the title show it, here it is out
        // of sight. The caret never gets into it, but can stand right after
        // it, in a file that ends at its closing fence: that line keeps a
        // line's height for it.
        if let fm = frontmatter, NSIntersectionRange(fm, line).length > 0 || (fm.location == line.location) {
            if NSMaxRange(line) == text.length, !lineEndsWithNewline(line) { collapse(s, line) } else { hideLine(s, line) }
            return
        }

        // Outside the zoomed block: in the file, out of sight.
        if let zoom, !NSLocationInRange(line.location, zoom) { return hideLine(s, line) }

        // Under a folded heading, bullet or callout: it stays in the file,
        // out of sight.
        if fold(hiding: line.location, in: text) != nil { return hideLine(s, line) }

        // A page inside the note is one card, whatever the syntax setting:
        // its lines are read by opening it (page-block-plugin), and stand
        // under its title when it is open where it is.
        if let page = pages.first(where: { NSLocationInRange(line.location, $0.card) }) {
            guard line.location == page.line.location else { return hideLine(s, line) }
            let card = MacPageCard(page: page, in: text, fences: fences, column: columnWidth,
                                   indent: column.start, listStep: listStep)
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = card.height; p.maximumLineHeight = card.height
            p.firstLineHeadIndent = card.indent; p.headIndent = card.indent
            var shape = Self.hidden
            shape[.paragraphStyle] = p
            shape[.macPage] = card
            s.addAttributes(shape, range: line)
            return
        }

        // A collection, diagram or formula fence reads as its live card
        // (editor/collection-embed, mermaid-diagram); the caret inside it
        // shows the fence as typed.
        if let fence = fences.first(where: { NSIntersectionRange($0, line).length > 0 }),
           !(caret.map { fence.holds(caret: $0, in: text) } ?? false),
           let drawn = face(fence, text) {
            let p = NSMutableParagraphStyle()
            if line.location == fence.location {
                var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.clear]
                switch drawn {
                case .card(let block):
                    p.minimumLineHeight = block.height; p.maximumLineHeight = block.height
                    attrs[.macEmbed] = block
                case .link(let url, let large):
                    let picture = large ? MacCardPicture(of: url, column: columnWidth) : nil
                    let height = Self.cardHeight(under: picture)
                    p.minimumLineHeight = height; p.maximumLineHeight = height
                    attrs[.macCard] = url; attrs[.macURL] = url
                    attrs[.macCardPicture] = picture
                }
                p.paragraphSpacing = blockGap; p.paragraphSpacingBefore = blockGap
                attrs[.paragraphStyle] = p
                s.addAttributes(attrs, range: line)
            } else {
                hideLine(s, line)
            }
            return
        }

        // A line that is only a `%%comment%%` folds away (Obsidian keeps it
        // out of sight); the caret on it shows it, muted.
        if marks != .show, NoteMarks.isCommentLine(raw) {
            if editingLine {
                s.addAttributes(muted, range: content)
            } else {
                hideLine(s, line)
            }
            return
        }

        // A footnote's definition, `[^1]: words`: its number small, its words
        // a size down and quieter, so the notes read as a list at the foot.
        if marks != .show, !isItemText, let note = NoteMarks.definition(raw) {
            let small = MacAppearance.noteFont(Self.smallSize)
            s.addAttributes([.font: small, .foregroundColor: MacTokens.ns(.textSecondary), .paragraphStyle: paragraph(after: 2)], range: content)
            let label = NSRange(location: content.location + note.label.location, length: note.label.length)
            let head = NSRange(location: content.location, length: note.label.location)
            let tail = NSRange(location: NSMaxRange(label), length: note.words - NSMaxRange(note.label))
            for r in [head, tail] where r.length > 0 {
                if active { s.addAttributes(muted, range: r) } else { s.addAttributes(Self.hidden, range: r) }
            }
            if !active {
                footnoteNumber(s, label, base: small)
                // A breath between the number and its words.
                s.addAttribute(.kern, value: MacTokens.space1, range: NSRange(location: NSMaxRange(label) - 1, length: 1))
            }
            styleInline(s, text, NSRange(location: content.location + note.words, length: content.length - note.words), active: active, base: small)
            return
        }

        // A code block is one card (Tauri's `pre`): the code on a tinted,
        // rounded block; its fence lines show only while the caret is in it.
        if let fence = fences.first(where: { NSIntersectionRange($0, line).length > 0 }) {
            styleCodeLine(s, text, line, content, fence: fence)
            return
        }

        // A line that is one embed reads as its card, in place: the note it
        // names, a video or audio file's player, a YouTube video that plays
        // in the note, an iframe behind Show. The caret on it (or the syntax
        // always shown) shows the line as typed, small and muted, over the card.
        if drawsCards, let block = lineCard(raw, at: line, in: text) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = blockGap
            if editingLine || marks == .show {
                p.paragraphSpacing = MacTokens.space2 + block.height + blockGap
                s.addAttributes([.font: MacTokens.mono(MacTokens.textXs), .foregroundColor: MacTokens.ns(.textMuted), .paragraphStyle: p, .macEmbed: block], range: line)
            } else {
                var hide = Self.hidden
                p.minimumLineHeight = block.height; p.maximumLineHeight = block.height
                p.paragraphSpacing = blockGap
                hide[.paragraphStyle] = p
                hide[.macEmbed] = block
                s.addAttributes(hide, range: line)
                if let item = NoteLine.onPage(content, in: text).item, let drawn = item.mark {
                    mark(s, drawn, content: content, line: line, in: text, top: MacTokens.space4)
                    if item.kind == .task { s.addAttribute(.macTask, value: content.location, range: item.marker) }
                }
            }
            return
        }

        // An X post saved as its Markdown (placed-capture.ts): the byline and
        // the quoted post are one soft card, as Tauri's link-cards.css.
        if let card = EditorSyntax.xCard(text, line, walks: xWalks) {
            styleXCardLine(s, text, content, line, raw: raw, card: card, active: active)
            return
        }

        // A GFM table: one grid, its columns lined up.
        if raw.contains("|"), tables.advance(text, line, active: marks == .show, on: tablePage(in: s)) {
            styleTableLine(s, text, content, line, tables, shown: marks == .show)
            return
        }

        // Blank line: the first one under a block is its break, drawn as the
        // block gap only; the others are empty lines that show (BlockGaps).
        // The one holding the caret shows too, whatever the syntax setting.
        if raw.trimmingCharacters(in: .whitespaces).isEmpty {
            if !editingLine, BlockGaps.isBreak(line, in: text) {
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = 0.01; p.maximumLineHeight = 0.01; p.paragraphSpacing = 0
                s.addAttribute(.paragraphStyle, value: p, range: line)
            } else if lead > 0 {
                // The caret of a paragraph about to be written stands where its words will.
                s.addAttribute(.paragraphStyle, value: paragraph(head: column.start), range: line)
            }
            return
        }

        // A line of pictures (one or several embeds, nothing else) is drawn
        // as the pictures, one under the other (Tauri's image nodes). They
        // are solid blocks (ImageAtoms): the caret never stops inside one,
        // so the syntax never shows; the line's one caret stop sits under
        // them, at its end.
        if marks != .show, let pictures = picturesLine(text, content, raw: raw) {
            var hide = Self.hidden
            hide[.paragraphStyle] = pictures.paragraph
            hide[.macImage] = pictures.embed
            s.addAttributes(hide, range: content)
            // The last character keeps the body's size: the caret after the
            // pictures is a line of text tall, not a hairline.
            s.addAttributes([.font: body, .foregroundColor: NSColor.clear], range: NSRange(location: NSMaxRange(content) - 1, length: 1))
            return
        }

        // `![](url)` of an X post or a YouTube video is the real thing
        // (Tauri's Preview look), drawn from the snapshot Tauri saved after
        // it; the caret on it shows the line as typed, the snapshot muted.
        // (A video in the editor itself is a card that plays, above.)
        if let preview = LinkLooks.preview(raw) {
            if !active, let post = MacPostEmbed.make(raw, column: columnWidth, indent: column.start, remote: previewsAllowed) {
                var attrs = Self.hidden
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = post.size.height; p.maximumLineHeight = post.size.height
                p.paragraphSpacing = blockGap; p.paragraphSpacingBefore = blockGap
                attrs[.paragraphStyle] = p
                attrs[.macPost] = post
                attrs[.macURL] = post.url
                s.addAttributes(attrs, range: content)
                return
            }
            if active, preview.comment != NSNotFound, preview.comment < content.length {
                let head = NSRange(location: content.location, length: preview.comment)
                styleInline(s, text, head, active: active, base: body)
                s.addAttributes([.font: MacTokens.mono(MacTokens.textXs), .foregroundColor: MacTokens.ns(.textMuted)],
                                range: NSRange(location: content.location + preview.comment, length: content.length - preview.comment))
                return
            }
        }

        // A link on a line of its own reads as a card (links-storage.md: the
        // bare address is the card look); the caret on it shows the address.
        // The card asks the page for its preview, so a private note keeps the link.
        if !active, previewsAllowed, let url = Self.cardURL(raw) {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = Self.cardHeight; p.maximumLineHeight = Self.cardHeight
            p.paragraphSpacing = blockGap; p.paragraphSpacingBefore = blockGap
            s.addAttributes([.foregroundColor: NSColor.clear, .paragraphStyle: p, .macCard: url, .macURL: url], range: content)
            return
        }

        // Headings, at the margin or in the text of an item.
        let read = NoteLine.onPage(content, in: text)
        if read.isTitle, let level = read.level {
            let isTitle = titleFromFirstHeading && level == 1 && line.location == Self.titleLine(text, after: frontmatter)?.location
            let font: NSFont
            if isTitle {
                let size = MacTokens.titleSize
                font = MacAppearance.noteFont(size, .semibold)
                s.addAttributes([.kern: -0.02 * size, .paragraphStyle: paragraph(after: MacTokens.space4 + titleGap, spacing: Self.headingGap), .macTitle: true], range: content)
            } else {
                font = Self.headingFont(level)
                s.addAttributes([.kern: MacTokens.trackingSnug * font.pointSize,
                                 .paragraphStyle: paragraph(head: column.start, before: MacTokens.space3, after: Self.headingGap, spacing: Self.headingGap)], range: content)
            }
            s.addAttribute(.font, value: font, range: content)
            styleHeadingWords(s, text, content, level, font, active: active)
            if !isTitle, hasSection(line, in: text) { markFold(s, line, level: font, in: text) }
            return
        }

        // Thematic break: Tauri's divider, a hairline across the column;
        // the caret on it shows the `---` as typed.
        if EditorSyntax.isRule(raw) {
            if active {
                s.addAttributes(muted, range: content)
            } else {
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = Self.ruleHeight; p.maximumLineHeight = Self.ruleHeight
                s.addAttributes([.foregroundColor: NSColor.clear, .paragraphStyle: p, .macRule: true], range: content)
            }
            return
        }

        // Quotes and callouts.
        if let marker = read.item?.marker, read.item?.kind == .quote {
            if let callout = EditorSyntax.callout(text, line) {
                styleCallout(s, text, line, content, raw: raw, read: read, marker: marker, callout: callout, active: active)
                return
            }
            s.addAttributes([.foregroundColor: MacTokens.ns(.textSecondary), .paragraphStyle: paragraph(head: column.start + MacTokens.space4, first: column.start + (active ? 0 : MacTokens.space4))], range: content)
            styleLead(s, marker, of: content, active: active, words: body)
            styleInline(s, text, NSRange(location: NSMaxRange(marker), length: content.length - marker.length), active: active, base: body)
            return
        }

        // Lists and tasks. A lone dash on the caret's line is one being typed.
        if let item = read.item, !(item.isBare && editingLine) {
            let marker = item.marker
            let textRange = NSRange(location: NSMaxRange(marker), length: content.length - marker.length)
            // Its words can be a title (`- ## Words`): it looks like one at
            // the margin, beside the item's own mark.
            let level = read.level, font = level.map(Self.headingFont)
            let isFirst = columns.line(at: line.location)?.isFirst == true
            func shape(first: CGFloat? = nil) -> NSParagraphStyle {
                guard font != nil else { return paragraph(head: column.words, first: first, after: gap(afterItem: line, in: text)) }
                return paragraph(head: column.words, first: first, before: isFirst ? 0 : MacTokens.space3, after: Self.headingGap, spacing: Self.headingGap)
            }
            let drawn = active ? nil : item.mark
            var style = shape(first: drawn == nil ? column.start : nil)
            if text.range(of: "\t", options: .literal, range: item.own).location != NSNotFound {
                // The tab after a mark ends where the words start.
                let tabbed = style.mutableCopy() as! NSMutableParagraphStyle
                let shut = drawn == nil ? item.own.location : NSMaxRange(marker)
                tabbed.tabStops = []
                tabbed.closeTabs(in: text.substring(with: NSRange(location: line.location, length: shut - line.location)))
                if drawn == nil { tabbed.tabStops.append(NSTextTab(textAlignment: .left, location: column.words)) }
                style = tabbed
            }
            s.addAttribute(.paragraphStyle, value: style, range: content)
            if let drawn {
                collapse(s, marker)
                mark(s, drawn, content: content, line: line, in: text, level: font ?? MacTokens.inter(Self.bodySize))
            } else {
                showMark(s, marker, room: column.words - column.start)
            }
            if let font { s.addAttributes([.font: font, .kern: MacTokens.trackingSnug * font.pointSize], range: textRange) }
            if let state = item.task, state.isClosed {
                // Tauri reads a done task muted, without a strike; a cancelled one is struck out.
                s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: textRange)
                if state == .cancelled { s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: textRange) }
            }
            if item.kind == .task {
                s.addAttribute(.macTask, value: content.location, range: marker)
            }
            guard let level, let font else { return styleInline(s, text, textRange, active: active, base: body) }
            styleHeadingWords(s, text, textRange, level, font, active: active)
            if item.kind == .bullet, Self.hasNested(line, text) { markFold(s, line, level: font, in: text) }
            return
        }

        // An item's own words, set in under it, stand under its first ones.
        if lead > 0 { s.addAttribute(.paragraphStyle, value: paragraph(head: column.start), range: content) }
        styleInline(s, text, content, active: active, base: body)
    }

    private static func headingFont(_ level: Int) -> NSFont {
        let size = [MacTokens.text2xl, MacTokens.textXl, MacTokens.textLg, MacTokens.textBase, MacTokens.textBase, MacTokens.textBase][level - 1]
        return MacAppearance.noteFont((size * MacAppearance.textScale).rounded(), .semibold)
    }

    /// Between a heading's lines, and under the last one.
    private static let headingGap = MacTokens.space1

    /// A heading's hashes, which `content` starts with, and its words.
    private func styleHeadingWords(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ level: Int, _ font: NSFont, active: Bool) {
        let marks = NSRange(location: content.location, length: level + 1)
        styleLead(s, marks, of: content, active: active, words: font)
        styleInline(s, text, NSRange(location: NSMaxRange(marks), length: content.length - marks.length), active: active, base: font)
    }

    /// The arrow after the words of `line`, which has something to fold under
    /// it. Zoomed into, it shows all of it.
    private func markFold(_ s: NSTextStorage, _ line: NSRange, level font: NSFont, in text: NSString) {
        guard zoom?.location != line.location else { return }
        s.addAttribute(.macFold, value: MacFoldMark(isShut: isShut(under: line, in: text), font: font), range: line)
    }

    /// A list line's drawn dot or box, where the line starts.
    private func mark(_ s: NSTextStorage, _ kind: NoteLine.Item.Mark, content: NSRange, line: NSRange, in text: NSString, top: CGFloat? = nil, level font: NSFont = MacTokens.inter(MacMarkdownStyler.bodySize)) {
        let foldable = kind == .bullet && Self.hasNested(line, text)
        let marker = MacListMarker(kind: kind, start: column(at: line.location).start,
                                   foldable: foldable, folded: foldable && isShut(under: line, in: text), top: top, font: font)
        s.addAttribute(.macMarker, value: marker, range: NSRange(location: content.location, length: 1))
    }

    // MARK: Line kinds

    static func trimmingNewline(_ line: NSRange, _ text: NSString) -> NSRange {
        var end = NSMaxRange(line)
        while end > line.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// A divider line's height: the hairline sits in its middle.
    static let ruleHeight: CGFloat = 24
}
