import AppKit

/// The marks among a line's words: emphasis, links, chips, pictures.
extension MacMarkdownStyler {
    private static let tag = try! NSRegularExpression(pattern: #"(?<![\w/#&])#[\p{L}\p{N}_][\p{L}\p{N}_/-]*"#)
    private static let date = try! NSRegularExpression(pattern: #"(?<![\w/-])\d{4}-\d{2}-\d{2}(?:@\d{1,2}:\d{2})?(?![\w-])"#)

    func styleInline(_ s: NSTextStorage, _ text: NSString, _ range: NSRange, active: Bool, base: NSFont) {
        guard range.length > 0 else { return }
        var taken: [NSRange] = []
        func free(_ r: NSRange) -> Bool { !taken.contains { NSIntersectionRange($0, r).length > 0 } }
        /// Hides the marks around the words in `r`: its first `open` characters and its last `close`.
        func hide(_ r: NSRange, open: Int, close: Int) {
            for (mark, closes) in [(NSRange(location: r.location, length: open), false), (NSRange(location: NSMaxRange(r) - close, length: close), true)] {
                if active {
                    s.addAttributes(muted, range: mark)
                    continue
                }
                s.addAttributes(Self.hidden, range: mark)
                s.addAttribute(.macHiddenMark, value: true, range: mark)
                s.addAttribute(.macMarkPair, value: MarkPair(length: mark.length, whole: r.length, closes: closes), range: NSRange(location: mark.location, length: 1))
            }
        }
        // A chip's side padding: kern on the character before it and on its
        // last character, so the drawn pill never touches its neighbours.
        func pad(_ r: NSRange) {
            let side = MacChip.padding
            if r.location > range.location { s.addAttribute(.kern, value: side, range: NSRange(location: r.location - 1, length: 1)) }
            s.addAttribute(.kern, value: side, range: NSRange(location: NSMaxRange(r) - 1, length: 1))
        }
        // A chip that shows a label in place of its text: the text turns
        // clear and its last character's kern makes the run as wide as the
        // label, which `MacMarkerFragment` draws in the pill.
        func fitLabel(_ s: NSTextStorage, _ r: NSRange) {
            guard let label = s.attribute(.macChipLabel, at: r.location, effectiveRange: nil) as? String,
                  let font = s.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont else { return }
            let raw = (s.attributedSubstring(from: NSRange(location: r.location, length: r.length - 1)).string as NSString).size(withAttributes: [.font: font]).width
                + (s.attributedSubstring(from: NSRange(location: NSMaxRange(r) - 1, length: 1)).string as NSString).size(withAttributes: [.font: font]).width
            let wanted = (label as NSString).size(withAttributes: [.font: font]).width
            s.addAttribute(.kern, value: MacChip.padding + wanted - raw, range: NSRange(location: NSMaxRange(r) - 1, length: 1))
            if r.length > 1 { s.addAttribute(.kern, value: 0, range: NSRange(location: r.location, length: r.length - 1)) }
        }
        func hide(_ pair: InlinePairs.Pair) {
            hide(pair.whole, open: pair.words.location - pair.whole.location, close: NSMaxRange(pair.whole) - NSMaxRange(pair.words))
        }
        let read = InlinePairs(in: range, of: text, readsComments: marks == .show)
        // The marks around bold, struck or highlighted words. `paint` gets
        // each run of them that shows, with its font.
        func wrap(_ kind: InlineFormat, _ paint: (NSRange, NSFont) -> Void) {
            for pair in read.marks[kind] ?? [] {
                s.enumerateAttribute(.font, in: pair.whole) { value, run, _ in
                    if let font = value as? NSFont, font.pointSize > 1 { paint(run, font) }
                }
                hide(pair)
            }
        }
        // Comments are out of sight, as Obsidian keeps them; the caret's line shows them muted.
        for comment in read.comments {
            taken.append(comment)
            s.addAttributes(editingLine ? muted : Self.hidden, range: comment)
        }
        for code in read.marks[.code] ?? [] where free(code.whole) {
            taken.append(code.whole)
            s.addAttributes([.font: MacTokens.mono(base.pointSize * 0.875), .backgroundColor: MacTokens.chipNS, .foregroundColor: MacTokens.ns(.text)], range: code.whole)
            hide(code)
        }
        // `[^1]`: a small raised number; its words show on hover (`MacNoteTextView.Hover`).
        for footnote in marks == .show ? [] : read.footnotes {
            taken.append(footnote.whole)
            hide(footnote)
            if !active { footnoteNumber(s, footnote.words, base: base) }
            s.addAttribute(.macFootnote, value: text.substring(with: footnote.words), range: footnote.whole)
        }
        func name(_ name: InlinePairs.Pair) {
            let target = InlinePairs.note(of: name, in: text), shown = name.words
            if !active, shown.location == name.whole.location + 2, let day = Self.isoDay(target) {
                // A linked day reads as Tauri's date chip, `Sun, Dec 13`.
                dayChip(s, shown, label: Self.chipLabel(day), target: target, base: base)
                pad(shown)
                fitLabel(s, shown)
                return
            }
            s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .macLink: target, .cursor: NSCursor.pointingHand], range: shown)
            underline(s, shown)
        }
        for link in read.names {
            taken.append(link.whole)
            hide(link)
            name(link)
        }
        // A picture's address reads as typed; `![[Note]]` shows its name.
        for embed in read.embeds where free(embed) {
            taken.append(embed)
            guard let link = InlinePairs(in: NSRange(location: embed.location + 1, length: embed.length - 1), of: text).names.first else { continue }
            hide(embed, open: link.words.location - embed.location, close: 2)
            // An embed is one block, with its own steps (`ImageAtoms`).
            s.removeAttribute(.macHiddenMark, range: embed)
            s.removeAttribute(.macMarkPair, range: embed)
            name(link)
        }
        taken += read.links.map(\.whole)
        wrap(.strike) { run, _ in
            s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run)
            if free(run) { s.addAttribute(.foregroundColor, value: MacTokens.ns(.textSecondary), range: run) }
        }
        wrap(.highlight) { run, _ in
            guard s.attribute(.backgroundColor, at: run.location, effectiveRange: nil) == nil else { return }
            s.addAttribute(.backgroundColor, value: MacTokens.ns(.accentSoft), range: run)
        }
        for url in read.urls where free(url) {
            taken.append(url)
            s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .macURL: text.substring(with: url),
                             .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: MacTokens.addressUnderlineNS], range: url)
        }
        let bold = MacAppearance.noteFont(base.pointSize, .semibold)
        let both = MacAppearance.noteItalic(base.pointSize, heavy: true)
        for kind in [InlineFormat.bold, .italic] {
            wrap(kind) { run, was in
                // Code, a day's chip and a footnote's number keep their own size.
                guard was.pointSize == base.pointSize else { return }
                // Italic inside bold is both, however deep.
                let italic = was == bold || was == both ? both : MacAppearance.noteItalic(base.pointSize)
                s.addAttribute(.font, value: kind == .bold ? bold : italic, range: run)
            }
        }
        // After the marks: a pill keeps the face its words have.
        for link in read.links {
            let label = link.words, address = text.substring(with: link.address)
            var href = address
            s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .cursor: NSCursor.pointingHand], range: label)
            underline(s, label)
            if let pdf = InlineLinks.pdf(address) {
                s.addAttribute(.macLink, value: pdf, range: label)
            } else if address.hasPrefix("http") {
                // Without its title: `(https://… "Title")`.
                href = String(address.prefix { $0 != " " })
                s.addAttribute(.macURL, value: href, range: label)
            } else {
                s.addAttribute(.macLink, value: address.removingPercentEncoding ?? address, range: label)
            }
            hide(link)
            mention(s, text, link: link.whole, label: label, href: href, active: active, base: base)
        }
        // Matching a Swift bridge of the entire storage for every inline
        // rule can copy the whole note per line. Keep offsets in UTF-16.
        let string = text.substring(with: range)
        func matches(_ pattern: NSRegularExpression) -> [NSRange] {
            pattern.matches(in: string, range: NSRange(location: 0, length: range.length))
                .map { NSRange(location: range.location + $0.range.location, length: $0.range.length) }.filter(free)
        }
        for tag in matches(Self.tag) {
            taken.append(tag)
            s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .macChip: MacChip.accent.rawValue,
                             .font: MacAppearance.noteFont(base.pointSize * 0.875),
                             .macTag: text.substring(with: NSRange(location: tag.location + 1, length: tag.length - 1))], range: tag)
            pad(tag)
        }
        // A date in the text reads as Tauri's date chip, on the
        // neutral surface step; the Markdown stays the ISO date.
        for date in matches(Self.date) {
            s.addAttributes([.foregroundColor: MacTokens.ns(.text), .macChip: MacChip.neutral.rawValue,
                             .font: MacAppearance.noteFont(base.pointSize * 0.875)], range: date)
            pad(date)
        }
    }

    /// The line under a link's words (`MacTokens.linkUnderlineNS`).
    private func underline(_ s: NSTextStorage, _ range: NSRange) {
        s.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: MacTokens.linkUnderlineNS], range: range)
    }

    static func footnoteFont(_ size: CGFloat) -> NSFont { MacAppearance.noteFont(size * 0.7, .semibold) }

    /// A footnote's number: small, raised, in the accent.
    func footnoteNumber(_ s: NSTextStorage, _ r: NSRange, base: NSFont) {
        s.addAttributes([.font: Self.footnoteFont(base.pointSize), .baselineOffset: base.pointSize * 0.35,
                         .foregroundColor: MacTokens.ns(.accent)], range: r)
    }

    private func dayChip(_ s: NSTextStorage, _ r: NSRange, label: String, target: String, base: NSFont) {
        s.addAttributes([.foregroundColor: NSColor.clear, .font: MacAppearance.noteFont(base.pointSize * 0.875),
                         .macChip: MacChip.neutral.rawValue, .macChipLabel: label,
                         .macLink: target, .cursor: NSCursor.pointingHand], range: r)
    }

    private static let iso: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func isoDay(_ s: String) -> Date? {
        s.count == 10 ? iso.date(from: s) : nil
    }

    /// Tauri's date chip label: `Sun, Dec 13`, with the year when it is not this one.
    static func chipLabel(_ day: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        let sameYear = Calendar.current.isDate(day, equalTo: Date(), toGranularity: .year)
        f.dateFormat = sameYear ? "EEE, MMM d" : "EEE, MMM d, yyyy"
        return f.string(from: day)
    }
}
