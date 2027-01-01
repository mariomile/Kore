import UIKit

/// What the styler leaves on a line for its fragment to draw.
extension NSAttributedString.Key {
    /// On a list paragraph whose Markdown marker is hidden: what to draw in its gutter.
    static let koreMarker = NSAttributedString.Key("app.kore.marker")
    /// A footnote reference: its id, for the tap that shows its words.
    static let koreFootnote = NSAttributedString.Key("app.kore.footnote")
    /// On a `[[wiki link]]`: its target as written (before `|` and any `#heading`).
    static let koreLink = NSAttributedString.Key("app.kore.link")
    /// On a paragraph holding picture embeds: the pictures drawn above it.
    static let koreImages = NSAttributedString.Key("app.kore.images")
    /// On each line of an X post card: which part of the card it is.
    static let koreCard = NSAttributedString.Key("app.kore.card")
    /// On a paragraph that is one web link: the card drawn above it.
    static let koreLinkCard = NSAttributedString.Key("app.kore.linkCard")
    /// On a paragraph that draws as an `EmbedBlock` (an embedded note, a diagram).
    static let koreBlock = NSAttributedString.Key("app.kore.block")
    /// On a page's title line: its `PageRow`.
    static let korePage = NSAttributedString.Key("app.kore.page")
    /// On a web link's text: the address a tap opens outside Kore.
    static let koreURL = NSAttributedString.Key("app.kore.url")
    /// On a heading's paragraph: its fold chevron.
    static let koreFold = NSAttributedString.Key("app.kore.fold")
    /// On an X post's byline, away from the caret: the byline drawn instead of its text.
    static let koreByline = NSAttributedString.Key("app.kore.byline")
    static let koreTitleIcon = NSAttributedString.Key("app.kore.titleicon")
    /// On a `#tag`: the tag without its `#`.
    static let koreTag = NSAttributedString.Key("app.kore.tag")
    /// On a `---` line away from the caret: the hairline drawn instead of it.
    static let koreRule = NSAttributedString.Key("app.kore.rule")
    /// On a paragraph with `[[YYYY-MM-DD]]` links: the chips drawn for them.
    static let koreChips = NSAttributedString.Key("app.kore.chips")
}

/// A date link drawn as a pill where its hidden syntax starts.
struct DateChip {
    /// A date or a time is the accent's soft pill; a repeat or a medium
    /// priority a quiet one; a high priority carries the destructive ink.
    enum Tone { case accent, neutral, high, tag, mention }

    let label: String
    /// The link's first character, from the start of its paragraph.
    let index: Int
    var icon: String? = nil
    var tone: Tone = .accent
    /// A tag's length: its pill sits behind its own text.
    var length: Int = 0
    /// A mention's site icon, and the letter its tile shows until the icon arrives.
    var favicon: String? = nil
    var letter: String = ""
    static let faviconSize: CGFloat = 18

    static let tagPad: CGFloat = 6
    static let radius: CGFloat = 6
    static var font: UIFont { Tokens.inter(Tokens.bodySize - 2, .medium) }
    static var height: CGFloat { (24 * Tokens.bodySize / 17).rounded() }
    static let iconSize: CGFloat = 13
    static let iconGap: CGFloat = 3

    /// The same chip in a text that starts `offset` characters before.
    func moved(by offset: Int) -> DateChip {
        DateChip(label: label, index: index + offset, icon: icon, tone: tone, length: length, favicon: favicon, letter: letter)
    }

    var width: CGFloat {
        ceil((label as NSString).size(withAttributes: [.font: Self.font]).width) + 2 * Tokens.space2
            + (icon == nil ? 0 : Self.iconSize + Self.iconGap)
    }

    /// Whether it is drawn in place of its characters, not behind them.
    var hidesText: Bool { tone != .tag && tone != .mention }

    /// Tauri's date chip: the tag's shape in a neutral fill and the text's ink.
    var fill: UIColor {
        switch tone {
        case .accent: Tokens.chip
        case .tag: Tokens.tagFill
        case .neutral, .high, .mention: Tokens.surfaceActive
        }
    }
    var ink: UIColor {
        switch tone {
        case .accent: Tokens.text
        case .tag: Tokens.accentSoftText
        case .neutral: Tokens.textSecondary
        case .mention: Tokens.text
        case .high: Tokens.destructive
        }
    }
}

