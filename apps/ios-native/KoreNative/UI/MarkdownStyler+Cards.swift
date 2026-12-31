import UIKit

/// The lines drawn as a card: an X post, a callout, a link, an embed, and the
/// blocks of several lines a widget stands for.
extension MarkdownStyler {
    /// A line of an X post card: no bullet, the byline's links quiet beside
    /// the name, the post's words as plain text (not a quote), all inside
    /// the card's padding.
    func styleCardLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ card: EditorSyntax.XCard, active: Bool) {
        // The post itself is closed: only the person's own words under it open.
        let active = active && line.location > NSMaxRange(card.post)
        let open = openWords.flatMap { $0.post == card.post.location ? $0 : nil }
        // Under a parent item the card starts where that item's words do.
        let inset = columns.item(at: card.item.location).start
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = inset + Tokens.space4
        p.headIndent = p.firstLineHeadIndent
        p.tailIndent = -Tokens.space4
        p.lineHeightMultiple = 1.15
        p.paragraphSpacing = 2
        if card.first { p.paragraphSpacingBefore = Tokens.space4 + Self.postMargin }
        if card.last { p.paragraphSpacing = Tokens.space4 + Self.postMargin }
        if content.length == 0 {
            p.minimumLineHeight = 8
            p.maximumLineHeight = 8
        }
        s.addAttribute(.koreCard, value: CardPart(first: card.first, last: card.last, inset: inset, marginAbove: Self.postMargin, dimmed: open != nil), range: line)
        if let field = open?.fields.first(where: { NSIntersectionRange($0.range, line).length > 0 }) {
            // Its field lies over the run's first line, as tall as the field;
            // the lines after it fold away.
            let height = line.location == field.range.location ? field.height : 0.01
            p.lineHeightMultiple = 0
            p.minimumLineHeight = height
            p.maximumLineHeight = height
            if !card.last { p.paragraphSpacing = 0 }
            s.addAttributes(hidden, range: line)
            s.addAttribute(.paragraphStyle, value: p, range: line)
            return
        }
        guard content.length > 0 else {
            s.addAttribute(.paragraphStyle, value: p, range: line)
            return
        }
        let lineText = text.substring(with: content)
        // Away from the caret the byline draws as X does: the face, the name
        // over the handle and the day, X's logo on the right.
        if card.first, let byline = XByline(lineText) {
            byline.isEditing = open != nil
            p.minimumLineHeight = XByline.height
            p.maximumLineHeight = XByline.height
            s.addAttribute(.paragraphStyle, value: p, range: line)
            s.addAttributes(hidden, range: content)
            s.addAttribute(.koreByline, value: byline, range: line)
            return
        }
        let read = NoteLine.onPage(content, in: text), heading = styleQuotedHeading(s, read, p, active: active)
        // A heading's or a bullet's marker is put away with the quote's; a task keeps its box as typed.
        if heading == nil, !styleQuotedBullet(s, read, line, p, step: 22), let item = read.item, item.kind != .number {
            marker(s, NSRange(location: content.location, length: item.own.location - content.location + min(2, item.own.length)), active: active)
        }
        s.addAttribute(.paragraphStyle, value: p, range: line)
        styleInline(s, lineText, content, active: active, inCard: true, linkFont: heading)
        // Links in a post read as links: underlined, as Tauri's card.
        s.enumerateAttribute(.koreURL, in: content) { value, range, _ in
            if value != nil { s.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Tokens.accentMark], range: range) }
        }
        guard card.first else { return }
        // The byline: the name in ink, the handle, day and pill quiet.
        let pairs = InlinePairs(in: content, of: text)
        for label in (pairs.links + pairs.names).map(\.words) {
            // Leave what is hidden (a day's chip) hidden.
            guard (s.attribute(.foregroundColor, at: label.location, effectiveRange: nil) as? UIColor) != .clear else { continue }
            s.addAttributes([.foregroundColor: Tokens.textMuted, .font: Tokens.inter(Tokens.bodySize - 2)], range: label)
        }
    }

    // MARK: Callouts

    static let calloutIconSize: CGFloat = 18
    /// Tauri's `0.6em` around a quote or callout (and a callout's padding).
    static var blockMargin: CGFloat { (Tokens.bodySize * 0.6).rounded() }

    /// The room above and below an X post's card, outside it: two posts in
    /// a row stand `space3` apart, as on the Mac (`MacBlock.outer`).
    static let postMargin = Tokens.space3 / 2

    /// The kind's ink.
    static func calloutTone(_ kind: String) -> UIColor {
        switch kind {
        // Tauri's callouts.css: the accent for note, info and todo, the
        // status inks, and a category hue for the rest.
        case "abstract", "tip": Tokens.cyan
        case "success": Tokens.success
        case "question": Tokens.amber
        case "warning": Tokens.warning
        case "failure", "danger", "bug": Tokens.destructive
        case "example": Tokens.purple
        case "quote": Tokens.coolgray
        default: Tokens.accent
        }
    }

    static let calloutIcons = SlashCommand.calloutIcons

    /// A line of an Obsidian callout (`> [!note] Title`): the whole callout
    /// one soft card tinted by its kind (no side bar), the title line led by
    /// the kind's icon in its ink, the body plain text. A callout with no
    /// title shows the kind's name, as Obsidian does.
    func styleCalloutLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ callout: (block: NSRange, kind: String, first: Bool, last: Bool), active: Bool) {
        let tone = Self.calloutTone(callout.kind)
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = Tokens.space4 + (callout.first ? Self.calloutIconSize + Tokens.space2 : 0)
        p.headIndent = Tokens.space4
        p.tailIndent = -Tokens.space4
        p.lineHeightMultiple = 1.15
        p.paragraphSpacing = 2
        // Tauri's 0.6em padding inside and 0.6em margin outside, 1em
        // (space4) at the sides.
        if callout.first { p.paragraphSpacingBefore = Self.blockMargin * 2 }
        if callout.last { p.paragraphSpacing = Self.blockMargin * 2 }
        let lineText = text.substring(with: content)
        let read = NoteLine.onPage(content, in: text)
        let heading = callout.first ? nil : styleQuotedHeading(s, read, p, active: active)
        let listed = !callout.first && heading == nil && !active && styleQuotedBullet(s, read, line, p, step: listStep)
        s.addAttribute(.paragraphStyle, value: p, range: line)
        let local = NSRange(location: 0, length: content.length)
        var label: String?
        if callout.first, let m = EditorSyntax.calloutHead.firstMatch(in: lineText, range: local) {
            let title = m.range(at: 3)
            let syntax = NSRange(location: content.location, length: title.location)
            if title.length > 0 {
                // The title's own ink and face first: what the inline pass
                // hides (a date's link, brackets, stars) has to stay hidden.
                marker(s, syntax, active: active)
                s.addAttributes([.foregroundColor: tone, .font: Tokens.prose(Tokens.bodySize, .semibold)], range: NSRange(location: content.location + title.location, length: title.length))
                styleInline(s, lineText, content, active: active, linkWeight: .semibold)
            } else if active {
                s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: syntax)
            } else {
                // The syntax keeps its room, unseen, so the line keeps its
                // height; the kind's name is drawn over it.
                s.addAttribute(.foregroundColor, value: UIColor.clear, range: syntax)
                label = callout.kind.prefix(1).uppercased() + callout.kind.dropFirst()
            }
        } else {
            if heading == nil, !listed, let item = read.item { marker(s, item.marker, active: active) }
            styleInline(s, lineText, content, active: active, linkFont: heading)
        }
        let part = CardPart(first: callout.first, last: callout.last, tone: tone, icon: callout.first ? Self.calloutIcons[callout.kind] : nil, label: label, marginAbove: Self.blockMargin)
        s.addAttribute(.koreCard, value: part, range: line)
    }

    /// A paragraph that is nothing but a web link draws as a card for that
    /// page or post above its line (Tauri's link-card-plugin); the link
    /// itself shows only on the caret's line.
    @discardableResult
    func styleLinkCard(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool, indent: CGFloat = 0) -> Bool {
        // A bare URL is its card; `![](url)` of a video or a post is the real thing.
        let found: (url: String, layout: EmbedSyntax.Layout)
        if let url = EditorSyntax.cardURL(lineText) {
            found = (url, .card)
        } else if let preview = LinkLooks.preview(lineText) {
            if preview.comment != NSNotFound { LinkPreviews.shared.seed(preview.url, snapshot: lineText) }
            found = (preview.url, .large)
        } else {
            return false
        }
        guard previewsAllowed, let preview = LinkPreviews.shared.preview(found.url) else { return false }
        let moments = preview.kind == .video && found.layout == .large
            ? LinkIDs.youtube(found.url).map { LinkLooks.moments(in: s.string, id: $0) } ?? [] : []
        // The fragment already starts at a list's indent: the card is drawn
        // from there, as wide as the room left.
        // A post preview draws its saved snapshot (the date, every photo, the quoted post).
        let post = preview.kind == .post && found.layout == .large ? PostSnapshot.of(line: lineText, url: found.url) : nil
        let card = LinkCard(url: found.url, preview: preview, width: contentWidth - indent, indent: 0, layout: found.layout, moments: moments, post: post)
        if !active { s.addAttributes(hidden, range: line) }
        // Tauri's saved snapshot stays out of the way while the line is edited.
        if active, case let lineString = (s.string as NSString).substring(with: line) as NSString, case let open = lineString.range(of: "<!--"), open.location != NSNotFound {
            s.addAttributes([.font: Tokens.inter(9), .foregroundColor: Tokens.textMuted], range: NSRange(location: line.location + open.location, length: lineString.length - open.location))
        }
        let current = s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle ?? paragraph
        // Off the caret's line a list item's own line folds away under its
        // card (its minimum height would leave a blank line).
        let base: NSParagraphStyle = {
            guard !active, indent > 0 else { return current }
            let folded = collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
            folded.firstLineHeadIndent = current.firstLineHeadIndent
            folded.headIndent = current.headIndent
            folded.paragraphSpacing = current.paragraphSpacing
            return folded
        }()
        let p = base.mutableCopy() as! NSMutableParagraphStyle
        p.paragraphSpacingBefore += card.size.height + Tokens.space1 + Tokens.space2
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreLinkCard, value: card, range: line)
        return true
    }

    // MARK: Cards

    /// Room above the paragraph for the card, and the card on the paragraph
    /// (the fragment draws it there).
    private func attach(_ block: EmbedBlock, _ s: NSTextStorage, _ line: NSRange, collapsed: Bool) {
        let base = collapsed ? collapsedParagraph : ((s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle) ?? paragraph)
        let p = base.mutableCopy() as! NSMutableParagraphStyle
        p.paragraphSpacingBefore += block.size.height + Tokens.space1 + Tokens.space2
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreBlock, value: block, range: line)
    }

    func collapse(_ s: NSTextStorage, _ line: NSRange) {
        s.addAttributes(hidden, range: line)
        s.addAttribute(.paragraphStyle, value: collapsedParagraph, range: line)
    }

    /// Fences with the same text are cards of their own: "" for the first,
    /// then "#1", "#2" (the Mac's `twin(of:in:)`).
    private func twinSuffix(_ widget: Widget, in text: NSString) -> String {
        // The note's last fence may end without its newline.
        let above = blocks.widgets.filter { $0.range.location < widget.range.location && abs($0.range.length - widget.range.length) <= 2 }
        guard !above.isEmpty else { return "" }
        func typed(_ range: NSRange) -> String { text.substring(with: range).trimmingCharacters(in: .newlines) }
        let own = typed(widget.range)
        let count = above.filter { typed($0.range) == own }.count
        return count == 0 ? "" : "#\(count)"
    }

    /// A line of a fence that stands as a card: the card on its first line,
    /// every line folded away until the caret goes in. False when the lines
    /// read as ordinary text.
    func styleWidget(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ widget: Widget) -> Bool {
        let caretInside = caret.map { widget.range.holds(caret: $0, in: text) } ?? false
        let first = line.location == widget.range.location
        lazy var twin = twinSuffix(widget, in: text)
        var block: EmbedBlock?
        var linkCard: LinkCard?
        switch widget.kind {
        case .mermaid(let source):
            let key = "m:\(source.hashValue)" + twin
            if first { block = EmbedBlock(.web(WebSpec(key: key, source: .mermaid(source), height: embeds.height(key) ?? 200)), width: contentWidth) }
        case .math(let source):
            // Only its source while it is written: a web view a key would follow.
            if caretInside { return false }
            let key = "x:\(source.hashValue)" + twin
            if first { block = EmbedBlock(.web(WebSpec(key: key, source: .math(source), height: embeds.height(key) ?? 80)), width: contentWidth) }
        case .collection(let fence):
            let key = "c:\(fence.body.hashValue)" + twin
            if first { block = EmbedBlock(.web(WebSpec(key: key, source: .collection(fence), height: embeds.height(key) ?? 240)), width: contentWidth) }
        case .embed where !previewsAllowed:
            // A private note sends nothing out (embedded-media.tsx): a lock row.
            if first { block = EmbedBlock(.placeholder(icon: "Lock", title: "Private note", caption: "Remote embeds are disabled for private notes.", tap: nil), width: contentWidth) }
        case .embed(.url(let url, let layout)):
            // The page's card; until its preview arrives (or when it never
            // does) a compact row naming the address, as Tauri's.
            if first {
                if let preview = LinkPreviews.shared.preview(url) {
                    linkCard = LinkCard(url: url, preview: preview, width: contentWidth, indent: 0, layout: layout)
                } else {
                    block = EmbedBlock(.placeholder(icon: "Globe", title: LinkLooks.readable(url), caption: "Link", tap: .web(url)), width: contentWidth)
                }
            }
        case .embed(.html(let html)):
            let key = "h:\(html.hashValue)" + twin
            if first {
                let row = EmbedBlock(.placeholder(icon: "Layers", title: "HTML embed", caption: "Runs in a sandboxed frame. Nothing loads until you show it.", tap: .show(key)), width: contentWidth)
                // Shown, the row stays until its page is measured.
                let height = embeds.height(key)
                block = embeds.isShown(key)
                    ? EmbedBlock(.web(WebSpec(key: key, source: .html(html), height: height ?? row.size.height)), width: contentWidth, waiting: height == nil ? row : nil)
                    : row
            }
        }
        if caretInside {
            s.addAttributes([.font: Tokens.mono(15), .foregroundColor: Tokens.textSecondary], range: line)
        } else {
            collapse(s, line)
        }
        if let block { attach(block, s, line, collapsed: !caretInside) }
        if let linkCard {
            let base = caretInside ? ((s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle) ?? paragraph) : collapsedParagraph
            let p = base.mutableCopy() as! NSMutableParagraphStyle
            p.paragraphSpacingBefore += linkCard.size.height + Tokens.space1 + Tokens.space2
            s.addAttribute(.paragraphStyle, value: p, range: line)
            s.addAttribute(.koreLinkCard, value: linkCard, range: line)
        }
        return true
    }

    /// A paragraph that is one embedded note, one attached file or one
    /// pasted iframe draws as that card; its syntax shows only on the
    /// caret's line.
    func styleEmbedLine(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool) -> Bool {
        guard lineText.contains("![") || lineText.contains("<iframe") else { return false }
        let block: EmbedBlock
        if let base = EmbedSyntax.baseEmbed(lineText) {
            let key = "b:\(base.target)#\(base.view ?? "")"
            block = EmbedBlock(.web(WebSpec(key: key, source: .base(base.target, view: base.view), height: embeds.height(key) ?? 200)), width: contentWidth)
        } else if let embed = EmbedSyntax.noteEmbed(lineText) {
            block = EmbedBlock(.note(embeds.note(embed), target: embed.target, heading: embed.heading), width: contentWidth)
        } else if let embed = EmbedSyntax.fileEmbed(lineText) {
            let file = embed.path, name = embed.name
            switch VaultMedia.kind(file) {
            case .video?, .audio?:
                let video = VaultMedia.kind(file) == .video
                let key = "m:\(file)"
                if let url = images?.fileURL(file) {
                    let height = video ? (embeds.height(key) ?? (contentWidth * 9 / 16).rounded()) : MediaCard.audioHeight
                    block = EmbedBlock(.web(WebSpec(key: key, source: .media(url, video: video, title: name), height: height)), width: contentWidth)
                } else {
                    block = EmbedBlock(.file(name), width: contentWidth)
                }
            case .pdf?:
                block = EmbedBlock(.pdf(title: VaultMedia.pdfName(name), file: file, stage: images?.pdfUndrawable(file) != true), width: contentWidth)
            case nil:
                block = EmbedBlock(.file(name), width: contentWidth)
            }
        } else if let frame = EmbedSyntax.iframe(lineText) {
            let key = "i:\(frame.url)"
            if embeds.isShown(key) {
                block = EmbedBlock(.web(WebSpec(key: key, source: .page(frame), height: frame.height(in: contentWidth))), width: contentWidth)
            } else {
                block = EmbedBlock(.placeholder(icon: "Globe", title: frame.name, caption: "Embedded page. Nothing loads until you open it.", tap: .show(key)), width: contentWidth)
            }
        } else {
            return false
        }
        if active {
            s.addAttributes([.foregroundColor: Tokens.textMuted, .font: Tokens.inter(13), .kern: 0], range: line)
        } else {
            s.addAttributes(hidden, range: line)
        }
        attach(block, s, line, collapsed: false)
        return true
    }

    /// A line's block id (`^abc123`) stays out of sight, as every block id in
    /// Kore; on the caret's line it reads muted. A page's never shows.
    func hideBlockId(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, active: Bool) {
        guard content.length > 0 else { return }
        let lineText = text.substring(with: content)
        guard lineText.contains("^"), let tail = BlockIds.hiddenTail(lineText) else { return }
        let range = NSRange(location: content.location + tail.start, length: content.length - tail.start)
        if active, PageBlocks.hiddenMark(in: lineText) == nil {
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: range)
        } else {
            s.addAttributes(hidden, range: range)
        }
    }

    // MARK: Multi-line blocks

    /// The line that wears an agent's mark for `line`: its own, and the first
    /// of the callout, the table or the fence it is in, which reads as one piece
    /// (`corner`). A card has only its first. Nil for a line the page does not show.
    func markedLine(for line: NSRange, in text: NSString, unseen: [NSRange]) -> (line: NSRange, corner: NSRange?)? {
        guard !unseen.holds(line.location), !NoteMarks.isCommentLine(text.substring(with: line).trimmingCharacters(in: .newlines)) else { return nil }
        guard let piece = self.piece(at: line, in: text) else { return (line, nil) }
        let corner = text.lineRange(for: NSRange(location: piece.range.location, length: 0))
        return (piece.isCard ? corner : line, corner)
    }

    /// The closed page that stands for the line at `location`, the outermost one.
    func closedPage(over location: Int, in text: NSString) -> HeadingFolds.Section? {
        foldableSections(text).first { $0.isPage && $0.isFolded(folded) && NSLocationInRange(location, $0.whole) }
    }

    /// The card, the callout, the table or the fence `line` is in.
    func piece(at line: NSRange, in text: NSString) -> (range: NSRange, isCard: Bool)? {
        let card = blocks.widgets.first { NSLocationInRange(line.location, $0.range) }?.range ?? closedPage(over: line.location, in: text)?.whole
        if let card { return (card, true) }
        return BlockModel.whole(at: line, in: text, fences: fences(in: text)).map { ($0, false) }
    }

    /// A fence that draws as a card: its lines and what it is.
    struct Widget {
        enum Kind {
            case mermaid(String)
            case math(String)
            case embed(EmbedSyntax.Embed)
            case collection(CollectionFence)
        }
        var range: NSRange
        var kind: Kind
    }

    struct Blocks {
        var frontmatter: NSRange?
        var fences: [NSRange]
        var widgets: [Widget]

        /// `range` grown to the whole of every card it touches (a diagram,
        /// an embed): one is drawn from all of its lines.
        func whole(_ range: NSRange) -> NSRange {
            widgets.map(\.range).filter { NSIntersectionRange($0, range).length > 0 }.reduce(range) { NSUnionRange($0, $1) }
        }

        /// `r` after an edit of `delta` characters at `location`.
        static func moved(_ r: NSRange, at location: Int, by delta: Int) -> NSRange {
            if delta == 0 { return r }
            if r.location >= location { return NSRange(location: r.location + delta, length: r.length) }
            // A block's range ends after its last newline: an edit right at
            // its end is on the next line, never inside (inserting `1. ` on
            // the line under the properties folded that line into them).
            if NSMaxRange(r) > location { return NSRange(location: r.location, length: max(0, r.length + delta)) }
            return r
        }

        /// Moves the cached ranges with an edit of `delta` characters at `location`.
        mutating func shift(at location: Int, by delta: Int) {
            guard delta != 0 else { return }
            frontmatter = frontmatter.map { Self.moved($0, at: location, by: delta) }
            fences = fences.map { Self.moved($0, at: location, by: delta) }
            for i in widgets.indices { widgets[i].range = Self.moved(widgets[i].range, at: location, by: delta) }
        }
    }

    static func blockRanges(_ text: NSString) -> Blocks {
        let (frontmatter, fences) = BlockModel.protectedRanges(text)
        return Blocks(frontmatter: frontmatter, fences: fences, widgets: fences.compactMap { fenceWidget(text, $0) })
    }

    /// A closed ` ```mermaid ` or ` ```math `, or a well-formed ` ```embed ` fence is a card.
    private static func fenceWidget(_ text: NSString, _ fence: NSRange) -> Widget? {
        // At the margin: one in a list item shows its source.
        guard text.character(at: fence.location) == 96, BlockModel.isClosed(fence, in: text) else { return nil }
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        let closer = text.lineRange(for: NSRange(location: NSMaxRange(fence) - 1, length: 0))
        let head = text.substring(with: trimmedLine(text, opener))
        let body = text.substring(with: NSRange(location: NSMaxRange(opener), length: closer.location - NSMaxRange(opener)))
        if EmbedSyntax.isMermaidFence(head) { return Widget(range: fence, kind: .mermaid(body)) }
        // An empty formula keeps its source in view, as in Tauri.
        if EmbedSyntax.isMathFence(head), !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return Widget(range: fence, kind: .math(body)) }
        if head.trimmingCharacters(in: .whitespaces) == "```collection", let collection = CollectionFence.parse(body) {
            return Widget(range: fence, kind: .collection(collection))
        }
        if head.trimmingCharacters(in: .whitespaces) == "```embed", let embed = EmbedSyntax.embedFence(body) {
            return Widget(range: fence, kind: .embed(embed))
        }
        return nil
    }

    static func trimmedLine(_ text: NSString, _ line: NSRange) -> NSRange {
        var length = line.length
        while length > 0 {
            let c = text.character(at: line.location + length - 1)
            if c == 10 || c == 13 { length -= 1 } else { break }
        }
        return NSRange(location: line.location, length: length)
    }
}
