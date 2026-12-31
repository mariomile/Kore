import UIKit

/// The marks among a line's words: emphasis, links, chips, pictures.
extension MarkdownStyler {
    static let tag = try! NSRegularExpression(pattern: #"(?<![\w#/])#[\p{L}\p{N}_/-]+"#)

    /// A link in body text reads medium (`linkWeight`), a named web link as a
    /// mention's pill; in a heading (`linkFont`) both keep the heading's size
    /// and weight (Tauri's `## [[Links]]` reads bold), with no pill.
    func styleInline(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool, inCard: Bool = false, linkFont headingFont: UIFont? = nil, linkWeight: Tokens.Weight = .medium) {
        let local = NSRange(location: 0, length: line.length)
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }
        let ends = { (r: NSRange, n: Int) in
            [NSRange(location: r.location, length: n), NSRange(location: NSMaxRange(r) - n, length: n)]
        }

        // Each pattern runs only on a line that holds its mark: a styling
        // pass over a long note is mostly plain lines.
        let codes = lineText.contains("`") ? EditorSyntax.code.matches(in: lineText, range: local) : []
        for m in codes {
            s.addAttributes([.font: Tokens.mono(Tokens.bodySize - 2), .backgroundColor: Tokens.surfaceActive], range: at(m.range))
            ends(m.range, 1).forEach { marker(s, at($0), active: active) }
        }
        // Nothing inside a hidden comment draws or answers a tap.
        let comments = Self.comments(lineText)
        let shown = { (m: NSTextCheckingResult) in active || !comments.contains { NSIntersectionRange($0, m.range).length > 0 } }
        let wikis = lineText.contains("[[") ? EditorSyntax.wiki.matches(in: lineText, range: local).filter(shown) : []
        let links = lineText.contains("](") ? EditorSyntax.link.matches(in: lineText, range: local).filter(shown) : []
        let urls = lineText.contains("://") ? EditorSyntax.bareURL.matches(in: lineText, range: local).filter(shown) : []
        let plains = lineText.contains("<http") ? LinkLooks.plain.matches(in: lineText, range: local).filter(shown) : []
        let hasStars = lineText.contains("*") || lineText.contains("_"), hasStrikes = lineText.contains("~~"), hasPens = lineText.contains("==")
        var words = lineText
        if hasStars || hasStrikes || hasPens {
            // Code, comments and addresses are one blank to them: a star inside is never a mark.
            var blanks = (codes + urls + plains).map(\.range) + comments
            blanks += links.map { $0.range(at: 2) }
            blanks += wikis.map { $0.range(at: 1) }
            words = blanks.reduce(lineText) { text, blank in
                (text as NSString).replacingCharacters(in: blank, with: String(repeating: "\u{FFFC}", count: blank.length))
            }
        }
        if hasStars {
            // Run by run: what an inner mark hid stays hidden, code keeps its
            // face, and words keep their line's size.
            let paint = { (range: NSRange, face: (UIFont) -> UIFont) in
                s.enumerateAttribute(.font, in: at(range)) { value, run, _ in
                    guard let font = value as? UIFont, font.pointSize > 1,
                          !codes.contains(where: { NSIntersectionRange(at($0.range), run).length > 0 }) else { return }
                    s.addAttribute(.font, value: face(font), range: run)
                }
            }
            for m in EditorSyntax.bold.matches(in: words, range: local) {
                paint(m.range) { Tokens.prose($0.pointSize, .semibold) }
                ends(m.range, 2).forEach { marker(s, at($0), active: active) }
            }
            for m in [EditorSyntax.italic, EditorSyntax.underscored].flatMap({ $0.matches(in: words, range: local) }) {
                paint(m.range) { Tokens.proseItalic($0.pointSize, heavy: Self.isHeavy($0)) }
                ends(m.range, 1).forEach { marker(s, at($0), active: active) }
            }
        }
        for m in hasStrikes ? EditorSyntax.strike.matches(in: words, range: local) : [] {
            s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: at(m.range))
            ends(m.range, 2).forEach { marker(s, at($0), active: active) }
        }
        // `==words==`: a highlighter pen in the accent's tone (Meowdown's highlight mark).
        if hasPens {
            for m in EditorSyntax.highlight.matches(in: words, range: local) {
                s.addAttribute(.backgroundColor, value: Tokens.accentSoft, range: at(m.range))
                ends(m.range, 2).forEach { marker(s, at($0), active: active) }
            }
        }
        // Inside a link, code or a URL a date, `@` or `#` is part of that:
        // matched once here for the meta chips and the tags.
        let taken = (wikis + codes + links + urls + plains).map(\.range) + (active ? [] : comments)
        var chips: [DateChip] = []
        let linkFont = headingFont ?? Tokens.prose(Tokens.bodySize, linkWeight)
        for m in wikis {
            var target = (lineText as NSString).substring(with: m.range(at: 1))
            // In a table's cell the pipe before the alias is escaped: `[[target\|alias]]`.
            if m.range(at: 2).location != NSNotFound, target.hasSuffix("\\") { target.removeLast() }
            s.addAttributes([.foregroundColor: Tokens.accent, .font: linkFont, .koreLink: target], range: at(m.range))
            underline(s, at(m.range(at: m.range(at: 2).location == NSNotFound ? 1 : 2)))
            ends(m.range, 2).forEach { marker(s, at($0), active: active) }
            // [[target|alias]] reads as "alias".
            // `[[#Heading]]` reads `#Heading`, as in Tauri.
            if m.range(at: 2).location != NSNotFound {
                let targetAndPipe = NSRange(location: m.range(at: 1).location, length: m.range(at: 1).length + 1)
                marker(s, at(targetAndPipe), active: active)
            } else if !active, let label = EditorSyntax.dateChipLabel(target) {
                // `[[2026-11-16]]` reads as a chip: the link hides and keeps
                // the chip's room on its last character.
                let chip = DateChip(label: label, index: m.range.location, length: m.range.length)
                s.addAttributes(hidden, range: at(m.range))
                s.removeAttribute(.underlineStyle, range: at(m.range))
                s.addAttribute(.kern, value: chip.width + Tokens.space1, range: NSRange(location: NSMaxRange(at(m.range)) - 1, length: 1))
                chips.append(chip)
            } else {
                // A path reads as the note's name, as core's pathLinkLabel:
                // `[[Maps/Launch map.canvas]]` shows "Launch map.canvas", and a
                // note's `.md` goes too. A heading suffix stays.
                let t = m.range(at: 1)
                let hash = (target as NSString).range(of: "#")
                let path = hash.location == NSNotFound ? target : (target as NSString).substring(to: hash.location)
                let slash = (path as NSString).range(of: "/", options: .backwards)
                if slash.location != NSNotFound, NSMaxRange(slash) < (path as NSString).length {
                    marker(s, at(NSRange(location: t.location, length: NSMaxRange(slash))), active: active)
                }
                if path.lowercased().hasSuffix(".md"), (path as NSString).length > 3 + (slash.location == NSNotFound ? 0 : NSMaxRange(slash)) {
                    marker(s, at(NSRange(location: t.location + (path as NSString).length - 3, length: 3)), active: active)
                }
            }
        }
        if !active { chips += metaChips(s, lineText, line, taken: taken) }
        // A tag is meowdown's `.md-tag`: an accent pill behind its text,
        // 6pt of room each side.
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
        for m in urls {
            let url = (lineText as NSString).substring(with: m.range)
            s.addAttributes([.foregroundColor: Tokens.accent, .koreURL: url], range: at(m.range))
            underline(s, at(m.range))
        }
        for m in links {
            let href = (lineText as NSString).substring(with: m.range(at: 2)).split(separator: " ").first.map(String.init) ?? ""
            s.removeAttribute(.koreURL, range: at(m.range))
            s.removeAttribute(.underlineStyle, range: at(m.range))
            s.addAttributes([.foregroundColor: Tokens.accent, .koreURL: href], range: at(m.range(at: 1)))
            underline(s, at(m.range(at: 1)))
            // The link's face, keeping what the label's own Markdown did:
            // bold or italic words stay so, their hidden stars stay hidden.
            s.enumerateAttribute(.font, in: at(m.range(at: 1))) { value, run, _ in
                let font = value as? UIFont
                if let font, font.pointSize <= 1 { return }
                var face = linkFont
                if let font, font.fontDescriptor.symbolicTraits.contains(.traitItalic) { face = Tokens.proseItalic(linkFont.pointSize, heavy: Self.isHeavy(font)) }
                else if let font, Self.isHeavy(font) { face = Tokens.prose(linkFont.pointSize, .semibold) }
                s.addAttribute(.font, value: face, range: run)
            }
            marker(s, at(NSRange(location: m.range.location, length: 1)), active: active)
            marker(s, at(NSRange(location: NSMaxRange(m.range(at: 1)), length: NSMaxRange(m.range) - NSMaxRange(m.range(at: 1)))), active: active)
            // A named web link away from the caret is a mention: a pill with
            // the site's icon, in the text's own ink (Craft's page mention).
            let isPicture = m.range.location > 0 && (lineText as NSString).character(at: m.range.location - 1) == 33
            // A saved moment (`[7:05](https://youtu.be/ID?t=425)`) is a
            // mention with YouTube's mark; words that are the address read plain.
            let label = m.range(at: 1)
            if !active, headingFont == nil, !isPicture, href.lowercased().hasPrefix("http"), EditorSyntax.cardURL(lineText) == nil,
               !LinkLooks.namesItself((lineText as NSString).substring(with: label), href) {
                s.addAttribute(.foregroundColor, value: Tokens.text, range: at(label))
                s.removeAttribute(.underlineStyle, range: at(label))
                s.addAttribute(.kern, value: Self.mentionRoom - DateChip.tagPad, range: at(NSRange(location: m.range.location, length: 1)))
                let lastKern = (s.attribute(.kern, at: line.location + NSMaxRange(label) - 1, effectiveRange: nil) as? CGFloat) ?? 0
                s.addAttribute(.kern, value: lastKern + DateChip.tagPad, range: at(NSRange(location: NSMaxRange(label) - 1, length: 1)))
                var chip = DateChip(label: "", index: label.location, tone: .mention, length: label.length)
                chip.favicon = previewsAllowed ? LinkLooks.favicon(for: href) : nil
                chip.letter = LinkLooks.moment(href) != nil ? "Y" : String(LinkLooks.host(href).prefix(1)).uppercased()
                chips.append(chip)
            }
        }
        for m in plains {
            // `<https://…>` reads as its address: a plain link, the brackets hidden.
            s.addAttributes([.foregroundColor: Tokens.accent, .koreURL: (lineText as NSString).substring(with: m.range(at: 1))], range: at(m.range(at: 1)))
            underline(s, at(m.range(at: 1)))
            marker(s, at(NSRange(location: m.range.location, length: 1)), active: active)
            marker(s, at(NSRange(location: NSMaxRange(m.range) - 1, length: 1)), active: active)
        }
        styleMarks(s, lineText, line, active: active, comments: comments, codes: codes.map(\.range))
        if !chips.isEmpty { s.addAttribute(.koreChips, value: DateChips(chips.sorted { $0.index < $1.index }), range: line) }
        styleEmbeds(s, lineText, line, active: active, inCard: inCard, hidden: active ? [] : comments)
    }

    /// Whichever opens first holds the other.
    private static let codeOrComment = try! NSRegularExpression(pattern: "`[^`\\n]+`|" + NoteMarks.comment.pattern)

    /// The line's `%%comments%%`; a `%%` inside code is code.
    static func comments(_ lineText: String) -> [NSRange] {
        guard lineText.contains("%%") else { return [] }
        let ns = lineText as NSString
        return codeOrComment.matches(in: lineText, range: NSRange(location: 0, length: ns.length)).map(\.range)
            .filter { ns.character(at: $0.location) == 37 }
    }

    /// `%%comments%%` out of sight (muted on the caret's line) and `[^1]`
    /// as a small raised number a tap opens. Last, so no other mark's
    /// font brings hidden words back into view.
    private func styleMarks(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool, comments: [NSRange], codes: [NSRange]) {
        let local = NSRange(location: 0, length: line.length)
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }
        for r in comments {
            if active { s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: at(r)); continue }
            s.addAttributes(hidden, range: at(r))
            // Code's or a highlight's ground, a strike: no sliver of them.
            s.removeAttribute(.backgroundColor, range: at(r))
            s.removeAttribute(.strikethroughStyle, range: at(r))
        }
        let skip = codes + (active ? [] : comments)
        let free = { (r: NSRange) in !skip.contains { NSIntersectionRange($0, r).length > 0 } }
        guard lineText.contains("[^") else { return }
        for m in NoteMarks.footnote.matches(in: lineText, range: local) where free(m.range) {
            let id = m.range(at: 1)
            marker(s, at(NSRange(location: m.range.location, length: id.location - m.range.location)), active: active)
            marker(s, at(NSRange(location: NSMaxRange(id), length: NSMaxRange(m.range) - NSMaxRange(id))), active: active)
            s.addAttribute(.koreFootnote, value: (lineText as NSString).substring(with: id), range: at(m.range))
            if !active { footnoteNumber(s, at(id)) }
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
    private func styleEmbeds(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool, inCard: Bool, hidden comments: [NSRange]) {
        let local = NSRange(location: 0, length: line.length)
        guard lineText.contains("![") else { return }
        let matches = ImageAtoms.embedPattern.matches(in: lineText, range: local).filter { m in
            !comments.contains { NSIntersectionRange($0, m.range).length > 0 }
        }
        guard !matches.isEmpty else { return }
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }
        let ns = lineText as NSString
        // Words beside the embeds, list and quote markers aside.
        var rest = lineText
        for m in matches.reversed() { rest = (rest as NSString).replacingCharacters(in: m.range, with: "") }
        var words = NoteLine.onPage(rest)
        while let quoted = words.quoted { words = quoted }
        let alone = BlockModel.isBlank((rest as NSString).substring(from: words.item.map { NSMaxRange($0.marker) } ?? words.range.location))
        let round = EditorSyntax.isXByline(lineText)
        let room = contentWidth - indent(s, line) - (inCard ? Tokens.space4 : 0)
        var blocks: [EmbedImage] = [], inline: [InlineImage] = []
        for m in matches {
            s.removeAttribute(.koreLink, range: at(m.range))
            // A video or a post is a preview card (styleLinkCard), never a picture to fetch.
            if let embed = ImageEmbed.read(ns.substring(with: m.range)), ImageEmbed.isWeb(embed.source), LinkLooks.isPreviewable(embed.source) {
                s.addAttributes([.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted, .kern: 0], range: at(m.range))
                continue
            }
            if let embed = ImageEmbed.read(ns.substring(with: m.range)), let pixels = images?.size(embed.source) {
                let pulled = stretched.flatMap { $0.at == at(m.range).location ? $0 : nil }
                var size = EmbedImage.fitted(pixels, width: min(room, pulled?.width ?? embed.width ?? pixels.width), height: pulled == nil ? embed.height : nil,
                                             maxHeight: inCard ? EmbedImage.postMaxHeight : EmbedImage.maxHeight)
                // A byline's face: a round tile its width square, as X draws it.
                if round, !alone, let width = embed.width { size = CGSize(width: width, height: width) }
                images?.reserve(embed.source, size)
                if alone || embed.width == nil {
                    blocks.append(EmbedImage(source: embed.source, size: size, index: m.range.location, decoded: pulled?.from ?? size))
                    if !active { s.addAttributes(hidden, range: at(m.range)); continue }
                } else if !active {
                    s.addAttributes(hidden, range: at(m.range))
                    // The hidden syntax's last character carries the picture's room.
                    s.addAttribute(.kern, value: size.width + Tokens.space2, range: NSRange(location: NSMaxRange(at(m.range)) - 1, length: 1))
                    inline.append(InlineImage(source: embed.source, size: size, index: m.range.location, length: m.range.length, round: round))
                    continue
                }
            }
            // Still downloading from iCloud: no raw Markdown in the card or
            // the page while it comes (it draws when it lands).
            if !active, let embed = ImageEmbed.read(ns.substring(with: m.range)), images?.isComing(embed.source) == true {
                s.addAttributes(hidden, range: at(m.range))
                continue
            }
            s.addAttributes([.font: Tokens.inter(13), .foregroundColor: Tokens.textMuted, .kern: 0], range: at(m.range))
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
