import AppKit

/// Live Markdown for the Mac editor, the AppKit twin of the iPhone's
/// `MarkdownStyler`: the text stays the exact Markdown on disk and only its
/// attributes change. Away from the caret the syntax disappears (`#`, `**`,
/// `[[ ]]`, list and task markers) and bullets and checkboxes are drawn by
/// `MacMarkerFragment`; the caret's line shows its Markdown, muted, so it
/// stays editable. Sizes are the Tauri Mac prose at Small (16 pt at a 1.7 line), a step up at Medium.
///
/// Speed: a keystroke restyles only its own paragraph and its neighbours;
/// an edit that can open or close a block (a fence, the frontmatter)
/// restyles the note. A whole-note style does the first screens at once and
/// the rest in small slices on the next turns of the run loop, so a long
/// note opens in the time of a short one.
final class MacMarkdownStyler: NSObject, NSTextStorageDelegate {
    /// The caret's offset; its line shows its Markdown. Nil: the note reads clean.
    var caret: Int?
    /// Where words just typed at the caret end: it stands there, but is told
    /// after the line is drawn.
    var typedTo: Int?
    /// The note's first `# ` line is its title, drawn at `--text-subject`.
    var titleFromFirstHeading = true
    /// Room under the title heading for the note's properties (Tauri's
    /// editor-note-properties slot between the H1 and the body).
    var titleGap: CGFloat = 0
    /// The file an image embed names (the vault's attachment lookup).
    var imageURL: ((String) -> URL?)?
    /// Site icons, previews and embeds may reach the web: false in a private
    /// note. Read from the note's own frontmatter on every whole restyle, so
    /// a note made private while it is open stops at once.
    private(set) var previewsAllowed = true
    /// The text belongs to a private note but comes without its frontmatter
    /// (an earlier version).
    var isPrivateExcerpt = false
    /// Blocks stand as live cards; false where no view lays them (an earlier
    /// version), so they read as typed.
    var drawsCards = true
    /// Lines took their style late, the end of a long note a beat after it
    /// opened or changed whole, or one the caret had left over the window:
    /// what they hide is known only now.
    var onStyledLate: (() -> Void)?
    /// The room a collection fence's card takes (its rows are the vault's).
    var embedHeight: ((CollectionFence) -> CGFloat)?
    /// The cards of the note's blocks, by `MacEmbedBlock.key` and which of
    /// the blocks with the same text it is.
    var embeds: [String: MacEmbedBlock] = [:]
    var hasEmbedCards: Bool { !embeds.isEmpty }

    /// Kept players can be off screen for hundreds of scroll events. Only a
    /// change to the text or its attributes can remove their cards.
    private var placedBlocks: Set<MacEmbedBlock>?

    func blocksInNote(_ storage: NSTextStorage) -> Set<MacEmbedBlock> {
        if let placedBlocks { return placedBlocks }
        var found = Set<MacEmbedBlock>()
        storage.enumerateAttribute(.macEmbed, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let block = value as? MacEmbedBlock { found.insert(block) }
        }
        placedBlocks = found
        return found
    }

    /// Headings folded shut (heading-fold-plugin), by their line as typed.
    var foldedHeadings: Set<String> = []
    /// The headings and bullets folded now (MacFolds). Moves with edits.
    var folds: [FoldSection] = []
    /// The callouts with a fold sign (MacCalloutFolds). Moves with edits.
    var calloutFolds: [FoldSection] = []
    /// The keys of the callouts and pages a press turned from how they start.
    var toggledFolds: Set<String> = [] {
        didSet { if toggledFolds != oldValue { onFoldsToggled?(toggledFolds) } }
    }
    var onFoldsToggled: ((Set<String>) -> Void)?
    /// The block the editor is zoomed into (block-zoom-plugin): only its
    /// lines show, its first reading as the page's title. A view state: the
    /// Markdown never changes. Moves with edits.
    private(set) var zoom: NSRange?
    /// The post whose words are open for editing (`MacPostWords`), and the
    /// room each run of them keeps for its field. Moves with edits.
    var openWords: OpenWords?
    struct OpenWords {
        /// The start of the post's byline.
        var post: Int
        var fields: [(range: NSRange, height: CGFloat)]
    }
    /// The pages inside the note, each drawn as a card (page-block-plugin):
    /// all of a closed one, the title of one open where it is. The page the
    /// zoom is in has none. Kept in step with edits.
    private(set) var pages: [PageBlocks.Page] = []
    /// The pages whose lines show, full size or where they are.
    var openPages: PageBlocks.Open { .init(zoom: zoom, inPlace: toggledFolds) }
    /// Off where a page's lines must show, as in an earlier version's text.
    var cardsPages = true
    /// The lines of cards, folds and lists that came, went or changed with an
    /// edit elsewhere: `settle` lays them out again once the edit is done.
    /// Apart when far from each other: a write can change both ends of a note.
    private(set) var movedLines: [NSRange] = []
    /// The lines the caret left or entered while they were over the screen,
    /// not styled for it yet: they take their look as they come in sight.
    private var unseenLines = IndexSet()
    /// The list item the zoom shows, while lines are styled: its lines drop
    /// the whitespace that nests them (block-zoom.css `.kore-zoom-root`).
    var zoomed: ZoomedItem?
    /// The lines of one pass ask which post they are in once.
    var xWalks = LazyWalks()
    /// The caret is on the line being styled. Words kept out of sight (a
    /// `%%comment%%`, a `![[Note]]` line under its card) show there even
    /// with the syntax always hidden: they are content, and must stay editable.
    var editingLine = false
    var currentText: NSString = ""
    /// Attributes laid over the styling wherever it lands (a version's diff
    /// washes): kept through every restyle and tail slice.
    var overlays: [(range: NSRange, attributes: [NSAttributedString.Key: Any])] = []
    /// The text column's width as laid out now: tables and images fit it.
    private(set) var columnWidth: CGFloat = MacTokens.readingWidth
    /// The picture whose edge is being pulled, by its embed's start, and its
    /// width now: its line draws it, the text says so on release.
    var stretched: (at: Int, width: CGFloat)?
    /// The columns of the table styled last, kept from one pass to the next:
    /// a long table styles over many, and each would measure all of it.
    var tables = EditorSyntax.TableLayout()
    /// The table's columns as they were drawn before words being composed in it.
    var composedTable: EditorSyntax.TableLayout?
    /// The table rows being styled, as they were before.
    var drawnRows = DrawnRows()
    func tablePage(in storage: NSTextStorage) -> EditorSyntax.TablePage {
        EditorSyntax.TablePage(width: columnWidth, pad: MacTokens.space3, margin: MacTokens.space2, measure: { [unowned self] in cellWidth($0, header: $1) }, added: letters.width, caret: caret) { [drawnRows, unseenLines] rows in
            // A row over the window can still have the look of before.
            guard let row = (rows.first { !unseenLines.contains($0.location) } ?? rows.first)?.location else { return nil }
            return drawnRows.tables[row] ?? Self.tableRow(at: row, in: storage).map { .init(scroll: $0.scroll) }
        }
    }

