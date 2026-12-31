import AppKit

/// What `MacMarkerFragment` draws in a list line's gutter.
final class MacListMarker: NSObject {
    let kind: NoteLine.Item.Mark
    /// Where its line starts in the text column: under the words of the item
    /// that holds it, a box flush with them and a dot a little in.
    let start: CGFloat
    /// The marker's centre in the text column.
    var center: CGFloat { start + (kind == .bullet ? ListColumns.dotInset + ListColumns.dotSize / 2 : MacMarkerFragment.box / 2) }
    /// A bullet with lines nested under it: a click folds it (Meowdown's
    /// `data-list-collapsable`).
    let foldable: Bool
    /// Folded shut, written `+` in the file as on Tauri: its nested lines are hidden.
    let folded: Bool
    /// The marker's centre from its line's top, beside a card; nil beside words.
    let top: CGFloat?
    /// The face of the words it is level with.
    let font: NSFont
    init(kind: NoteLine.Item.Mark, start: CGFloat, foldable: Bool = false, folded: Bool = false, top: CGFloat? = nil, font: NSFont = MacTokens.inter(MacMarkdownStyler.bodySize)) {
        self.kind = kind; self.start = start; self.foldable = foldable; self.folded = folded; self.top = top; self.font = font
    }
}

extension NSAttributedString.Key {
    static let macMarker = NSAttributedString.Key("app.kore.mac.marker")
    /// On a `[[link]]`'s shown text: its target as written.
    static let macLink = NSAttributedString.Key("app.kore.mac.link")
    /// On a web link's text: the address.
    static let macURL = NSAttributedString.Key("app.kore.mac.url")
    /// On a `#tag`: the tag without its `#`.
    static let macTag = NSAttributedString.Key("app.kore.mac.tag")
    /// On a callout's lines: the tinted block `MacMarkerFragment` draws.
    static let macBlock = NSAttributedString.Key("app.kore.mac.block")
    /// A link card's address, on a line that is only that link.
    static let macCard = NSAttributedString.Key("app.kore.mac.card")
    static let macCardPicture = NSAttributedString.Key("app.kore.mac.cardPicture")
    /// A Preview line's post or video (`MacPostEmbed`).
    static let macPost = NSAttributedString.Key("app.kore.mac.post")
    /// A page inside the note, drawn as its card (`MacPageCard`).
    static let macPage = NSAttributedString.Key("app.kore.mac.page")
    /// An image embed on a line that is only that embed.
    static let macImage = NSAttributedString.Key("app.kore.mac.image")
    /// A collection fence's first line: the card the text view lays over it.
    static let macEmbed = NSAttributedString.Key("app.kore.mac.embed")
    /// On the note's own title: it stands as high with hidden properties over it or none.
    static let macTitle = NSAttributedString.Key("app.kore.mac.title")
    /// On a heading with a section under it: its arrow (`MacFoldMark`).
    static let macFold = NSAttributedString.Key("app.kore.mac.fold")
    /// On a line kept out of sight: nothing of it is drawn (MacUnseenFragment).
    static let macUnseen = NSAttributedString.Key("app.kore.mac.unseen")
    /// A `---` line drawn as Tauri's divider (MacRuleFragment).
    static let macRule = NSAttributedString.Key("app.kore.mac.rule")
    /// On a tag or a date: the pill `MacMarkerFragment` draws behind it.
    static let macChip = NSAttributedString.Key("app.kore.mac.chip")
    /// On a chip that reads as another text (a linked day): the label drawn in it.
    static let macChipLabel = NSAttributedString.Key("app.kore.mac.chipLabel")
    /// On a mention's words: its address, for the site icon drawn in its pill.
    static let macMention = NSAttributedString.Key("app.kore.mac.mention")
    /// On a table row: the grid `MacMarkerFragment` draws around it.
    static let macTable = NSAttributedString.Key("app.kore.mac.table")
    /// On a task's marker: the line's start, for a click on the box.
    static let macTask = NSAttributedString.Key("app.kore.mac.task")
    /// A footnote reference's id: its words show on hover.
    static let macFootnote = NSAttributedString.Key("app.kore.mac.footnote")
    /// Marks out of sight among a line's words (`**`, `[[`, a link's address): the caret has one place around a run of them (`HiddenMarks`).
    static let macHiddenMark = NSAttributedString.Key("app.kore.mac.hiddenMark")
    /// On the first character of each hidden mark: the mark it goes with (`MarkPair`).
    static let macMarkPair = NSAttributedString.Key("app.kore.mac.markPair")
}

/// The pill drawn behind a tag or a date (Tauri's tag and date chips).
enum MacChip: Int {
    /// A tag, a date, a web link's mention (its own round pill with the site's icon).
    case accent, neutral, mention
    static let padding: CGFloat = 5
    static let radius: CGFloat = 6
}

/// A callout line's share of its tinted block.
/// A table row: whether it is the header (drawn on a surface tone) and
/// whether it closes the table.
final class MacTableRow: NSObject {
    let first: Bool
    let last: Bool
    /// The row's words, when they wrap inside their columns: set again under
    /// words being composed, which keep the line's look.
    var cells: TableCells?
    /// How far a table wider than the page is scrolled; nil when it fits.
    let scroll: TableScroll?
    /// The columns' edges from the text column's left; empty where the row
    /// shows its Markdown.
    let columns: [CGFloat]
    init(first: Bool, last: Bool, columns: [CGFloat], cells: TableCells? = nil, scroll: TableScroll? = nil) {
        self.first = first; self.last = last; self.columns = columns; self.cells = cells; self.scroll = scroll
    }
}

final class MacBlock: NSObject {
    let kind: String
    let first: Bool
    let last: Bool
    /// `padding: 0.6em 1em` at 16 pt, the block's gap to its neighbours, and
    /// the room the title's icon takes.
    static let padding: CGFloat = 16
    static let inner: CGFloat = 10
    static let outer: CGFloat = 6
    static let iconWidth: CGFloat = 24
    static let iconSize: CGFloat = 16
    static let radius: CGFloat = 6
    /// A code block's kind and its `padding: 0.75em` at 16 pt.
    static let code = "code"
    static let codeInner: CGFloat = 12
    /// An X post saved as Markdown: one surface step up, radius-xl, Tauri's
    /// `1rem` inside it.
    static let post = "x-post"
    static let postPad: CGFloat = 10
    /// From the text column's left: where the block starts (a post under a bullet).
    let inset: CGFloat
    /// An X post's first line, drawn instead of its text.
    var byline: MacXByline?
    /// On the title of a callout with a fold sign: whether it is folded,
    /// for the chevron after its last word.
    var isShut: Bool?
    /// The post's words are open for editing: its pictures step back and
    /// Done stands where its day was.
    var isEditing = false
    init(kind: String, first: Bool, last: Bool, inset: CGFloat = 0) { self.kind = kind; self.first = first; self.last = last; self.inset = inset }

    var icon: String { Self.icon(for: kind) }

    /// The Solar glyph Tauri draws for the kind (callouts.css).
    static func icon(for kind: String) -> String {
        switch kind {
        case "abstract", "summary", "tldr": "Sym-clipboard-list"
        case "info": "Info"
        case "todo": "CheckCircle"
        case "tip", "hint", "important": "Sym-fire"
        case "success", "check", "done": "Check"
        case "question", "help", "faq": "Sym-question"
        case "warning", "caution", "attention": "AlertTriangle"
        case "failure", "fail", "missing": "Close"
        case "danger", "error": "Bolt"
        case "bug": "Sym-bug"
        case "example": "List"
        case "quote", "cite": "Quote"
        default: "Pencil"
        }
    }
}