final class DateChips: NSObject {
    let chips: [DateChip]
    init(_ chips: [DateChip]) { self.chips = chips }
}

/// A picture drawn inside its line, where its hidden syntax starts.
struct InlineImage {
    let source: String
    let size: CGSize
    /// The embed's first character, from the start of its paragraph.
    let index: Int
    /// A face in an X byline: a round tile.
    let round: Bool

    /// The same picture in a text that starts `offset` characters before.
    func moved(by offset: Int) -> InlineImage { InlineImage(source: source, size: size, index: index + offset, round: round) }
}

final class EmbedImages: NSObject {
    let blocks: [EmbedImage]
    let inline: [InlineImage]
    /// The paragraph's indent, where the pictures above it start.
    let indent: CGFloat

    init(_ blocks: [EmbedImage], inline: [InlineImage], indent: CGFloat) {
        self.blocks = blocks
        self.inline = inline
        self.indent = indent
    }
}

final class CardPart: NSObject {
    let first: Bool
    let last: Bool
    /// A callout's ink: the card is a wash of it. Nil: the plain surface step.
    let tone: UIColor?
    /// A callout's icon, drawn at the start of its first line.
    let icon: String?
    /// A callout's name, drawn after the icon when it has no title.
    let label: String?

    /// A table row: drawn as Tauri's bordered grid, not a filled card.
    let grid: Bool
    /// A table row's column edges inside the grid, from the text column's
    /// left edge (empty while the row shows its raw pipes).
    let columns: [CGFloat]
    /// A table row's cells, drawn above its folded line when they wrap.
    let cells: TableCells?
    /// The room those cells take, or took before the caret came to the row.
    let room: TableRowRoom?
    /// What the row's Markdown leaves empty of that room.
    let spare: CGFloat
    /// How far a table wider than the page is scrolled; nil when it fits.
    let scroll: TableScroll?
    /// How far in from the text column's left edge the card starts.
    let inset: CGFloat
    /// The room above the card's first line that stays outside the card.
    let marginAbove: CGFloat
    /// Its pictures step back: the words around them are being edited.
    let dimmed: Bool
    /// A card with a ground of its own, not a table's grid.
    var filled: Bool { !grid }

    init(first: Bool, last: Bool, tone: UIColor? = nil, icon: String? = nil, label: String? = nil, grid: Bool = false, columns: [CGFloat] = [], cells: TableCells? = nil, room: TableRowRoom? = nil, spare: CGFloat = 0, scroll: TableScroll? = nil, inset: CGFloat = 0, marginAbove: CGFloat = 0, dimmed: Bool = false) {
        self.first = first
        self.last = last
        self.tone = tone
        self.icon = icon
        self.label = label
        self.grid = grid
        self.columns = columns
        self.cells = cells
        self.room = room
        self.spare = spare
        self.scroll = scroll
        self.inset = inset
        self.marginAbove = marginAbove
        self.dimmed = dimmed
    }
}

final class ListMarker: NSObject {
    let kind: NoteLine.Item.Mark
    /// How far left of the line's words the mark's own column starts.
    let room: CGFloat
    /// The face of the words it is level with.
    let font: UIFont
    /// Its children are folded away: a bullet draws Tauri's collapsed ring.
    var folded = false

    init(kind: NoteLine.Item.Mark, room: CGFloat, font: UIFont = Tokens.prose(Tokens.bodySize)) {
        self.kind = kind
        self.room = room
        self.font = font
    }
}

/// The note icon at the start of the title line: the glyph and the room its
/// line keeps for it.
final class TitleIcon: NSObject {
    let glyph: String
    let size: CGFloat

    init(glyph: String, size: CGFloat) {
        self.glyph = glyph
        self.size = size
    }

    var glyphSize: CGSize { NSAttributedString(string: glyph, attributes: [.font: UIFont.systemFont(ofSize: size * 0.85)]).size() }
    /// The glyph's width and a gap, as the line's first-line indent.
    var room: CGFloat { ceil(glyphSize.width) + Tokens.space2 }
}