    /// The row of a table drawn at `location`.
    static func tableRow(at location: Int, in storage: NSAttributedString) -> MacTableRow? {
        guard location < storage.length else { return nil }
        return storage.attribute(.macTable, at: location, effectiveRange: nil) as? MacTableRow
    }
    private let letters = LetterWidths(regular: MacAppearance.noteFont(MacMarkdownStyler.bodySize), heavy: MacAppearance.noteFont(MacMarkdownStyler.bodySize, .semibold),
                                       tracking: MacTokens.trackingSnug * MacMarkdownStyler.bodySize)

    /// Prose size: 18 pt, or Settings > Appearance > Text size (16 / 20).
    static var bodySize: CGFloat { (MacTokens.textBase * MacAppearance.textScale).rounded() }
    /// Code and footnotes, a step under the prose.
    static var smallSize: CGFloat { bodySize * 0.875 }
    let body = MacAppearance.noteFont(MacMarkdownStyler.bodySize)
    lazy var lineSpacing: CGFloat = max(0, (Self.bodySize * MacAppearance.lineSpacing.multiple).rounded() - ceil(body.ascender - body.descender + body.leading))
    /// How tall words of plain text stand, as TextKit sets them: it rounds a
    /// font's measures its own way, a point off their sum in some.
    private(set) lazy var wordHeight: CGFloat = {
        let content = NSTextContentStorage(), layout = NSTextLayoutManager(), container = NSTextContainer(size: .zero)
        content.addTextLayoutManager(layout)
        layout.textContainer = container
        content.attributedString = NSAttributedString(string: "x", attributes: [.font: body])
        layout.ensureLayout(for: content.documentRange)
        let line = layout.textLayoutFragment(for: content.documentRange.location)?.textLineFragments.first
        return line?.typographicBounds.height ?? ceil(body.ascender - body.descender + body.leading)
    }()
    /// A whole line of plain text, its spacing included.
    var lineHeight: CGFloat { wordHeight + lineSpacing }
    /// From a list's mark to its words (`1lh`).
    lazy var listStep: CGFloat = (Self.bodySize * MacTokens.leadingRelaxed).rounded()
    /// Where the lines of the note's lists start, as the page draws them.
    var columns = ListColumns()
    private lazy var columnSizes = ListColumns.Sizes(step: listStep, digit: shownWidth("0"), tail: shownWidth(".") + MacTokens.space2, page: MacPageCard.gap)
    /// The widths of marks shown as typed, measured once.
    private var shownWidths: [String: CGFloat] = [:]
    let blockGap: CGFloat = 6
    /// The items of a list stand closer than blocks do.
    let itemGap: CGFloat = 2

    let marks = MacAppearance.marks
    private(set) var fences: [NSRange] = []
    private(set) var frontmatter: NSRange?
    /// Where the unstyled rest of the note starts, while slices remain.
    private(set) var tail: Int?
    /// Rows under the screen of tables whose columns moved: styled a slice at
    /// a time as the tail is, before it.
    private var laterRows = IndexSet()
    private var isBehind: Bool { tail != nil || !laterRows.isEmpty }
    /// Where the first paragraph in the window starts; nil styles the lines
    /// over it at once, whatever becomes of the caret.
    var windowStart: (() -> Int?)?
    /// Where the text on screen ends; nil styles a long table all at once.
    var screenEnd: (() -> Int?)?
    /// Told where an edit is, how many characters it took and how many more it left.
    var onEdit: ((_ location: Int, _ removed: Int, _ delta: Int) -> Void)?
    private weak var tailStorage: NSTextStorage?
    private var tailRun = 0
    /// Kept tabs retain their editing session. Invalidate any queued slice
    /// when hidden and resume at the same paragraph when shown again.
    var tailPaused = false {
        didSet {
            guard oldValue != tailPaused, isBehind else { return }
            tailRun += 1
            if !tailPaused { scheduleTail(tailRun) }
        }
    }
    /// Characters styled at once on a whole-note style, then per slice.
    static let firstChars = 5_000, sliceChars = 3_000

