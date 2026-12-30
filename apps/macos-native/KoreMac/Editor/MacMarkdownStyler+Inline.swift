import AppKit

/// The marks among a line's words: emphasis, links, chips, pictures.
extension MacMarkdownStyler {
    private static let rules: [(NSRegularExpression, Inline)] = [
        (EditorSyntax.code, .code),
        (NoteMarks.footnote, .footnote),
        (try! NSRegularExpression(pattern: #"!?\[\[([^\]\n]+)\]\]"#), .wiki),
        (InlineLinks.rule, .link),
        (EditorSyntax.strike, .strike),
        (EditorSyntax.highlight, .highlight),
        // Before the stars and underscores, tags and dates an address may hold.
        (EditorSyntax.bareURL, .url),
        (EditorSyntax.bold, .bold),
        (EditorSyntax.italic, .italic),
        (EditorSyntax.underscored, .italic),
        (try! NSRegularExpression(pattern: #"(?<![\w/#&])#[\p{L}\p{N}_][\p{L}\p{N}_/-]*"#), .tag),
        (try! NSRegularExpression(pattern: #"(?<![\w/-])\d{4}-\d{2}-\d{2}(?:@\d{1,2}:\d{2})?(?![\w-])"#), .date),
    ]

    private enum Inline {
        case code, footnote, wiki, link, bold, italic, strike, highlight, tag, date, url

        /// Marks around words that may hold any of the others.
        var wraps: Bool { [.bold, .italic, .strike, .highlight].contains(self) }
    }

    func styleInline(_ s: NSTextStorage, _ text: NSString, _ range: NSRange, active: Bool, base: NSFont) {
        guard range.length > 0 else { return }
        // Matching a Swift bridge of the entire storage for every inline
        // rule can copy the whole note per line. Keep offsets in UTF-16.
        let string = text.substring(with: range)
        let local = NSRange(location: 0, length: range.length)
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
        // The marks around bold, struck or highlighted words. `paint` gets
        // each run of `r` that shows, with its font.
        func wrap(_ r: NSRange, mark: Int, _ paint: (NSRange, NSFont) -> Void) {
            s.enumerateAttribute(.font, in: r) { value, run, _ in
                if let font = value as? NSFont, font.pointSize > 1 { paint(run, font) }
            }
            hide(r, open: mark, close: mark)
        }
        // Comments are out of sight, as Obsidian keeps them; the caret's line shows them muted.
        if marks != .show {
            for r in NoteMarks.comments(in: text, range) {
                taken.append(r)
                s.addAttributes(editingLine ? muted : Self.hidden, range: r)
            }
        }
        // The line for those marks: what is taken (code, a link, a footnote, a
        // comment) is one blank, so words around it are still theirs and a
        // `**` inside it never is.
        lazy var blanked: String = {
            let line = NSMutableString(string: string)
            for r in taken {
                line.replaceCharacters(in: NSRange(location: r.location - range.location, length: r.length), with: String(repeating: "\u{FFFC}", count: r.length))
            }
            return line as String
        }()
        for (regex, kind) in Self.rules {
            // A standalone wiki link or code span already owns the whole
            // line. No remaining rule can match outside it or wrap it.
            if taken.first == range { break }
            let source = kind.wraps && !taken.isEmpty ? blanked : string
            for match in regex.matches(in: source, range: local) {
                let m = match.adjustingRanges(offset: range.location)
                let r = m.range
                switch kind {
                case .code:
                    guard free(r) else { continue }
                    taken.append(r)
                    s.addAttributes([.font: MacTokens.mono(base.pointSize * 0.875), .backgroundColor: MacTokens.chipNS, .foregroundColor: MacTokens.ns(.text)], range: r)
                    hide(r, open: 1, close: 1)
                case .footnote:
                    // `[^1]`: a small raised number; its words show on hover (`MacNoteTextView.Hover`).
                    guard free(r), marks != .show else { continue }
                    taken.append(r)
                    let id = m.range(at: 1)
                    hide(r, open: id.location - r.location, close: NSMaxRange(r) - NSMaxRange(id))
                    if !active { footnoteNumber(s, id, base: base) }
                    s.addAttribute(.macFootnote, value: text.substring(with: id), range: r)
                case .wiki:
                    guard free(r) else { continue }
                    taken.append(r)
                    let inner = m.range(at: 1)
                    var target = (text.substring(with: inner).split(separator: "|", maxSplits: 1).first).map(String.init) ?? ""
                    let pipe = (text.substring(with: inner) as NSString).range(of: "|")
                    // In a table's cell the pipe before the alias is escaped: `[[target\|alias]]`.
                    if pipe.location != NSNotFound, target.hasSuffix("\\") { target.removeLast() }
                    let shown = pipe.location == NSNotFound ? inner : NSRange(location: inner.location + pipe.location + 1, length: inner.length - pipe.location - 1)
                    // A link that shows no name would be out of sight and yet in the file.
                    guard shown.length > 0 else { continue }
                    hide(r, open: shown.location - r.location, close: NSMaxRange(r) - NSMaxRange(shown))
                    // An embed is one block, with its own steps (`ImageAtoms`).
                    if text.character(at: r.location) == 33 {
                        s.removeAttribute(.macHiddenMark, range: r)
                        s.removeAttribute(.macMarkPair, range: r)
                    }
                    if !active, pipe.location == NSNotFound, let day = Self.isoDay(target) {
                        // A linked day reads as Tauri's date chip, `Sun, Dec 13`.
                        dayChip(s, shown, label: Self.chipLabel(day), target: target, base: base)
                        pad(shown)
                        fitLabel(s, shown)
                        continue
                    }
                    s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .macLink: target, .cursor: NSCursor.pointingHand], range: shown)
                    underline(s, shown)
                case .link:
                    // A picture, or an embedded file, is no link: its address reads as typed.
                    guard free(r), m.range(at: 1).length == 0 else { continue }
                    let label = m.range(at: 2), dest = m.range(at: 3)
                    let href = text.substring(with: dest)
                    let pdf = InlineLinks.pdf(href)
                    guard label.length > 0 else { continue }
                    taken.append(r)
                    s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .cursor: NSCursor.pointingHand], range: label)
                    underline(s, label)
                    if let pdf {
                        s.addAttribute(.macLink, value: pdf, range: label)
                    } else if href.hasPrefix("http") {
                        s.addAttribute(.macURL, value: href, range: label)
                    } else {
                        s.addAttribute(.macLink, value: href.removingPercentEncoding ?? href, range: label)
                    }
                    hide(r, open: 1, close: NSMaxRange(r) - NSMaxRange(label))
                    mention(s, text, link: r, label: label, href: href, active: active, base: base)
                case .bold, .italic:
                    let bold = MacAppearance.noteFont(base.pointSize, .semibold)
                    let both = MacAppearance.noteItalic(base.pointSize, heavy: true)
                    wrap(r, mark: kind == .bold ? 2 : 1) { run, was in
                        // Code, a day's chip and a footnote's number keep their own size.
                        guard was.pointSize == base.pointSize else { return }
                        // Italic inside bold is both, however deep.
                        let italic = was == bold || was == both ? both : MacAppearance.noteItalic(base.pointSize)
                        s.addAttribute(.font, value: kind == .bold ? bold : italic, range: run)
                    }
                case .strike:
                    wrap(r, mark: 2) { run, _ in
                        s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run)
                        if free(run) { s.addAttribute(.foregroundColor, value: MacTokens.ns(.textSecondary), range: run) }
                    }
                case .highlight:
                    wrap(r, mark: 2) { run, _ in
                        guard s.attribute(.backgroundColor, at: run.location, effectiveRange: nil) == nil else { return }
                        s.addAttribute(.backgroundColor, value: MacTokens.ns(.accentSoft), range: run)
                    }
                case .tag:
                    guard free(r) else { continue }
                    taken.append(r)
                    s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .macChip: MacChip.accent.rawValue,
                                     .font: MacAppearance.noteFont(base.pointSize * 0.875),
                                     .macTag: text.substring(with: NSRange(location: r.location + 1, length: r.length - 1))], range: r)
                    pad(r)
                case .date:
                    // A date in the text reads as Tauri's date chip, on the
                    // neutral surface step; the Markdown stays the ISO date.
                    guard free(r) else { continue }
                    taken.append(r)
                    s.addAttributes([.foregroundColor: MacTokens.ns(.text), .macChip: MacChip.neutral.rawValue,
                                     .font: MacAppearance.noteFont(base.pointSize * 0.875)], range: r)
                    pad(r)
                case .url:
                    guard free(r) else { continue }
                    taken.append(r)
                    s.addAttributes([.foregroundColor: MacTokens.ns(.accent), .macURL: text.substring(with: r),
                                     .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: MacTokens.addressUnderlineNS], range: r)
                }
            }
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
