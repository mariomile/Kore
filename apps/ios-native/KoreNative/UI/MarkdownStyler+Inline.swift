import UIKit

/// The marks among a line's words: emphasis, links, chips, pictures.
extension MarkdownStyler {
    static let tag = try! NSRegularExpression(pattern: #"(?<![\w#/])#[\p{L}\p{N}_/-]+"#)

    /// A link in body text reads medium (`linkWeight`), a named web link as a
    /// mention's pill; in a heading (`linkFont`) both keep the heading's size
    /// and weight (Tauri's `## [[Links]]` reads bold), with no pill.
    func styleInline(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool, inCard: Bool = false, linkFont headingFont: UIFont? = nil, linkWeight: Tokens.Weight = .medium) {
        let text = s.mutableString, read = InlinePairs(in: line, of: text)
        // From the line's start, as the chips count.
        let inLine = { (r: NSRange) in NSRange(location: r.location - line.location, length: r.length) }
        func marks(_ pair: InlinePairs.Pair) {
            marker(s, NSRange(pair.whole.location..<pair.words.location), active: active)
            marker(s, NSRange(NSMaxRange(pair.words)..<NSMaxRange(pair.whole)), active: active)
        }

        let codes = read.marks[.code] ?? []
        for code in codes {
            s.addAttributes([.font: Tokens.mono(Tokens.bodySize - 2), .backgroundColor: Tokens.surfaceActive], range: code.whole)
            marks(code)
        }
        // Run by run: what an inner mark hid stays hidden, code keeps its
        // face, and words keep their line's size.
        let paint = { (range: NSRange, face: (UIFont) -> UIFont) in
            s.enumerateAttribute(.font, in: range) { value, run, _ in
                guard let font = value as? UIFont, font.pointSize > 1,
                      !codes.contains(where: { NSIntersectionRange($0.whole, run).length > 0 }) else { return }
                s.addAttribute(.font, value: face(font), range: run)
            }
        }
        for bold in read.marks[.bold] ?? [] {
            paint(bold.whole) { Tokens.prose($0.pointSize, .semibold) }
            marks(bold)
        }
        for italic in read.marks[.italic] ?? [] {
            paint(italic.whole) { Tokens.proseItalic($0.pointSize, heavy: Self.isHeavy($0)) }
            marks(italic)
        }
        for strike in read.marks[.strike] ?? [] {
            s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: strike.whole)
            marks(strike)
        }
        // `==words==`: a highlighter pen in the accent's tone (Meowdown's highlight mark).
        for pen in read.marks[.highlight] ?? [] {
            s.addAttribute(.backgroundColor, value: Tokens.accentSoft, range: pen.whole)
            marks(pen)
        }
        // Inside a link, code or a URL a date, `@` or `#` is part of that:
        // matched once here for the meta chips and the tags.
        let links = read.names + codes + read.links + read.angled
        let taken = (links.map(\.whole) + read.urls + read.embeds + (active ? [] : read.comments)).map(inLine)
        var chips: [DateChip] = []
        let linkFont = headingFont ?? Tokens.prose(Tokens.bodySize, linkWeight)
        for name in read.names {
            let target = InlinePairs.note(of: name, in: text)
            s.addAttributes([.foregroundColor: Tokens.accent, .font: linkFont, .koreLink: target], range: name.whole)
            underline(s, name.words)
            // [[target|alias]] reads as "alias".
            // `[[#Heading]]` reads `#Heading`, as in Tauri.
            marks(name)
            if name.words.location > name.whole.location + 2 {
                continue
            } else if !active, let label = EditorSyntax.dateChipLabel(target) {
                // `[[2026-11-16]]` reads as a chip: the link hides and keeps
                // the chip's room on its last character.
                let chip = DateChip(label: label, index: inLine(name.whole).location, length: name.whole.length)
                s.addAttributes(hidden, range: name.whole)
                s.removeAttribute(.underlineStyle, range: name.whole)
                s.addAttribute(.kern, value: chip.width + Tokens.space1, range: NSRange(location: NSMaxRange(name.whole) - 1, length: 1))
                chips.append(chip)
            } else {
                // A path reads as the note's name, as core's pathLinkLabel:
                // `[[Maps/Launch map.canvas]]` shows "Launch map.canvas", and a
                // note's `.md` goes too. A heading suffix stays.
                let hash = (target as NSString).range(of: "#")
                let path = hash.location == NSNotFound ? target : (target as NSString).substring(to: hash.location)
                let slash = (path as NSString).range(of: "/", options: .backwards)
                if slash.location != NSNotFound, NSMaxRange(slash) < (path as NSString).length {
                    marker(s, NSRange(location: name.words.location, length: NSMaxRange(slash)), active: active)
                }
                if path.lowercased().hasSuffix(".md"), (path as NSString).length > 3 + (slash.location == NSNotFound ? 0 : NSMaxRange(slash)) {
                    marker(s, NSRange(location: name.words.location + (path as NSString).length - 3, length: 3), active: active)
                }
            }
        }
        if !active { chips += metaChips(s, lineText, line, taken: taken) }
        // A tag is meowdown's `.md-tag`: an accent pill behind its text,
        // 6pt of room each side.
        let local = NSRange(location: 0, length: line.length)
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }
        let tags = lineText.contains("#") ? Self.tag.matches(in: lineText, range: local) : []
        for m in tags where !taken.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            let name = (lineText as NSString).substring(with: NSRange(location: m.range.location + 1, length: m.range.length - 1))
            s.addAttributes([.foregroundColor: Tokens.accentSoftText, .koreTag: name], range: at(m.range))
            // Added to any kern already there (a collapsed list marker's).
            let pad = { (i: Int) in
                let k = (s.attribute(.kern, at: line.location + i, effectiveRange: nil) as? CGFloat) ?? 0
                s.addAttribute(.kern, value: k + DateChip.tagPad, range: at(NSRange(location: i, length: 1)))
            }
            if m.range.location > 0 { pad(m.range.location - 1) }
            pad(NSMaxRange(m.range) - 1)
            chips.append(DateChip(label: "", index: m.range.location, tone: .tag, length: m.range.length))
        }
        for url in read.urls {
            s.addAttributes([.foregroundColor: Tokens.accent, .koreURL: text.substring(with: url)], range: url)
            underline(s, url)
        }
        for link in read.links {
            let label = link.words, href = text.substring(with: link.address).split(separator: " ").first.map(String.init) ?? ""
            s.addAttributes([.foregroundColor: Tokens.accent, .koreURL: href], range: label)
            underline(s, label)
            // The link's face, keeping what the label's own Markdown did:
            // bold or italic words stay so, their hidden stars stay hidden.
            s.enumerateAttribute(.font, in: label) { value, run, _ in
                let font = value as? UIFont
                if let font, font.pointSize <= 1 { return }
                var face = linkFont
                if let font, font.fontDescriptor.symbolicTraits.contains(.traitItalic) { face = Tokens.proseItalic(linkFont.pointSize, heavy: Self.isHeavy(font)) }
                else if let font, Self.isHeavy(font) { face = Tokens.prose(linkFont.pointSize, .semibold) }
                s.addAttribute(.font, value: face, range: run)
            }
            marks(link)
            // A named web link away from the caret is a mention: a pill with
            // the site's icon, in the text's own ink (Craft's page mention).
            // A saved moment (`[7:05](https://youtu.be/ID?t=425)`) is a
            // mention with YouTube's mark; words that are the address read plain.
            if !active, headingFont == nil, href.lowercased().hasPrefix("http"), EditorSyntax.cardURL(lineText) == nil,
               !LinkLooks.namesItself(text.substring(with: label), href) {
                s.addAttribute(.foregroundColor, value: Tokens.text, range: label)
                s.removeAttribute(.underlineStyle, range: label)
                s.addAttribute(.kern, value: Self.mentionRoom - DateChip.tagPad, range: NSRange(location: link.whole.location, length: 1))
                let last = NSRange(location: NSMaxRange(label) - 1, length: 1)
                let lastKern = (s.attribute(.kern, at: last.location, effectiveRange: nil) as? CGFloat) ?? 0
                s.addAttribute(.kern, value: lastKern + DateChip.tagPad, range: last)
                var chip = DateChip(label: "", index: inLine(label).location, tone: .mention, length: label.length)
                chip.favicon = previewsAllowed ? LinkLooks.favicon(for: href) : nil
                chip.letter = LinkLooks.moment(href) != nil ? "Y" : String(LinkLooks.host(href).prefix(1)).uppercased()
                chips.append(chip)
            }
        }
        for address in read.angled {
            // `<https://…>` reads as its address: a plain link, the brackets hidden.
            s.addAttributes([.foregroundColor: Tokens.accent, .koreURL: text.substring(with: address.words)], range: address.words)
            underline(s, address.words)
            marks(address)
        }
        styleMarks(s, read, active: active)
        if !chips.isEmpty { s.addAttribute(.koreChips, value: DateChips(chips.sorted { $0.index < $1.index }), range: line) }
        let embeds = read.embeds.filter { embed in active || !read.comments.contains { NSIntersectionRange($0, embed).length > 0 } }
        styleEmbeds(s, lineText, line, embeds.map(inLine), active: active, inCard: inCard)
    }

    /// `%%comments%%` out of sight (muted on the caret's line) and `[^1]`
    /// as a small raised number a tap opens. Last, so no other mark's
    /// font brings hidden words back into view.
    private func styleMarks(_ s: NSTextStorage, _ read: InlinePairs, active: Bool) {
        for comment in read.comments {
            if active { s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: comment); continue }
            s.addAttributes(hidden, range: comment)
            // Code's or a highlight's ground, a strike: no sliver of them.
            s.removeAttribute(.backgroundColor, range: comment)
            s.removeAttribute(.strikethroughStyle, range: comment)
        }
        for footnote in read.footnotes {
            marker(s, NSRange(footnote.whole.location..<footnote.words.location), active: active)
            marker(s, NSRange(NSMaxRange(footnote.words)..<NSMaxRange(footnote.whole)), active: active)
            s.addAttribute(.koreFootnote, value: s.mutableString.substring(with: footnote.words), range: footnote.whole)
            if !active { footnoteNumber(s, footnote.words) }
        }
    }

    /// A footnote definition's words, a size down from the body.
    static var footnoteSize: CGFloat { Tokens.bodySize - 2 }

    static var footnoteFont: UIFont { Tokens.prose(Tokens.bodySize * 0.7, .semibold) }

    /// A footnote's number: small, raised, in the accent.
    func footnoteNumber(_ s: NSTextStorage, _ r: NSRange) {
        s.addAttributes([.font: Self.footnoteFont, .baselineOffset: Tokens.bodySize * 0.35,
                         .foregroundColor: Tokens.accent], range: r)
    }

    /// A task's metadata away from the caret reads as chips, as in the task
    /// rows and the snippets (`MetaText`): a bare date, `@16:30`,
    /// `@repeat(weekly)`, and a task's leading `!!` / `!`. The caret on the
    /// line shows the syntax again to edit it.
    private func metaChips(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, taken: [NSRange]) -> [DateChip] {
        let ns = lineText as NSString
        let local = NSRange(location: 0, length: ns.length)
        var chips: [DateChip] = []
        func chip(_ range: NSRange, _ label: String, icon: String? = nil, tone: DateChip.Tone = .accent) {
            let made = DateChip(label: label, index: range.location, icon: icon, tone: tone, length: range.length)
            let at = NSRange(location: line.location + range.location, length: range.length)
            s.addAttributes(hidden, range: at)
            s.addAttribute(.kern, value: made.width + Tokens.space1, range: NSRange(location: NSMaxRange(at) - 1, length: 1))
            chips.append(made)
        }
        let free = { (r: NSRange) in !taken.contains { NSIntersectionRange($0, r).length > 0 } }
        for m in Self.bareDate.matches(in: lineText, range: local) where free(m.range) {
            if let label = EditorSyntax.dateChipLabel(ns.substring(with: m.range)) { chip(m.range, label) }
        }
        for m in Self.time.matches(in: lineText, range: local) where free(m.range) {
            chip(m.range, ns.substring(with: m.range(at: 1)), icon: "AlarmClock")
        }
        for m in Self.repeatRule.matches(in: lineText, range: local) where free(m.range) {
            if let rule = TaskRepeats.parse(ns.substring(with: m.range)) { chip(m.range, TaskRepeats.label(rule), icon: "Refresh", tone: .neutral) }
        }
        if let m = Self.priority.firstMatch(in: lineText, range: local) {
            let marks = m.range(at: 1)
            chip(marks, marks.length == 2 ? "High" : "Medium", icon: "Flag", tone: marks.length == 2 ? .high : .neutral)
        }
        return chips
    }

    private static let bareDate = try! NSRegularExpression(pattern: #"(?<![\w./:@#\[-])\d{4}-\d{2}-\d{2}(?![\w/:@\]-]|\.\w)"#)
    private static let time = try! NSRegularExpression(pattern: #"(?<![\w@])@(\d{1,2}:\d{2})(?!\d)"#)
    private static let repeatRule = try! NSRegularExpression(pattern: #"@repeat\(\s*[^()\s]+\s*\)"#, options: .caseInsensitive)
    private static let priority = try! NSRegularExpression(pattern: #"^\s*[-*+] \#(TaskMarks.box) (!{1,2})(?= )"#)

    /// Picture embeds. One standing for its own line (or unsized) draws
    /// above the line, in room its paragraph style keeps there; a sized one
    /// inside a sentence (`![|40](face.jpg) **Name**`) draws in the line, in
    /// room kept by the kerning of its hidden syntax. Away from the caret the
    /// syntax takes no room; on the caret's line it shows small and quiet, as
    /// does an embed with no picture to draw.
    private func styleEmbeds(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, _ embeds: [NSRange], active: Bool, inCard: Bool) {
        guard !embeds.isEmpty else { return }
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }
        let ns = lineText as NSString
        // Words beside the embeds, list and quote markers aside.
        var rest = lineText
        for embed in embeds.reversed() { rest = (rest as NSString).replacingCharacters(in: embed, with: "") }
        var words = NoteLine.onPage(rest)
        while let quoted = words.quoted { words = quoted }
        let alone = BlockModel.isBlank((rest as NSString).substring(from: words.item.map { NSMaxRange($0.marker) } ?? words.range.location))
        let round = EditorSyntax.isXByline(lineText)
        let room = contentWidth - indent(s, line) - (inCard ? Tokens.space4 : 0)
        var blocks: [EmbedImage] = [], inline: [InlineImage] = []
        // Kept as text, small and quiet: one on the web still opens.
        let keep = { (r: NSRange) in
            s.addAttributes([.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted, .kern: 0], range: at(r))
            if let embed = ImageEmbed.read(ns.substring(with: r)), ImageEmbed.isWeb(embed.source) { s.addAttribute(.koreURL, value: embed.source, range: at(r)) }
        }
        for range in embeds {
            // A video or a post is a preview card (styleLinkCard), never a picture to fetch.
            if let embed = ImageEmbed.read(ns.substring(with: range)), ImageEmbed.isWeb(embed.source), LinkLooks.isPreviewable(embed.source) {
                keep(range)
                continue
            }
            if let embed = ImageEmbed.read(ns.substring(with: range)), let pixels = images?.size(embed.source) {
                let pulled = stretched.flatMap { $0.at == at(range).location ? $0 : nil }
                var size = EmbedImage.fitted(pixels, width: min(room, pulled?.width ?? embed.width ?? pixels.width), height: pulled == nil ? embed.height : nil,
                                             maxHeight: inCard ? EmbedImage.postMaxHeight : EmbedImage.maxHeight)
                // A byline's face: a round tile its width square, as X draws it.
                if round, !alone, let width = embed.width { size = CGSize(width: width, height: width) }
                images?.reserve(embed.source, size)
                if alone || embed.width == nil {
                    blocks.append(EmbedImage(source: embed.source, size: size, index: range.location, decoded: pulled?.from ?? size))
                    if !active { s.addAttributes(hidden, range: at(range)); continue }
                } else if !active {
                    s.addAttributes(hidden, range: at(range))
                    // The hidden syntax's last character carries the picture's room.
                    s.addAttribute(.kern, value: size.width + Tokens.space2, range: NSRange(location: NSMaxRange(at(range)) - 1, length: 1))
                    inline.append(InlineImage(source: embed.source, size: size, index: range.location, length: range.length, round: round))
                    continue
                }
            }
            // Still downloading from iCloud: no raw Markdown in the card or
            // the page while it comes (it draws when it lands).
            if !active, let embed = ImageEmbed.read(ns.substring(with: range)), images?.isComing(embed.source) == true {
                s.addAttributes(hidden, range: at(range))
                continue
            }
            keep(range)
        }
        guard !blocks.isEmpty || !inline.isEmpty else { return }
        let p = (s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle ?? paragraph).mutableCopy() as! NSMutableParagraphStyle
        if !blocks.isEmpty { p.paragraphSpacingBefore += blocks.reduce(Tokens.space1) { $0 + $1.size.height + Tokens.space2 } }
        // A picture taller than the line reaches above and below it.
        let extra = max(0, (inline.map(\.size.height).max() ?? 0) - body.lineHeight * 1.15) / 2
        p.paragraphSpacingBefore += extra
        p.paragraphSpacing += extra
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreImages, value: EmbedImages(blocks, inline: inline, indent: p.firstLineHeadIndent), range: line)
    }

    private func indent(_ s: NSTextStorage, _ line: NSRange) -> CGFloat {
        (s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
    }
}
