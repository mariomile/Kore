import AppKit

/// Everything a note's card draws: equal contents at one width are drawn alike.
struct CardContent: Hashable {
    let title: String
    let isPinned: Bool
    let chips: [CardChip]
    let look: NoteLook?
    let tags: [String]
    let day: String
    /// Moves when the text size, the corners or the accent change.
    let inks: Int

    @MainActor private static let kept = DrawingsKept<CardContent, CardDrawing>()

    @MainActor func drawing(width: CGFloat) -> CardDrawing {
        // A link's title may still come: drawn again until it did.
        Self.kept.drawing(of: self, width: width, keeps: { $0.links.isEmpty }) { CardDrawing.card(self, width: width) }
    }

    /// What VoiceOver reads: the card is one button.
    @MainActor func spoken(_ drawing: CardDrawing) -> String { drawing.spoken.joined(separator: ", ") }
}

extension CardDrawing {
    /// How much of a note's start a card shows.
    static let wordsLimit: CGFloat = 180

    /// A note's card under its picture: the title, a typed note's chips, the
    /// start of the note, then its tags and when it changed.
    static func card(_ content: CardContent, width: CGFloat) -> CardDrawing {
        let edge = MacTokens.space4, inner = max(1, width - 2 * edge)
        var card = CardDrawing()
        card.space(edge)
        if content.isPinned {
            card.place(icon: "Pin", .textMuted, in: CGRect(x: edge + inner - pinSide, y: card.height + 2, width: pinSide, height: pinSide))
        }
        card.addLines(title(of: content), x: edge, width: titleWidth(content, width: width))
        if !content.chips.isEmpty {
            card.space(10)
            card.add(chips: content.chips, x: edge, width: inner)
        }
        if let look = content.look, !look.preview.blocks.isEmpty {
            card.space(10)
            card.add(words(of: look, width: inner), x: edge, width: inner, limit: wordsLimit)
        }
        card.space(14)
        card.add(tags: content.tags, day: content.day, x: edge, width: inner)
        card.space(edge)
        return card
    }

    private static let pinSide: CGFloat = 12

    private static func title(of content: CardContent) -> NSAttributedString {
        plain(content.title, MacTokens.textSm, .semibold, ink: .text, wraps: true)
    }

    private static func titleWidth(_ content: CardContent, width: CGFloat) -> CGFloat {
        max(1, width - 2 * MacTokens.space4) - (content.isPinned ? pinSide + MacTokens.space2 : 0)
    }

    /// Where `card` puts the title.
    static func titleBox(_ content: CardContent, width: CGFloat) -> CGRect {
        let room = titleWidth(content, width: width)
        return CGRect(x: MacTokens.space4, y: MacTokens.space4, width: room, height: height(of: title(of: content), width: room))
    }

    private static var chipHeight: CGFloat { lineHeight(MacTokens.text2xs) + 4 }

    /// Chips that wrap onto the next line, one wider than the card cut to it.
    private mutating func add(chips: [CardChip], x: CGFloat, width: CGFloat) {
        let gap: CGFloat = 6, tall = Self.chipHeight
        var at: CGFloat = 0
        for chip in chips {
            let words = NSMutableAttributedString(attributedString: Self.plain(chip.text, MacTokens.text2xs, ink: .textSecondary))
            if let color = chip.color { words.addAttribute(.foregroundColor, value: MacTokens.optionInkNS(color), range: NSRange(location: 0, length: words.length)) }
            let wide = min(Self.width(of: words) + 2 * OptionBadge.padding, width)
            if at > 0, at + wide > width { at = 0; space(tall + gap) }
            chipAt(CGRect(x: x + at, y: height, width: wide, height: tall), words, inset: OptionBadge.padding,
                   tone: chip.color.map(MacTokens.optionWashNS) ?? MacTokens.ns(.surfaceHover), radius: 4)
            at += wide + gap
        }
        space(tall)
    }

    private mutating func chipAt(_ rect: CGRect, _ words: NSAttributedString, inset: CGFloat, tone: NSColor, radius: CGFloat) {
        place(tone: tone, in: rect, radius: radius)
        place(words, in: rect.insetBy(dx: inset, dy: 2))
    }

    /// Two tags at most, the rest a count, and the day at the far end; the
    /// day stays whole and long tags are cut.
    private mutating func add(tags: [String], day: String, x: CGFloat, width: CGFloat) {
        let tall = tags.isEmpty ? Self.lineHeight(MacTokens.text2xs) : Self.chipHeight, line = Self.lineHeight(MacTokens.text2xs)
        let changed = NSMutableAttributedString(attributedString: Self.plain(day, MacTokens.text2xs, ink: .textSecondary))
        changed.addAttribute(.font, value: MacTokens.tabular(MacTokens.scaledInter(MacTokens.text2xs)), range: NSRange(location: 0, length: changed.length))
        let dayWidth = min(Self.width(of: changed), width)
        place(changed, in: CGRect(x: x + width - dayWidth, y: height + (tall - line) / 2, width: dayWidth, height: line))

        let shown = tags.prefix(2).map { tag in
            let color = OptionColor.hashed(tag)
            let name = tag.split(separator: "/").last.map(String.init) ?? tag
            let words = NSMutableAttributedString(attributedString: Self.plain(name, MacTokens.text2xs, ink: .textSecondary))
            words.addAttribute(.foregroundColor, value: MacTokens.optionInkNS(color), range: NSRange(location: 0, length: words.length))
            return (words: words as NSAttributedString, tone: MacTokens.optionWashNS(color))
        }
        let more = tags.count > shown.count ? Self.plain("+\(tags.count - shown.count)", MacTokens.text2xs, ink: .textMuted) : nil
        let gap = MacTokens.space1, moreWidth = more.map { Self.width(of: $0) + gap } ?? 0
        let room = width - dayWidth - 6 - moreWidth - gap * CGFloat(max(0, shown.count - 1))
        var at = x
        for (chip, wide) in zip(shown, Self.shared(room, among: shown.map { Self.width(of: $0.words) + 2 * MacTokens.space2 })) {
            guard wide > 2 * MacTokens.space2 else { continue }
            chipAt(CGRect(x: at, y: height, width: wide, height: tall), chip.words, inset: MacTokens.space2, tone: chip.tone, radius: tall / 2)
            at += wide + gap
        }
        if let more { place(more, in: CGRect(x: at, y: height + (tall - line) / 2, width: moreWidth, height: line)) }
        space(tall)
    }

    /// `room` dealt to pieces that want `widths`: each has what it wants up to
    /// an even share, and what a short one leaves goes to the others.
    static func shared(_ room: CGFloat, among widths: [CGFloat]) -> [CGFloat] {
        var out = widths, left = max(0, room)
        for (done, index) in widths.indices.sorted(by: { widths[$0] < widths[$1] }).enumerated() {
            out[index] = min(widths[index], (left / CGFloat(widths.count - done)).rounded(.down))
            left -= out[index]
        }
        return out
    }
}