    // MARK: Attributes

    private struct ParagraphKey: Hashable { let head, first, before, after, spacing: CGFloat }
    /// Paragraph styles are immutable once made: one per shape, shared by
    /// every line that has it (a long note has thousands of lines, a few shapes).
    private var paragraphs: [ParagraphKey: NSParagraphStyle] = [:]

    func paragraph(head: CGFloat = 0, first: CGFloat? = nil, before: CGFloat = 0, after: CGFloat? = nil, spacing: CGFloat? = nil) -> NSParagraphStyle {
        let key = ParagraphKey(head: head, first: first ?? head, before: before, after: after ?? blockGap, spacing: spacing ?? lineSpacing)
        if let made = paragraphs[key] { return made }
        let made = makeParagraph(head: head, first: first, before: before, after: after, spacing: spacing)
        paragraphs[key] = made
        return made
    }

    private func makeParagraph(head: CGFloat, first: CGFloat?, before: CGFloat, after: CGFloat?, spacing: CGFloat?) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = spacing ?? lineSpacing
        p.paragraphSpacing = after ?? blockGap
        p.paragraphSpacingBefore = before
        p.headIndent = head
        p.firstLineHeadIndent = first ?? head
        return p
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: body,
            .foregroundColor: MacTokens.ns(.text),
            .paragraphStyle: paragraph(),
            .kern: MacTokens.trackingSnug * Self.bodySize,
        ]
    }

    static let hidden: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 0.01),
        .foregroundColor: NSColor.clear,
        .kern: 0,
    ]

    var muted: [NSAttributedString.Key: Any] { [.foregroundColor: MacTokens.ns(.textMuted)] }

    private var hiddenMarker = HiddenMarker()

    /// A marker that takes no room but keeps the height of a line in `font`
    /// (the body's), so the caret of a line with no words yet is text height.
    /// Each character gives back its own width, the most it can. TextKit stands
    /// a caret halfway through what follows a character, so with words after the
    /// mark its last one is `hidden` instead: the caret stood on their first letter.
    func collapse(_ s: NSTextStorage, _ range: NSRange, in font: NSFont? = nil) {
        hiddenMarker.hide(range, of: s, in: font ?? body, hidden: Self.hidden)
    }

    private func shownWidth(_ mark: String) -> CGFloat {
        if let known = shownWidths[mark] { return known }
        let width = (mark as NSString).size(withAttributes: [.font: body, .kern: MacTokens.trackingSnug * Self.bodySize]).width
        shownWidths[mark] = width
        return width
    }

    /// A list mark shown as typed, in all the `room` up to the words, which
    /// stand where they do beside a dot. What is left goes before its space: a
    /// caret stands halfway through what follows a character.
    func showMark(_ storage: NSTextStorage, _ marker: NSRange, room: CGFloat) {
        storage.addAttributes(muted, range: marker)
        let mark = (storage.string as NSString).substring(with: marker)
        let last = marker.location + mark.utf16.count - mark.utf16.reversed().prefix { $0 == 32 || $0 == 9 }.count - 1
        storage.addAttribute(.kern, value: MacTokens.trackingSnug * Self.bodySize + max(0, room - shownWidth(mark)), range: NSRange(location: last, length: 1))
    }

    /// The mark that opens a line of `content`: shown muted on the caret's
    /// line, else out of sight. With no words after it, it holds the place of
    /// their first letter, so that letter moves neither the caret nor the page.
    func styleLead(_ s: NSTextStorage, _ marker: NSRange, of content: NSRange, active: Bool, words font: NSFont) {
        if active {
            s.addAttributes(muted, range: marker)
        } else if NSMaxRange(marker) == NSMaxRange(content) {
            collapse(s, marker, in: font)
        } else {
            s.addAttributes(Self.hidden, range: marker)
        }
    }

    // MARK: Entry points

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        placedBlocks = nil
        guard editedMask.contains(.editedCharacters) else { return }
        let text = textStorage.string as NSString
        // A first load without a fence or frontmatter would otherwise take
        // the local-edit path, styling the entire document synchronously.
        if delta == text.length, delta > Self.firstChars {
            tables = EditorSyntax.TableLayout()
            textStorage.setAttributes(baseAttributes, range: editedRange)
            restyleAll(textStorage)
            return
        }
        let lines = text.paragraphRange(for: editedRange)
        composedTable = composing?() == true ? composedTable ?? tables : nil
        let tableChange = tables.edit(text, lines, delta: delta, on: tablePage(in: textStorage))
        let touched = text.substring(with: lines)
        // AppKit can tell of letters after the caret as edited too: only `delta` is new.
        typedTo = delta > 0 && caret == editedRange.location ? editedRange.location + delta : nil
        if let old = caret, old > editedRange.location { caret = max(editedRange.location, old + delta) }
        // An equal embed typed or pasted above another shifts which is which.
        let twinned = touched.components(separatedBy: "\n").contains {
            LineEmbed($0).map { twins(of: $0, before: text.length, in: text) > 1 } ?? false
        }
        // Only the hidden properties say something else: the note under them just moves.
        let properties = editedProperties(text, editedRange, delta: delta)
        if let properties { frontmatter = properties }
        var whole = twinned || touched.contains("```") || touched.contains("~~~") || (properties == nil && frontmatter.map { lines.location <= NSMaxRange($0) } ?? false)
        // Lines can also close the properties of a note that only opened them.
        if !whole { whole = frontmatter != Self.frontmatterRange(text) || (frontmatter == nil && allowsPreviews(text) != previewsAllowed) }
        // Before the whole note restyles too: the zoom and a post's open words
        // are not read from the text again, they only move with it.
        shiftBlocks(at: editedRange.location, removed: editedRange.length - delta, by: delta, in: text)
        if let zoomed = zoom {
            let moved = BlockModel.moved(zoomed, replacing: NSRange(location: editedRange.location, length: editedRange.length - delta), by: delta, in: text)
            zoom = moved.zoom
            if moved.elsewhere { whole = true }
        }
        columns.move(editedRange, replaced: editedRange.length - delta)
        if let from = tail, editedRange.location < from { tail = max(editedRange.location, from + delta) }
        if !laterRows.isEmpty {
            let replaced = editedRange.length - delta
            laterRows.remove(integersIn: editedRange.location..<(editedRange.location + replaced))
            laterRows.shift(startingAt: editedRange.location + replaced, by: delta)
        }
        // A mark that went is not among the lines the edit left.
        if !whole { whole = fences != BlockModel.fences(in: text, after: frontmatter) }
        // An input method is composing (Japanese, Chinese, dictation, an
        // accent held down): styling now would wipe its underline and move
        // its text. The lines wait until it commits (flushComposition).
        if composing?() == true {
            if whole { heldAll = true }
            if tableChange != .words { heldColumns = true }
            held = held.map { min($0, editedRange.location) } ?? editedRange.location
            composeCells(textStorage, text, editedRange)
            return
        }
        if whole {
            restyleAll(textStorage)
            return
        }
        var range = lines
        if range.location > 0 { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: range.location - 1, length: 0))) }
        // An edit that ends in a newline leaves the rest of its line on the next one.
        // Not a key in a table's row, which TextKit can report as the whole row.
        if tableChange != .words { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: NSMaxRange(editedRange), length: 0))) }
        if NSMaxRange(range) < text.length { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: NSMaxRange(range), length: 0))) }
        if let refolded = refoldedLines(in: range, of: text) {
            range = NSUnionRange(range, refolded)
            settleLater(refolded)
        }
        // An X post's lines draw as one card: an edit in it restyles it whole.
        // The list item over it keeps more room for it.
        if let card = EditorSyntax.xCard(text, lines) {
            range = NSUnionRange(range, card.item)
            if card.item.location > 0 { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: card.item.location - 1, length: 0))) }
        }
        // A card is drawn from all the lines of its fence, on the first. With
        // the caret among them they show as written.
        for fence in fences where NSIntersectionRange(fence, lines).length > 0 && caret.map({ NSLocationInRange($0, fence) }) != true { range = NSUnionRange(range, fence) }
        // A table's columns are as wide as its widest cells: its rows restyle
        // together, unless an edit's new words leave the columns in place.
        tableRows(after: tableChange, touching: range, in: textStorage).forEach { range = NSUnionRange(range, $0) }
        let paged = repaged(around: lines, touched: touched, in: text)
        if let paged {
            range = NSUnionRange(range, paged)
            settleLater(paged)
        }
        // What is in a page starts further in than what is in an item.
        if paged != nil || !columns.stand(after: editedRange, replaced: editedRange.length - delta, in: text) { readLists(around: range, in: textStorage) }
        style(textStorage, in: range, editedOn: lines)
    }

    /// Styles `range` after an edit on `lines`, with the heading or bullet
    /// over them: what it holds may begin or end there.
    private func style(_ storage: NSTextStorage, in range: NSRange, editedOn lines: NSRange) {
        guard let head = Self.head(over: lines, in: storage.string as NSString) else { return style(storage, in: range) }
        let drew = Self.drawsFold(head, in: storage)
        style(storage, in: NSUnionRange(range, head))
        if Self.drawsFold(head, in: storage) != drew { settleLater(head) }
    }

    private func listColumns(_ text: NSString) -> ListColumns {
        ListColumns(text, skipping: (frontmatter, fences), sizes: columnSizes)
    }

    /// Reads the lists again after an edit in `lines`. The other lines that
    /// start elsewhere now, as far as the screen shows, are styled by `settle`
    /// alone: twice in one key is too slow in a long list.
    private func readLists(around lines: NSRange, in storage: NSTextStorage) {
        let text = storage.string as NSString, drawn = columns
        columns = listColumns(text)
        guard let moved = columns.moved(since: drawn), let shown = untilScreenEnd(text.paragraphRange(for: moved), in: storage),
              NSUnionRange(lines, shown) != lines else { return }
        settleLater(shown)
    }

    /// The table rows to style again after an edit that did `change`, as far
    /// as the screen shows; the ones under it follow a slice at a time.
    private func tableRows(after change: EditorSyntax.TableLayout.Change, touching lines: NSRange, in storage: NSTextStorage) -> [NSRange] {
        let isDrawn = { (row: NSRange) in storage.attribute(.macTable, at: row.location, effectiveRange: nil) != nil }
        return tables.rows(after: change, touching: lines, in: storage.string as NSString, isDrawn: isDrawn).compactMap { rows in
            let shown = untilScreenEnd(rows.range, in: storage)
            if rows.turned, let shown { settleLater(shown) }
            return shown
        }
    }

    /// The part of `block` down to the end of the screen, all of it when it is
    /// short; the rest is left for later.
    private func untilScreenEnd(_ block: NSRange, in storage: NSTextStorage) -> NSRange? {
        guard block.length > Self.sliceChars, let screen = screenEnd?() else { return block }
        let text = storage.string as NSString
        let shown = min(max(block.location, Self.paragraphEnd(after: min(screen, text.length), in: text)), NSMaxRange(block))
        // What the tail holds is styled with it.
        let end = min(NSMaxRange(block), tail ?? text.length)
        if shown < end {
            let wasBehind = isBehind
            laterRows.insert(integersIn: shown..<end)
            tailStorage = storage
            if !wasBehind { scheduleTail(tailRun) }
        }
        return shown > block.location ? NSRange(location: block.location, length: shown - block.location) : nil
    }

    // MARK: Pages inside the note

    /// The cards worked out again after an edit on `lines`; the lines of
    /// every card that came, went, or holds the edit, or nil.
    private func repaged(around lines: NSRange, touched: String, in text: NSString) -> NSRange? {
        guard !pages.isEmpty || touched.contains("^page-") else { return nil }
        let old = pages
        pages = cardedPages(in: text)
        let changed = old.filter { !pages.contains($0) && NSMaxRange($0.block) <= text.length }
            + pages.filter { !old.contains($0) || NSIntersectionRange($0.card, lines).length > 0 }
        guard let first = changed.first else { return nil }
        return text.paragraphRange(for: changed.dropFirst().reduce(first.block) { NSUnionRange($0, $1.block) })
    }

    private func cardedPages(in text: NSString) -> [PageBlocks.Page] {
        guard cardsPages else { return [] }
        return PageBlocks.cards(PageBlocks.all(in: text, skipping: (frontmatter, fences)), open: openPages)
    }

    /// Opens `page` where it is, or closes it.
    func turn(_ page: PageBlocks.Page, in storage: NSTextStorage) {
        toggledFolds.formSymmetricDifference([page.id])
        pages = cardedPages(in: storage.string as NSString)
        restyle(page.block, in: storage)
    }

    private func settleLater(_ lines: NSRange) {
        func isNear(_ moved: NSRange) -> Bool { max(moved.location, lines.location) - min(NSMaxRange(moved), NSMaxRange(lines)) < NSTextStorage.linesApart }
        let joined = movedLines.filter(isNear).reduce(lines, NSUnionRange)
        movedLines = movedLines.filter { !isNear($0) } + [joined]
    }

    /// Lines hidden, shown or moved by an edit elsewhere (a card's own lines, a
    /// folded section's, a list's) take their new height only in an edit of their own.
    func settle(in storage: NSTextStorage) {
        let moved = movedLines
        movedLines = []
        for lines in moved {
            let range = NSIntersectionRange(lines, NSRange(location: 0, length: storage.length))
            if range.length > 0 { restyle(range, in: storage) }
        }
    }

    var hasUnseenLines: Bool { !unseenLines.isEmpty }

    func hasUnseenLines(in shown: NSRange) -> Bool {
        Range(shown).map { unseenLines.intersects(integersIn: $0) } ?? false
    }

    /// Styles those of the unseen lines that are now in `shown`.
    func styleUnseenLines(in shown: NSRange, of storage: NSTextStorage) {
        let text = storage.string as NSString
        guard let seen = Range(text.paragraphRange(for: shown)) else { return }
        let due = unseenLines.intersection(IndexSet(integersIn: seen))
        guard !due.isEmpty else { return }
        storage.beginEditing()
        for lines in due.rangeView { style(storage, in: text.paragraphRange(for: NSRange(lines))) }
        storage.endEditing()
        // Unseen until all are styled: a table's rows take their scroll from one in sight.
        unseenLines.subtract(due)
        onStyledLate?()
    }

    /// True while the text view holds marked (composing) text.
    var composing: (() -> Bool)?
    /// Where the edits made while composing start; their lines style on commit.
    private var held: Int?
    private var heldAll = false
    /// They moved a table's columns, or its rows.
    private var heldColumns = false

    /// The composition committed or ended: style what it typed.
    func flushComposition(_ storage: NSTextStorage, caret at: Int) {
        guard let from = held else { return }
        held = nil
        let all = heldAll
        heldAll = false
        let columns = heldColumns
        heldColumns = false
        // Once the edit below has ended.
        defer { settle(in: storage) }
        storage.beginEditing()
        defer { storage.endEditing() }
        if all { restyleAll(storage); return }
        let text = storage.string as NSString
        let low = min(from, at, text.length), high = min(max(from, at), text.length)
        let typed = text.paragraphRange(for: NSRange(location: low, length: high - low))
        var range = typed
        if range.location > 0 { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: range.location - 1, length: 0))) }
        if NSMaxRange(range) < text.length { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: NSMaxRange(range), length: 0))) }
        if columns { tableRows(after: .columns, touching: range, in: storage).forEach { range = NSUnionRange(range, $0) } }
        if let refolded = refoldedLines(in: range, of: text) { range = NSUnionRange(range, refolded) }
        readLists(around: range, in: storage)
        style(storage, in: range, editedOn: typed)
    }

    /// Styles the title line again (its gap changed).
    func restyleTitle(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        guard let title = Self.titleLine(text, after: frontmatter) else { return }
        style(storage, in: title)
    }

    /// The column changed width (the window, a split, Full width): the
    /// lines sized to it, tables, images and iframes, style again; the rest reflows.
    func setColumnWidth(_ width: CGFloat, in storage: NSTextStorage) {
        guard abs(width - columnWidth) >= 0.5, width > 0 else { return }
        columnWidth = width
        let text = storage.string as NSString
        var lines = IndexSet()
        for key in [NSAttributedString.Key.macTable, .macImage, .macPost, .macPage, .macCardPicture, .macEmbed] {
            storage.enumerateAttribute(key, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                // A card in the note measures itself, but for an iframe's page.
                if let card = value as? MacEmbedBlock, !card.isShownPage { return }
                if value != nil, let span = Range(text.paragraphRange(for: range)) { lines.insert(integersIn: span) }
            }
        }
        guard !lines.isEmpty else { return }
        storage.beginEditing()
        lines.rangeView.compactMap { untilScreenEnd(NSRange($0), in: storage) }.forEach { style(storage, in: $0) }
        storage.endEditing()
    }

    /// What a Preview shows arrived from the web: its lines draw it.
    func restylePreviews(of url: String, in storage: NSTextStorage) {
        let text = storage.string as NSString
        var at = 0
        storage.beginEditing()
        while at < text.length {
            let found = text.range(of: "](" + url + ")", range: NSRange(location: at, length: text.length - at))
            guard found.location != NSNotFound else { break }
            let line = text.paragraphRange(for: found)
            style(storage, in: line)
            at = NSMaxRange(line)
        }
        // A page's is a fence: its card makes room for the picture.
        for fence in fences where NSMaxRange(fence) <= text.length && text.range(of: url, range: fence).location != NSNotFound {
            style(storage, in: text.paragraphRange(for: NSRange(location: fence.location, length: 0)))
        }
        storage.endEditing()
    }

    /// Styles every line of `range` again, nothing else.
    func restyle(_ range: NSRange, in storage: NSTextStorage) {
        storage.beginEditing()
        style(storage, in: range)
        storage.endEditing()
    }

    func restyleAll(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        frontmatter = Self.frontmatterRange(text)
        readPrivacy(text)
        fences = BlockModel.fences(in: text, after: frontmatter)
        columns = listColumns(text)
        folds = workOutFolds(in: text)
        calloutFolds = Self.calloutFolds(in: text, fences: fences)
        pages = cardedPages(in: text)
        movedLines = []
        unseenLines = IndexSet()
        let head = Self.paragraphEnd(after: Self.firstChars, in: text)
        style(storage, in: NSRange(location: 0, length: head))
        tailRun += 1
        tail = head < text.length ? head : nil
        laterRows = IndexSet()
        tailStorage = storage
        if tail != nil { scheduleTail(tailRun) }
    }

    /// Where the properties are after an edit inside them that left them
    /// properties, and the note as private as it was; nil after any other.
    private func editedProperties(_ text: NSString, _ edited: NSRange, delta: Int) -> NSRange? {
        guard held == nil, composing?() != true, let was = frontmatter, edited.location > was.location,
              let now = Self.frontmatterRange(text), NSMaxRange(now) == NSMaxRange(was) + delta, NSMaxRange(edited) <= NSMaxRange(now),
              allowsPreviews(text) == previewsAllowed else { return nil }
        return now
    }

    private func allowsPreviews(_ text: NSString) -> Bool {
        !isPrivateExcerpt && !(text.hasPrefix("---") && NoteText.isPrivate(text as String))
    }

    /// Private or not, as `NoteText` reads it. A note that turns private (or
    /// back) starts its embeds over: a shown one asks again.
    private func readPrivacy(_ text: NSString) {
        let allowed = allowsPreviews(text)
        guard allowed != previewsAllowed else { return }
        previewsAllowed = allowed
        embeds.values.forEach { $0.withdraw() }
        embeds = [:]
    }

    private static func paragraphEnd(after offset: Int, in text: NSString) -> Int {
        guard offset < text.length else { return text.length }
        return NSMaxRange(text.paragraphRange(for: NSRange(location: offset, length: 0)))
    }

    private func scheduleTail(_ run: Int) {
        guard !tailPaused else { return }
        DispatchQueue.main.async { [weak self] in self?.styleTail(run) }
    }

    /// One slice of the rest of the note; the next waits for the run loop,
    /// so typing and scrolling stay in front.
    private func styleTail(_ run: Int) {
        guard run == tailRun, isBehind, let storage = tailStorage else { return }
        styleSlice(storage)
        if isBehind { scheduleTail(run) } else { onStyledLate?() }
    }

    private func styleSlice(_ storage: NSTextStorage) {
        let text = storage.string as NSString
        if let rows = laterRows.rangeView.first {
            guard rows.lowerBound < text.length else { laterRows = IndexSet(); return }
            let slice = text.paragraphRange(for: NSRange(location: rows.lowerBound, length: min(rows.count, Self.sliceChars, text.length - rows.lowerBound)))
            laterRows.remove(integersIn: slice.location..<NSMaxRange(slice))
            restyle(slice, in: storage)
        } else if let from = tail {
            guard from < text.length else { tail = nil; return }
            let end = Self.paragraphEnd(after: from + Self.sliceChars, in: text)
            restyle(NSRange(location: from, length: end - from), in: storage)
            tail = end < (storage.string as NSString).length ? end : nil
        }
    }

    /// Styles the rest of the note now as far as `location`: what is about to
    /// be shown there, and where it sits, can't wait for its slice.
    func styleTail(through location: Int) {
        guard let storage = tailStorage, isBehind else { return }
        while laterRows.first.map({ $0 <= location }) == true || tail.map({ $0 <= location }) == true { styleSlice(storage) }
        if !isBehind { onStyledLate?() }
    }

    /// The caret moved: restyle the line it left and the one it entered.
    /// Those over the window's top wait to be in sight: styled now, TextKit
    /// guesses the height of all the lines between anew, and other words come
    /// under a page that stands still.
    func moveCaret(to offset: Int?, in storage: NSTextStorage) {
        let text = storage.string as NSString
        let old = caret
        (caret, typedTo) = (offset, nil)
        func line(_ o: Int?) -> NSRange? { o.map { text.paragraphRange(for: NSRange(location: min($0, text.length), length: 0)) } }
        let was = line(old), now = line(offset)
        guard was != now else { return }
        let lines = [was, now].compactMap { $0 }
        // A fence's card turns to its code (and back) as a whole.
        let turned = lines.compactMap { line in fences.first { NSIntersectionRange($0, line).length > 0 && NSMaxRange($0) <= text.length } }
        var changed: [NSRange] = turned + folds(turnedByCaretFrom: old, to: offset, in: text).map(\.whole)
        // The caret leaving a table lets it scroll sideways, or fit the page again.
        if let was, marks != .show, Self.tableRow(at: was.location, in: storage) != nil,
           let rows = tables.settle(text, was, on: tablePage(in: storage)), let shown = untilScreenEnd(rows, in: storage) {
            changed.append(shown)
        }
        changed += lines
        let top = text.paragraphRange(for: NSRange(location: min(windowStart?() ?? 0, text.length), length: 0)).location
        storage.beginEditing()
        for range in changed {
            let end = NSMaxRange(range), cut = min(max(range.location, top), end)
            unseenLines.insert(integersIn: range.location..<cut)
            unseenLines.remove(integersIn: cut..<end)
            if cut < end || range.length == 0 { style(storage, in: NSRange(cut..<end)) }
        }
        storage.endEditing()
    }

    /// Moves what is kept about the note with an edit that took `removed`
    /// characters at `location` and left `delta` more. A block that began or
    /// ended in what was removed now does so at the edit.
    private func shiftBlocks(at location: Int, removed: Int, by delta: Int, in text: NSString) {
        guard delta != 0 || removed > 0 else { return }
        onEdit?(location, removed, delta)
        let gone = location + removed
        func shift(_ r: NSRange) -> NSRange {
            let end = NSMaxRange(r)
            let from = r.location >= gone ? r.location + delta : r.location <= location ? r.location : gone + delta
            let to = end >= gone ? end + delta : min(end, location)
            return NSRange(location: from, length: max(0, to - from))
        }
        // The line right under a closed fence is not its own: words typed there are no code.
        fences = fences.map { NSMaxRange($0) == location && BlockModel.isClosed($0, in: text) ? $0 : shift($0) }
        func move(_ fold: inout FoldSection) {
            fold.line = shift(fold.line)
            fold.body = shift(fold.body)
        }
        for i in folds.indices { move(&folds[i]) }
        for i in calloutFolds.indices { move(&calloutFolds[i]) }
        pages = pages.map { PageBlocks.Page(id: $0.id, line: shift($0.line), block: shift($0.block), isOpen: $0.isOpen) }
        movedLines = movedLines.map(shift)
        unseenLines.remove(integersIn: location..<gone)
        unseenLines.shift(startingAt: gone, by: delta)
        if let open = openWords {
            openWords = OpenWords(post: open.post >= location ? open.post + delta : open.post,
                                  fields: open.fields.map { (shift($0.range), $0.height) })
        }
    }

    // MARK: Blocks

    /// Whether lines deeper than `line` follow it (blank lines between them too).
    static func hasNested(_ line: NSRange, _ text: NSString) -> Bool {
        let width = BlockModel.width(of: text.substring(with: line))
        var cursor = NSMaxRange(line)
        while cursor < text.length {
            let next = text.lineRange(for: NSRange(location: cursor, length: 0))
            let t = text.substring(with: next)
            if BlockModel.isBlank(t) { cursor = NSMaxRange(next); continue }
            return BlockModel.width(of: t) > width
        }
        return false
    }

    /// The bullet on `line` folded (`+`) or opened (`-`), nil when it has
    /// nothing nested or is no bullet: the one-character edit Tauri saves.
    static func bulletFoldEdit(_ line: NSRange, _ text: NSString, open: Bool?) -> (range: NSRange, marker: String)? {
        let raw = text.substring(with: trimmingNewline(line, text))
        guard NoteLine.onPage(raw).item?.kind == .bullet, hasNested(line, text) else { return nil }
        let lead = raw.prefix { $0 == " " || $0 == "\t" }.utf16.count
        let shut = BlockModel.isFoldedBullet(raw)
        let shutting = open.map { !$0 } ?? !shut
        guard shutting != shut else { return nil }
        return (NSRange(location: line.location + lead, length: 1), shutting ? "+" : "-")
    }

    /// Zooms into `range` (BlockZoomPath's lines of a block), or back out with nil.
    func setZoom(_ range: NSRange?, in storage: NSTextStorage) {
        zoom = range
        storage.beginEditing(); restyleAll(storage); storage.endEditing()
    }

    func unfoldAll(in storage: NSTextStorage) {
        guard !foldedHeadings.isEmpty else { return }
        foldedHeadings = []
        storage.beginEditing(); restyleAll(storage); storage.endEditing()
    }

    /// The note's title: its first line after the frontmatter and any blank
    /// lines under it, when that line is a `# ` heading (Tauri reads a note
    /// written `---…---`, a blank line, `# Title` the same way).
    static func titleLine(_ text: NSString, after frontmatter: NSRange?) -> NSRange? {
        var at = frontmatter.map(NSMaxRange) ?? 0
        while at < text.length {
            let line = text.paragraphRange(for: NSRange(location: at, length: 0))
            let raw = text.substring(with: line)
            if !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return raw.hasPrefix("# ") ? line : nil }
            at = NSMaxRange(line)
        }
        return nil
    }

    static func titleLine(_ text: NSString) -> NSRange? { titleLine(text, after: frontmatterRange(text)) }

    /// How many characters of `text` the page draws: all but its properties.
    static func shownLength(_ text: NSString) -> Int { text.length - (frontmatterRange(text)?.length ?? 0) }

    static func frontmatterRange(_ text: NSString) -> NSRange? {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else { return nil }
        var search = NSRange(location: 4, length: text.length - 4)
        while true {
            let close = text.range(of: "\n---", options: [], range: search)
            guard close.location != NSNotFound else { return nil }
            let end = NSMaxRange(close)
            if end == text.length || text.character(at: end) == 10 || text.character(at: end) == 13 {
                return text.paragraphRange(for: NSRange(location: 0, length: end))
            }
            search = NSRange(location: end, length: text.length - end)
        }
    }

    // MARK: Styling

    func style(_ s: NSTextStorage, in range: NSRange) {
        let text = s.string as NSString
        guard text.length > 0 else { return }
        let whole = text.paragraphRange(for: NSRange(location: min(range.location, text.length), length: min(range.length, text.length - min(range.location, text.length))))
        drawnRows = DrawnRows(in: whole, of: s, text, key: .macTable) { value in
            (value as? MacTableRow).map { .init(scroll: $0.scroll) }
        }
        defer { drawnRows = DrawnRows() }
        s.setAttributes(baseAttributes, range: whole)
        s.removeAttribute(.macMarker, range: whole)
        xWalks = LazyWalks()
        zoomed = zoomedItem(in: text)
        var i = whole.location
        while i < NSMaxRange(whole) {
            let line = text.paragraphRange(for: NSRange(location: i, length: 0))
            let lead = self.lead(of: line, in: text, under: zoomed)
            styleLine(s, text, line, lead: lead)
            // A post is its card there too: its byline is no title to edit.
            if zoom?.location == line.location, EditorSyntax.xCard(text, line, walks: xWalks) == nil { styleZoomTitle(s, text, line, lead: lead) }
            hideLead(s, text, line, lead)
            hideBlockId(s, text, line)
            setDirection(s, text, line)
            i = NSMaxRange(line)
            if line.length == 0 { break }
        }
        for overlay in overlays {
            let hit = NSIntersectionRange(overlay.range, whole)
            if hit.length > 0 { s.addAttributes(overlay.attributes, range: hit) }
        }
    }

    /// The line reads as its words: not code, a table's row or a card.
    func isWords(_ line: NSRange, in s: NSTextStorage) -> Bool {
        let cards: [NSAttributedString.Key] = [.macEmbed, .macImage, .macPost, .macCard]
        return !fences.contains { NSIntersectionRange($0, line).length > 0 }
            && s.attribute(.macTable, at: line.location, effectiveRange: nil) == nil
            && !(s.string as NSString).substring(with: line).trimmingCharacters(in: .whitespaces).hasPrefix("|")
            && cards.allSatisfy { s.attribute($0, at: line.location, effectiveRange: nil) == nil }
    }

    /// Which way a line with Arabic or Hebrew in it runs, said outright. Left
    /// to guess, TextKit draws such a line from the column's right edge and
    /// places its caret from the left one. Code, tables and cards keep the page's way.
    private func setDirection(_ s: NSTextStorage, _ text: NSString, _ line: NSRange) {
        guard NoteLine.hasRightToLeftLetters(line, in: text) else { return }
        let direction: NSWritingDirection = isWords(line, in: s) && NoteLine(line, in: text).isRightToLeft ? .rightToLeft : .leftToRight
        s.enumerateAttribute(.paragraphStyle, in: line) { value, range, _ in
            guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.baseWritingDirection = direction
            s.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }
}
