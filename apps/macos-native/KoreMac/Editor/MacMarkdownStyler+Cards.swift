import AppKit

/// The lines drawn as a card: a fence or an embed that is not code, an X post,
/// a callout.
extension MacMarkdownStyler {
    /// What a fence stands for when it is not code: the live card of a
    /// ` ```collection ` (its notes), a closed ` ```mermaid ` (Pele's drawing),
    /// a ` ```math ` with a formula in it (KaTeX's, as Tauri: an empty one
    /// stays code) or an ` ```embed ` of raw HTML; the drawn card of an
    /// ` ```embed ` of one link. A private note's embed is a lock row
    /// (embedded-media.tsx). nil for other code. A web card keeps the height
    /// it measured last.
    func face(_ fence: NSRange, _ text: NSString) -> FenceFace? {
        guard drawsCards, NSMaxRange(fence) <= text.length, BlockModel.isClosed(fence, in: text) else { return nil }
        var lines = text.substring(with: fence).components(separatedBy: "\n")
        guard let opener = lines.first?.trimmingCharacters(in: .whitespaces) else { return nil }
        lines.removeFirst()
        if let last = lines.last?.trimmingCharacters(in: .whitespaces), last.isEmpty { lines.removeLast() }
        lines.removeLast()
        let body = lines.joined(separator: "\n")
        lazy var twin = self.twin(of: fence, in: text)
        if opener == "```collection" || opener == "~~~collection" {
            guard let parsed = CollectionFence.parse(body) else { return nil }
            return .card(card(.collection(parsed), body, twin: twin) { embedHeight?(parsed) ?? MacEmbedBlock.height(rows: MacEmbedBlock.preview) })
        }
        if EmbedSyntax.isMermaidFence(opener) {
            return .card(card(.diagram, body, twin: twin) { MacWebCard.diagramHeight })
        }
        if EmbedSyntax.isMathFence(opener), !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .card(card(.math, body, twin: twin) { MacWebCard.formulaHeight })
        }
        guard opener == "```embed", let embed = EmbedSyntax.embedFence(body) else { return nil }
        guard previewsAllowed else { return .card(card(.locked, body, twin: twin) { MacEmbedBlock.noticeHeight }) }
        switch embed {
        case .url(let url, let layout):
            return .link(url, large: layout == .large)
        case .html(let html):
            return .card(card(.html, html, twin: twin) { MacEmbedBlock.noticeHeight })
        }
    }

    /// What a fence reads as when it is not code: a live card laid over its
    /// line, or a link's drawn card (the bare-address card's fragment).
    enum FenceFace {
        case card(MacEmbedBlock)
        case link(String, large: Bool)
    }

    /// A line that is one embed and nothing else, by what it shows: two
    /// lines showing the same thing are equal, and each has a card of its own.
    enum LineEmbed: Equatable {
        case note(EmbedSyntax.NoteEmbed)
        /// A video, audio or PDF file in the vault, as its line names it.
        case media(EmbedSyntax.FileEmbed, VaultMedia.Kind)
        /// A YouTube Preview, by the video's id.
        case video(String)
        /// A pasted `<iframe>` of an https page.
        case page(EmbedSyntax.Iframe)

        /// What every line that shows it holds.
        var mark: String { if case .page = self { "<" } else { "![" } }

        init?(_ raw: String) {
            guard raw.contains("![") || raw.contains("<") else { return nil }
            let words = MacMarkdownStyler.words(of: raw)
            if let frame = EmbedSyntax.iframe(words) {
                self = .page(frame)
            } else if let embed = EmbedSyntax.noteEmbed(raw) {
                self = .note(embed)
            } else if let file = EmbedSyntax.fileEmbed(words), let kind = VaultMedia.kind(file.path) {
                self = .media(file, kind)
            } else if let url = LinkLooks.preview(words)?.url, let id = LinkIDs.youtube(url) {
                self = .video(id)
            } else {
                return nil
            }
        }
    }

    /// A line's words after its list or quote marker.
    private static func words(of raw: String) -> String {
        NoteLine.onPage(raw).item.map { (raw as NSString).substring(from: NSMaxRange($0.marker)) } ?? raw
    }

    /// Where the item on the line at `location` starts on the page, and its
    /// words. An open page's lines start at its margin.
    func column(at location: Int) -> (start: CGFloat, words: CGFloat) {
        let place = columns.item(at: location)
        let margin = zoomed.map { location > $0.root.location ? columns.item(at: $0.root.location).words : columns.item(at: $0.root.location).start } ?? 0
        let start = max(0, place.start - margin)
        return (start, start + place.words - place.start)
    }

    /// Where the words of `line`, which reads `raw`, start in the column.
    private func indent(of raw: String, at line: NSRange) -> CGFloat {
        let column = self.column(at: line.location), item = NoteLine.onPage(raw).item
        return item == nil ? column.start : item?.kind == .quote ? column.start + MacTokens.space4 : column.words
    }

    /// How many lines before `end` are `embed`.
    func twins(of embed: LineEmbed, before end: Int, in text: NSString) -> Int {
        var count = 0, from = 0
        while from < end {
            let found = text.range(of: embed.mark, options: .literal, range: NSRange(location: from, length: end - from))
            guard found.location != NSNotFound else { break }
            let line = text.paragraphRange(for: found)
            if LineEmbed(text.substring(with: Self.trimmingNewline(line, text))) == embed { count += 1 }
            from = NSMaxRange(line)
        }
        return count
    }

    /// The card a line that is one embed stands for, at the height it
    /// measured last. A player may be a list item's or a quote's. nil for any
    /// other line, a file that is not in the vault, a video with nothing to
    /// show yet, and a saved post's or a callout's lines (one card already).
    func lineCard(_ raw: String, at line: NSRange, in text: NSString) -> MacEmbedBlock? {
        guard let embed = LineEmbed(raw) else { return nil }
        lazy var twin = twins(of: embed, before: line.location, in: text)
        if case .note(let note) = embed {
            guard marks != .show else { return nil }
            return card(.note(note), note.target + "#" + (note.heading ?? ""), twin: twin) { MacNoteEmbedCard.startHeight }
        }
        guard EditorSyntax.xCard(text, line, walks: xWalks) == nil,
              EditorSyntax.callout(text, line) == nil,
              let block = player(embed, Self.words(of: raw), width: columnWidth - indent(of: raw, at: line), twin: twin, in: text) else { return nil }
        block.indent = indent(of: raw, at: line)
        return block
    }

    /// The card of a line's file, video or iframe, made once and kept.
    private func player(_ embed: LineEmbed, _ words: String, width: CGFloat, twin: Int, in text: NSString) -> MacEmbedBlock? {
        switch embed {
        case .note:
            return nil
        case .media(let file, let kind):
            guard let url = imageURL?(file.path) else { return nil }
            if kind == .pdf { return card(.pdf(url, file), file.path + "|" + file.name, twin: twin) { MacPDFCard.height } }
            return card(.media(url, kind, name: file.name), file.path + "|" + file.name, twin: twin) { MacMediaCard.startHeight(kind, width: width) }
        case .video(let id):
            guard let url = LinkLooks.preview(words)?.url, let video = VideoSnapshot.of(line: words, url: url, remote: previewsAllowed) else { return nil }
            let source = MacVideoPreview.Source(url: url, video: video, remote: previewsAllowed)
            let made = MacVideoPreview(source)
            let block = card(.video(made), id, twin: twin) { MacVideoCard.startHeight(width: width) }
            // One already drawn hears of its moments a beat after typing (`refreshMoments`).
            if block.video === made { made.moments = LinkLooks.moments(in: text as String, id: id) } else { block.video?.source = source }
            return block
        case .page(let frame):
            // Nothing is asked before Show, so a private note has it too (iframe-cards.tsx).
            let block = card(.page(frame), words, twin: twin) { MacEmbedBlock.noticeHeight }
            if block.isShownPage { block.height = frame.height(in: width) }
            return block
        }
    }

    /// Words typed on a saved moment show on its video's chip a beat later.
    func refreshMoments(in storage: NSTextStorage) {
        let previews = embeds.values.compactMap(\.video)
        guard !previews.isEmpty else { return }
        let moments = LinkLooks.moments(in: storage.string)
        previews.forEach { $0.moments = moments[$0.id] ?? [] }
    }

    /// How many fences above `fence` hold the same text: each has its own card.
    private func twin(of fence: NSRange, in text: NSString) -> Int {
        // The note's last fence may end without its newline.
        let above = fences.filter { $0.location < fence.location && abs($0.length - fence.length) <= 2 }
        guard !above.isEmpty else { return 0 }
        func typed(_ range: NSRange) -> String { text.substring(with: range).trimmingCharacters(in: .newlines) }
        let own = typed(fence)
        return above.filter { typed($0) == own }.count
    }

    /// The card already made for `kind` and `body`; else a new one, at the height its drawing measured last (`MacEmbedBlock.measured`)
    /// or `height`.
    func card(_ kind: MacEmbedBlock.Kind, _ body: String, twin: Int = 0, height: () -> CGFloat) -> MacEmbedBlock {
        let key = MacEmbedBlock.key(kind, body), slot = "\(twin):" + key
        if let known = embeds[slot] { return known }
        let made = MacEmbedBlock(body: body, kind: kind, height: MacEmbedBlock.measured[key] ?? height())
        embeds[slot] = made
        return made
    }

    /// A web card measured its drawing: its fence's line takes that room.
    /// The block keeps its identity, so the card on screen only grows.
    func embedMeasured(_ block: MacEmbedBlock, height: CGFloat, in storage: NSTextStorage) {
        guard abs(block.height - height) >= 0.5 else { return }
        block.height = height
        let text = storage.string as NSString
        // The lines holding the card: a fence's whole block, or its one line.
        var held: [NSRange] = []
        storage.enumerateAttribute(.macEmbed, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard (value as? MacEmbedBlock) === block else { return }
            held.append(block.isLine ? text.paragraphRange(for: range) : fences.first { NSLocationInRange(range.location, $0) } ?? range)
        }
        guard !held.isEmpty else { return }
        storage.beginEditing()
        held.forEach { style(storage, in: $0) }
        storage.endEditing()
    }

    // MARK: X posts

    /// The room after a list item: the list's own, or a block's when an X
    /// post's card is the very next line, which stands as far off as under
    /// any words. An empty line between has its own room: were the post
    /// counted over it, a letter typed there would move the post.
    func gap(afterItem line: NSRange, in text: NSString) -> CGFloat {
        let next = NSMaxRange(line)
        guard next < text.length else { return itemGap }
        let below = text.lineRange(for: NSRange(location: next, length: 0))
        return EditorSyntax.xCard(text, below, walks: xWalks) == nil ? itemGap : blockGap
    }

    /// A line of an X post card (the iPhone's styleCardLine): no bullet, the
    /// byline drawn as X does away from the caret, the post's words plain
    /// (not a quote) and its pictures drawn, all inside the card's padding.
    func styleXCardLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
                                raw: String, card: EditorSyntax.XCard, active: Bool) {
        // The post itself is closed: only the person's own words under it open.
        let active = active && line.location > NSMaxRange(card.post)
        let open = openWords.flatMap { $0.post == card.post.location ? $0 : nil }
        // Under a parent item the card starts where that item's words do.
        let inset = column(at: card.item.location).start
        let pad = MacBlock.padding
        let block = MacBlock(kind: MacBlock.post, first: card.first, last: card.last, inset: inset)
        block.isEditing = open != nil
        let before = card.first ? MacBlock.outer + MacBlock.postPad : 0
        let after = card.last ? MacBlock.outer + MacBlock.postPad : 4
        func style(height: CGFloat? = nil) -> NSParagraphStyle {
            let p = paragraph(head: inset + pad, before: before, after: after).mutableCopy() as! NSMutableParagraphStyle
            p.tailIndent = -pad
            if let height { p.minimumLineHeight = height; p.maximumLineHeight = height; p.lineSpacing = 0 }
            return p
        }
        if let field = open?.fields.first(where: { NSIntersectionRange($0.range, line).length > 0 }) {
            // Its field lies over the run's first line, as tall as the field;
            // the lines after it fold away.
            let isFirst = line.location == field.range.location
            let fold = style(height: isFirst ? field.height : 0.01).mutableCopy() as! NSMutableParagraphStyle
            if !card.last { fold.paragraphSpacing = 0 }
            var hide = Self.hidden
            hide[.paragraphStyle] = fold
            hide[.macBlock] = block
            s.addAttributes(hide, range: line)
            return
        }
        let item = NoteLine.onPage(content, in: text).item, quote = item?.kind == .quote ? item?.marker : nil
        let words = quote.map { (raw as NSString).substring(from: $0.length) } ?? raw
        // A blank line or a bare `>`: the gap between the post's paragraphs.
        if words.trimmingCharacters(in: .whitespaces).isEmpty {
            var hide = Self.hidden
            hide[.paragraphStyle] = style(height: 8)
            hide[.macBlock] = block
            s.addAttributes(hide, range: line)
            return
        }
        // The byline is X's: the face, the name over the handle and the day,
        // X's logo on the right.
        if card.first, let parts = EditorSyntax.xBylineParts(raw) {
            block.byline = MacXByline(parts, avatar: parts.avatar.flatMap { imageURL?($0) })
            var hide = Self.hidden
            hide[.paragraphStyle] = style(height: MacXByline.height)
            hide[.macBlock] = block
            s.addAttributes(hide, range: line)
            return
        }
        let marker = NSRange(location: content.location, length: quote?.length ?? 0)
        let rest = NSRange(location: NSMaxRange(marker), length: content.length - marker.length)
        // A picture of the post, as wide as the card lets it be.
        if !active, quote != nil, let atoms = ImageAtoms.pictureLine(at: 0, in: words as NSString)?.atoms, atoms.count == 1, let atom = atoms.first,
           let url = imageURL?(atom.source), let natural = MacImages.shared.size(url) {
            let size = MacImages.fitted(natural, width: atom.width, column: max(1, columnWidth - inset - 2 * pad))
            var attrs = Self.hidden
            attrs[.paragraphStyle] = style(height: size.height)
            attrs[.macBlock] = block
            attrs[.macImage] = MacImageEmbed(inLine: MacImageEmbed.Picture(url: url, size: size, offset: 0, length: 0, source: atom.source))
            s.addAttributes(attrs, range: content)
            return
        }
        s.addAttributes([.paragraphStyle: style(), .macBlock: block], range: line)
        if card.first, let bullet = item?.marker {
            // The byline as typed: its bullet muted, its words inline.
            s.addAttributes(muted, range: bullet)
            styleInline(s, text, NSRange(location: NSMaxRange(bullet), length: content.length - bullet.length), active: active, base: body)
            return
        }
        if marker.length > 0 {
            if active { s.addAttributes(muted, range: marker) } else { collapse(s, marker) }
        }
        styleInline(s, text, rest, active: active, base: body)
    }

    // MARK: Callouts

    /// A tinted block, round on every corner, no stripe (PR #980): the kind's
    /// colour at 9% behind it, its icon and title in that colour.
    func styleCallout(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ content: NSRange, raw: String, read: NoteLine, marker: NSRange, callout: (block: NSRange, kind: String, first: Bool, last: Bool), active: Bool) {
        let inset = MacBlock.padding
        // Folded, the title is the block's last line and closes it.
        let shut = callout.first ? calloutFold(at: line.location, in: text).map { isShut($0, in: text) } : nil
        let block = MacBlock(kind: callout.kind, first: callout.first, last: callout.last || shut == true)
        block.isShut = shut
        // TextKit keeps the room between lines above each line's letters, so
        // the title already has it and the last line gets the whole inset.
        let p = paragraph(head: inset, first: inset + (callout.first ? MacBlock.iconWidth : 0),
                          before: callout.first ? MacBlock.outer + max(0, MacBlock.inner - lineSpacing) : 0,
                          after: block.last ? MacBlock.outer + MacBlock.inner : 0)
        let style = (p.mutableCopy() as! NSMutableParagraphStyle)
        style.tailIndent = -inset - (shut == nil ? 0 : MacBlock.iconWidth)
        // A list line inside the callout (`> - item`, `> 1. item`): a bullet
        // or its number in the list column, as Tauri draws it.
        let listed = callout.first ? nil : read.quoted?.item.flatMap { $0.kind == .bullet || $0.kind == .number ? $0 : nil }
        let start = inset + CGFloat(listed.map { ListColumns.depth($0.indent, in: text) } ?? 0) * listStep
        if let listed {
            style.firstLineHeadIndent = start
            style.headIndent = style.firstLineHeadIndent + listStep
            if listed.kind == .bullet, !active { style.firstLineHeadIndent = style.headIndent }
        }
        s.addAttributes([.paragraphStyle: style,
                         .macBlock: block], range: content)
        styleLead(s, marker, of: content, active: active, words: self.body)
        var body = NSRange(location: NSMaxRange(marker), length: content.length - marker.length)
        if let listed {
            let listMarker = listed.marker
            if listed.kind == .bullet, !active {
                collapse(s, listMarker)
                s.addAttribute(.macMarker, value: MacListMarker(kind: .bullet, start: start),
                               range: NSRange(location: content.location, length: 1))
            } else {
                s.addAttributes(muted, range: listMarker)
            }
            body = NSRange(location: NSMaxRange(listMarker), length: NSMaxRange(content) - NSMaxRange(listMarker))
        }
        if callout.first, let m = EditorSyntax.calloutHead.firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length)) {
            let token = NSRange(location: content.location + marker.length, length: m.range(at: 3).location - marker.length)
            if active { s.addAttributes(muted, range: token) } else { s.addAttributes(Self.hidden, range: token) }
            body = NSRange(location: NSMaxRange(token), length: NSMaxRange(content) - NSMaxRange(token))
            s.addAttributes([.foregroundColor: MacTokens.calloutNS(callout.kind), .font: MacAppearance.noteFont(Self.bodySize, .semibold)], range: body)
            if body.length == 0, !active {
                // No title: the kind names it, as Obsidian and Tauri do.
                let kind = NSRange(location: content.location + m.range(at: 1).location, length: m.range(at: 1).length)
                s.addAttributes([.font: MacAppearance.noteFont(Self.bodySize, .semibold), .foregroundColor: MacTokens.calloutNS(callout.kind),
                                 .kern: MacTokens.trackingSnug * Self.bodySize], range: kind)
            }
        }
        styleInline(s, text, body, active: active, base: self.body)
    }
}
