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
    private var typedTo: Int?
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
    private var embeds: [String: MacEmbedBlock] = [:]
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
    private(set) var movedLines: NSRange?
    /// The lines the caret left or entered while they were over the screen,
    /// not styled for it yet: they take their look as they come in sight.
    private var unseenLines = IndexSet()
    /// The list item the zoom shows, while lines are styled: its lines drop
    /// the whitespace that nests them (block-zoom.css `.kore-zoom-root`).
    private var zoomed: ZoomedItem?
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
    private var tables = EditorSyntax.TableLayout()
    /// The table's columns as they were drawn before words being composed in it.
    private var composedTable: EditorSyntax.TableLayout?
    /// The table rows being styled, as they were before.
    private var drawnRows = DrawnRows()
    private func tablePage(in storage: NSTextStorage) -> EditorSyntax.TablePage {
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
    private lazy var lineSpacing: CGFloat = max(0, (Self.bodySize * MacAppearance.lineSpacing.multiple).rounded() - ceil(body.ascender - body.descender + body.leading))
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
    private var columns = ListColumns()
    private lazy var columnSizes = ListColumns.Sizes(step: listStep, digit: shownWidth("0"), tail: shownWidth(".") + MacTokens.space2, page: MacPageCard.gap)
    /// The widths of marks shown as typed, measured once.
    private var shownWidths: [String: CGFloat] = [:]
    private let blockGap: CGFloat = 6
    /// The items of a list stand closer than blocks do.
    private let itemGap: CGFloat = 2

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

    private func paragraph(head: CGFloat = 0, first: CGFloat? = nil, before: CGFloat = 0, after: CGFloat? = nil, spacing: CGFloat? = nil) -> NSParagraphStyle {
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

    private static let hidden: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 0.01),
        .foregroundColor: NSColor.clear,
        .kern: 0,
    ]

    private var muted: [NSAttributedString.Key: Any] { [.foregroundColor: MacTokens.ns(.textMuted)] }

    private var hiddenMarker = HiddenMarker()

    /// A marker that takes no room but keeps the height of a line in `font`
    /// (the body's), so the caret of a line with no words yet is text height.
    /// Each character gives back its own width, the most it can. TextKit stands
    /// a caret halfway through what follows a character, so with words after the
    /// mark its last one is `hidden` instead: the caret stood on their first letter.
    private func collapse(_ s: NSTextStorage, _ range: NSRange, in font: NSFont? = nil) {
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
    private func showMark(_ storage: NSTextStorage, _ marker: NSRange, room: CGFloat) {
        storage.addAttributes(muted, range: marker)
        let mark = (storage.string as NSString).substring(with: marker)
        let last = marker.location + mark.utf16.count - mark.utf16.reversed().prefix { $0 == 32 || $0 == 9 }.count - 1
        storage.addAttribute(.kern, value: MacTokens.trackingSnug * Self.bodySize + max(0, room - shownWidth(mark)), range: NSRange(location: last, length: 1))
    }

    /// The mark that opens a line of `content`: shown muted on the caret's
    /// line, else out of sight. With no words after it, it holds the place of
    /// their first letter, so that letter moves neither the caret nor the page.
    private func styleLead(_ s: NSTextStorage, _ marker: NSRange, of content: NSRange, active: Bool, words font: NSFont) {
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
        var whole = twinned || touched.contains("```") || touched.contains("~~~") || ((lines.location == 0 || frontmatter == nil && text.hasPrefix("---")) && touched.hasPrefix("---")) || (properties == nil && frontmatter.map { lines.location <= NSMaxRange($0) } ?? false)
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
        movedLines = movedLines.map { NSUnionRange($0, lines) } ?? lines
    }

    /// Lines hidden, shown or moved by an edit elsewhere (a card's own lines, a
    /// folded section's, a list's) take their new height only in an edit of their own.
    func settle(in storage: NSTextStorage) {
        guard let moved = movedLines else { return }
        movedLines = nil
        let range = NSIntersectionRange(moved, NSRange(location: 0, length: storage.length))
        guard range.length > 0 else { return }
        storage.beginEditing()
        style(storage, in: range)
        storage.endEditing()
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
        movedLines = nil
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

    /// A bullet written `+ `: folded shut.
    static func isFoldedBullet(_ raw: String) -> Bool {
        raw.drop { $0 == " " || $0 == "\t" }.hasPrefix("+ ")
    }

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
        guard ListItem.parse(raw)?.kind == .bullet, hasNested(line, text) else { return nil }
        let lead = raw.prefix { $0 == " " || $0 == "\t" }.utf16.count
        let shut = isFoldedBullet(raw)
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

    /// What a fence stands for when it is not code: the live card of a
    /// ` ```collection ` (its notes), a closed ` ```mermaid ` (Pele's drawing),
    /// a ` ```math ` with a formula in it (KaTeX's, as Tauri: an empty one
    /// stays code) or an ` ```embed ` of raw HTML; the drawn card of an
    /// ` ```embed ` of one link. A private note's embed is a lock row
    /// (embedded-media.tsx). nil for other code. A web card keeps the height
    /// it measured last.
    private func face(_ fence: NSRange, _ text: NSString) -> FenceFace? {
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
    private enum FenceFace {
        case card(MacEmbedBlock)
        case link(String, large: Bool)
    }

    /// A line that is one embed and nothing else, by what it shows: two
    /// lines showing the same thing are equal, and each has a card of its own.
    private enum LineEmbed: Equatable {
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
        if let item = ListItem.parse(raw) { return (raw as NSString).substring(from: item.markerLength) }
        return raw.hasPrefix(">") ? String(raw.dropFirst()) : raw
    }

    /// Where the item on the line at `location` starts on the page, and its
    /// words. An open page's lines start at its margin.
    private func column(at location: Int) -> (start: CGFloat, words: CGFloat) {
        let place = columns.item(at: location)
        let margin = zoomed.map { location > $0.root.location ? columns.item(at: $0.root.location).words : columns.item(at: $0.root.location).start } ?? 0
        let start = max(0, place.start - margin)
        return (start, start + place.words - place.start)
    }

    /// Where the words of `line`, which reads `raw`, start in the column.
    private func indent(of raw: String, at line: NSRange) -> CGFloat {
        let column = self.column(at: line.location)
        if ListItem.parse(raw) != nil { return column.words }
        return column.start + (raw.hasPrefix(">") ? MacTokens.space4 : 0)
    }

    /// How many lines before `end` are `embed`.
    private func twins(of embed: LineEmbed, before end: Int, in text: NSString) -> Int {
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
    private func lineCard(_ raw: String, at line: NSRange, in text: NSString) -> MacEmbedBlock? {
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
    private func card(_ kind: MacEmbedBlock.Kind, _ body: String, twin: Int = 0, height: () -> CGFloat) -> MacEmbedBlock {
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

    private func style(_ s: NSTextStorage, in range: NSRange) {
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

    /// With the Markdown of every row shown there is nothing to scroll.
    private func scroll(of table: EditorSyntax.TableLayout) -> TableScroll? { marks == .show ? nil : table.scroll }

    /// A row of a GFM table (Tauri's table, the iPhone's styleTableLine):
    /// the columns lined up, each cell padded, the header on a surface tone,
    /// a line under every row and between the columns (`TableGrid`),
    /// the separator row out of sight but while it is written, as a block
    /// break. The caret's row is drawn as the others are: only a note that
    /// always shows its Markdown (`shown`) has it here too. In a table wider
    /// than the page the words wrap inside their columns, and one with too
    /// many columns for that scrolls sideways.
    private func styleTableLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
                                _ table: EditorSyntax.TableLayout, shown: Bool) {
        let pad = MacTokens.space3
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = pad
        p.headIndent = pad
        p.tailIndent = -pad
        p.lineHeightMultiple = 1.15
        p.paragraphSpacingBefore = table.above
        p.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.macTable, value: MacTableRow(first: table.row == 0, last: table.last, columns: shown || table.row == 1 ? [] : table.edges, scroll: scroll(of: table)), range: line)
        let lineText = text.substring(with: content)
        let at = { (r: NSRange) in NSRange(location: content.location + r.location, length: r.length) }
        let (cells, pipes) = EditorSyntax.tableCells(lineText)
        if table.row == 1 {
            if shown || editingLine {
                s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: content)
            } else {
                hideLine(s, line)
            }
            return
        }
        let face = table.row == 0 ? MacAppearance.noteFont(Self.bodySize, .semibold) : body
        s.addAttribute(.font, value: face, range: content)
        styleInline(s, text, content, active: shown, base: face)
        let muted = { pipes.forEach { s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: at(NSRange(location: $0, length: 1))) } }
        guard !shown, !table.edges.isEmpty else { muted(); return }
        let caret = editingLine ? typedTo ?? caret : nil
        if table.wraps { wrapCells(s, text, content, line, table, cells, caret: caret); return }
        // The columns fit the line to the point, and hidden marks still take a
        // hair each: after an empty last column they would wrap to a row of
        // their own, too low to see, and the caret at the row's end with them.
        p.tailIndent = 0
        if let lead = lineText.range(of: #"^[ \t]*"#, options: .regularExpression), !lead.isEmpty {
            s.addAttributes(Self.hidden, range: at(NSRange(lead, in: lineText)))
        }
        // The pipe that opens the row keeps its height: with no words in any
        // cell the rest is hidden marks, and the caret would have none.
        for pipe in pipes {
            let mark = at(NSRange(location: pipe, length: 1))
            if pipe == pipes.first, pipe < cells.first?.location ?? .max { collapse(s, mark, in: face) } else { s.addAttributes(Self.hidden, range: mark) }
        }
        // As the row reads now, its own comments with the caret in it.
        let widths = cells.map { cell in
            let whole = at(cell), words = EditorSyntax.words(ofCell: whole, in: text, caret: caret)
            // The cell's own spaces take no room; the padding does it.
            s.addAttributes(Self.hidden, range: NSRange(whole.location..<words.location))
            s.addAttributes(Self.hidden, range: NSRange(NSMaxRange(words)..<NSMaxRange(whole)))
            return s.wordsWidth(Self.openMention(s, at: words))
        }
        p.firstLineHeadIndent += table.lead(of: widths.first ?? 0, in: 0)
        s.addAttribute(.paragraphStyle, value: p, range: line)
        padCells(s, content, table, cells, pipes, widths)
    }

    /// Lines up the columns of a row whose cells fit on their line: the
    /// padding rides on the hidden pipe that closes each cell.
    private func padCells(_ s: NSTextStorage, _ content: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange], _ pipes: [Int], _ widths: [CGFloat]) {
        let hasSpace = { (place: Int) in s.mutableString.character(at: content.location + place) == 32 }
        let isHidden = { (place: Int) in (s.attribute(.font, at: content.location + place, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 <= 1 }
        for (cell, room) in zip(cells, table.rooms(after: widths)) {
            guard var closer = pipes.first(where: { $0 >= NSMaxRange(cell) }) else { continue }
            // TextKit places what is right after a kern halfway through it, the
            // caret past the row's last pipe too: the space before has it then.
            if cell.length > 1, hasSpace(closer - 1), isHidden(closer - 1), closer + 1 >= content.length || !hasSpace(closer + 1) { closer -= 1 }
            s.addAttribute(.kern, value: room, range: NSRange(location: content.location + closer, length: 1))
        }
    }

    /// A row whose words wrap inside their columns: each cell taken as it is
    /// styled, the line itself folded away under the room they need
    /// (`TableCells`, the iPhone's too).
    private func wrapCells(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
                           _ table: EditorSyntax.TableLayout, _ cells: [NSRange], caret: Int?) {
        for overlay in overlays {
            let hit = NSIntersectionRange(overlay.range, content)
            if hit.length > 0 { s.addAttributes(overlay.attributes, range: hit) }
        }
        let row = TableCells(cells, of: content, in: s, text, table: table, caret: caret, least: ((body.ascender - body.descender + body.leading) * 1.15).rounded(.up), prepare: Self.cellParagraph)
        for key in [NSAttributedString.Key.macChip, .backgroundColor, .strikethroughStyle, .underlineStyle] { s.removeAttribute(key, range: line) }
        s.addAttributes(Self.hidden, range: line)
        let folded = NSMutableParagraphStyle()
        folded.minimumLineHeight = 0.01; folded.maximumLineHeight = 0.01
        folded.paragraphSpacingBefore = table.above + row.height
        folded.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: folded, range: line)
        s.addAttribute(.macTable, value: MacTableRow(first: table.row == 0, last: table.last, columns: table.edges, cells: row, scroll: table.scroll), range: line)
    }

    /// Makes the words of a cell a paragraph of their own.
    private static func cellParagraph(_ words: NSMutableAttributedString, _ range: NSRange) {
        let whole = NSRange(location: 0, length: words.length), style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.15
        words.removeAttribute(.macTable, range: whole)
        words.addAttribute(.paragraphStyle, value: style, range: whole)
        openMention(words, at: whole)
    }

    /// Words being composed in a table: the text keeps its look until they are
    /// committed. The cells drawn are set again from a copy, and in a row that
    /// fits on its line the next columns stay in their place.
    private func composeCells(_ s: NSTextStorage, _ text: NSString, _ edited: NSRange) {
        let line = text.paragraphRange(for: NSRange(location: edited.location, length: 0)), content = Self.trimmingNewline(line, text)
        guard content.length > 0, let row = Self.tableRow(at: line.location, in: s) else { return }
        guard let cells = row.cells else {
            guard marks != .show, let table = composedTable, table.rows.contains(where: { $0.location == line.location }), !table.edges.isEmpty else { return }
            let widths = EditorSyntax.cellWords(in: content, of: text, caret: NSMaxRange(edited)).map { s.wordsWidth(Self.openMention(s, at: $0.words)) }
            let (cells, pipes) = EditorSyntax.tableCells(text.substring(with: content))
            return padCells(s, content, table, cells, pipes, widths)
        }
        let face = row.first ? MacAppearance.noteFont(Self.bodySize, .semibold) : body
        let words = text.substring(with: content) as NSString, whole = NSRange(location: 0, length: content.length)
        let copy = NSTextStorage(string: words as String, attributes: baseAttributes.merging([.font: face]) { $1 })
        let wasEditing = editingLine
        editingLine = true
        defer { editingLine = wasEditing }
        styleInline(copy, words, whole, active: false, base: face)
        // What the input method marks the words with.
        s.enumerateAttributes(in: NSIntersectionRange(edited, content)) { attributes, run, _ in
            let marks = attributes.filter { [.underlineStyle, .underlineColor, .backgroundColor].contains($0.key) }
            copy.addAttributes(marks, range: NSRange(location: run.location - content.location, length: run.length))
        }
        row.cells = cells.with(EditorSyntax.tableCells(words as String).cells, of: whole, in: copy, words, caret: NSMaxRange(edited) - content.location, prepare: Self.cellParagraph)
        // A line more in a cell takes its room from the page at once.
        guard let grown = row.cells?.height, grown != cells.height,
              let folded = (s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        folded.paragraphSpacingBefore += grown - cells.height
        s.addAttribute(.paragraphStyle, value: folded, range: line)
    }

    /// Gives the icon of a web link that opens a cell its room, and answers
    /// with the cell's words and that room. The room goes on the space before
    /// the link: TextKit places the character right after a kern halfway
    /// through it, and that has to be the hidden `[`, not the first letter,
    /// which the pill is drawn from. A cell with no space there has it on the
    /// `[`; so has a wrapped one, whose pill starts where its line does.
    @discardableResult
    private static func openMention(_ s: NSMutableAttributedString, at words: NSRange) -> NSRange {
        guard words.length > 1, s.attribute(.macMention, at: words.location + 1, effectiveRange: nil) != nil,
              s.attribute(.macMention, at: words.location, effectiveRange: nil) == nil else { return words }
        let hasSpace = words.location > 0 && s.mutableString.character(at: words.location - 1) == 32
        let from = hasSpace ? words.location - 1 : words.location
        s.addAttribute(.kern, value: MacMention.lead, range: NSRange(location: from, length: 1))
        return NSRange(from..<NSMaxRange(words))
    }

    /// A cell's width as it reads, away from the caret: styled in a row of its own.
    private func cellWidth(_ raw: String, header: Bool) -> CGFloat {
        let words = raw.trimmingCharacters(in: .whitespaces), row = "| \(words) |" as NSString
        let face = header ? MacAppearance.noteFont(Self.bodySize, .semibold) : body
        let s = NSTextStorage(string: row as String, attributes: baseAttributes.merging([.font: face]) { $1 })
        let wasEditing = editingLine
        editingLine = false
        defer { editingLine = wasEditing }
        styleInline(s, row, NSRange(location: 0, length: row.length), active: false, base: face)
        let place = NSRange(location: 2, length: (words as NSString).length)
        // Its spaces take no room, as in the note.
        s.addAttributes(Self.hidden, range: NSRange(location: 1, length: 1))
        return ceil(s.wordsWidth(Self.openMention(s, at: place)))
    }

    /// One line of a code block's card: `padding: 0.75em 1em`, monospaced
    /// at 0.9em, the fences out of sight unless the caret is in the block
    /// (or it has no code yet).
    private func styleCodeLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ content: NSRange, fence: NSRange) {
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        let end = text.lineRange(for: NSRange(location: max(fence.location, NSMaxRange(fence) - 1), length: 0))
        let closer = BlockModel.isClosed(fence, in: text) ? end : nil
        let bodyEnd = closer?.location ?? NSMaxRange(fence)
        // The caret anywhere from the opener to the closer's last character.
        let stop = NSMaxRange(Self.trimmingNewline(end, text))
        let editing = caret.map { $0 >= fence.location && $0 <= stop } ?? false
        let showsFences = editing || bodyEnd <= NSMaxRange(opener)
        let isFence = line.location == opener.location || line.location == closer?.location
        if isFence, !showsFences {
            return hideLine(s, line)
        }
        let first = line.location == (showsFences ? opener.location : NSMaxRange(opener))
        let last = showsFences && closer != nil ? line.location == closer?.location : NSMaxRange(line) >= bodyEnd
        // In an item its card starts where the item's words do.
        let inset = column(at: fence.location).start
        let style = paragraph(head: inset + MacBlock.padding, before: first ? MacBlock.outer + MacBlock.codeInner : 0,
                              after: last ? MacBlock.outer + MacBlock.codeInner : 0, spacing: 5).mutableCopy() as! NSMutableParagraphStyle
        style.tailIndent = -MacBlock.padding
        s.addAttributes([.font: MacTokens.mono(Self.smallSize), .paragraphStyle: style,
                         .foregroundColor: MacTokens.ns(isFence ? .textMuted : .textSecondary),
                         .macBlock: MacBlock(kind: MacBlock.code, first: first, last: last, inset: inset)], range: line)
        if !isFence { colourCode(s, text, fence: fence, content) }
    }

    /// Keywords, strings, comments and numbers in a code line, by the
    /// language its fence names (the shared CodeHighlight, as the iPhone).
    private func colourCode(_ s: NSTextStorage, _ text: NSString, fence: NSRange, _ content: NSRange) {
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        let language = CodeHighlight.language(ofOpener: text.substring(with: opener))
        for span in CodeHighlight.spans(text.substring(with: content), language: language) {
            let ink: NSColor
            switch span.kind {
            case .keyword: ink = MacTokens.ns(.accent)
            case .string: ink = NSColor(MacTokens.success)
            case .comment: ink = MacTokens.ns(.textMuted)
            case .number: ink = NSColor(MacTokens.warning)
            }
            s.addAttribute(.foregroundColor, value: ink, range: NSRange(location: content.location + span.range.location, length: span.range.length))
        }
    }

    /// An Obsidian `^id` stays in the file, out of sight (block-id-plugin):
    /// the end of a line, or a whole line when the id stands alone.
    private func hideBlockId(_ s: NSTextStorage, _ text: NSString, _ line: NSRange) {
        guard line.length > 4 else { return }
        let content = Self.trimmingNewline(line, text)
        let raw = text.substring(with: content)
        guard raw.contains("^"), let hidden = BlockIds.hiddenTail(raw),
              !fences.contains(where: { NSLocationInRange(line.location, $0) }) else { return }
        if let tail = BlockIds.tail(of: raw) {
            s.addAttributes(Self.hidden, range: NSRange(location: content.location + tail.location, length: tail.length))
        } else if hidden.idOnly {
            hideLine(s, line)
        }
    }

    /// A line kept in the file and out of sight.
    private func hideLine(_ s: NSTextStorage, _ line: NSRange) {
        var hide = Self.hidden
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = 0.01; p.maximumLineHeight = 0.01; p.paragraphSpacing = 0
        hide[.paragraphStyle] = p
        hide[.macUnseen] = true
        s.addAttributes(hide, range: line)
    }

    /// The whitespace that only nests a line takes no room: the line was
    /// styled as if without it, so its paragraph (its shape, its card) starts
    /// on the first of it.
    private func hideLead(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ lead: Int) {
        guard lead > 0 else { return }
        let hidden = NSRange(location: line.location, length: lead), font = s.attribute(.font, at: line.location, effectiveRange: nil) as? NSFont
        if NSMaxRange(hidden) < NSMaxRange(line) {
            var attributes = s.attributes(at: NSMaxRange(hidden), effectiveRange: nil)
            attributes.merge(Self.hidden) { _, hidden in hidden }
            attributes[.macChip] = nil
            attributes[.macTask] = nil
            attributes[.macHiddenMark] = nil
            attributes[.macMarkPair] = nil
            s.setAttributes(attributes, range: hidden)
        }
        // With no words after it yet, the caret keeps its height.
        if lead == Self.trimmingNewline(line, text).length { collapse(s, hidden, in: font) }
        let spaces = text.substring(with: hidden)
        guard spaces.contains("\t"), let style = (s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        style.closeTabs(in: spaces)
        s.addAttribute(.paragraphStyle, value: style, range: line)
    }

    /// The list item the zoom shows, or nil.
    func zoomedItem(in text: NSString) -> ZoomedItem? { ZoomedItem(zoom, in: text) }

    /// Whether `line` is the zoomed item's own: the title of what is shown.
    func isZoomedTitle(_ line: NSRange, in text: NSString) -> Bool { zoomedItem(in: text)?.root.location == line.location }

    /// How many characters at the start of `line` only nest it, in a list or
    /// in an open page: out of sight, and never a place for the caret.
    func hiddenLead(of line: NSRange, in text: NSString) -> Int { lead(of: line, in: text, under: zoomedItem(in: text)) }

    private func lead(of line: NSRange, in text: NSString, under zoomed: ZoomedItem?) -> Int {
        max(columns.lead(of: line, in: text), zoomed?.lead(of: line, in: text) ?? 0)
    }

    /// The hidden `^id` at the end of the line holding `location`: from the
    /// caret's visible end of the line to the line's end.
    func hiddenIdTail(at location: Int, in text: NSString) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(location, text.length - 1), length: 0))
        let content = Self.trimmingNewline(line, text)
        let raw = text.substring(with: content)
        guard raw.contains("^"), let tail = BlockIds.tail(of: raw),
              !fences.contains(where: { NSLocationInRange(line.location, $0) }) else { return nil }
        return NSRange(location: content.location + tail.location, length: tail.length)
    }

    /// The zoomed block's own line reads as the page's title, whatever it is
    /// (block-zoom.css `.kore-zoom-title`): 1.5× the body, semibold, its
    /// bullet or number gone (they mean nothing out of context); a task keeps
    /// its box. Inline marks keep their own faces, at the title's size.
    private func styleZoomTitle(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, lead: Int) {
        let content = Self.words(of: line, after: lead, in: text)
        guard content.length > 0 else { return }
        let raw = text.substring(with: content)
        var words = content
        if let item = ListItem.parse(raw) {
            let marker = NSRange(location: content.location, length: item.markerLength)
            words = NSRange(location: NSMaxRange(marker), length: content.length - item.markerLength)
            if isActive(line) {
                // The caret shows the marker as typed, muted, at the line's start.
                s.addAttribute(.paragraphStyle, value: paragraph(after: MacTokens.space3), range: content)
                showMark(s, marker, room: 0)
            } else if item.kind.task != nil {
                s.removeAttribute(.macMarker, range: content)
                s.addAttribute(.paragraphStyle, value: paragraph(head: listStep, first: listStep, after: MacTokens.space3), range: content)
                s.addAttribute(.macMarker, value: MacListMarker(kind: item.kind, start: 0), range: NSRange(location: content.location, length: 1))
            } else {
                s.removeAttribute(.macMarker, range: content)
                s.addAttributes(Self.hidden, range: marker)
                s.addAttribute(.paragraphStyle, value: paragraph(after: MacTokens.space3), range: content)
            }
        } else if BlockModel.headingLevel(raw) != nil {
            s.addAttribute(.paragraphStyle, value: paragraph(after: MacTokens.space3), range: content)
        }
        let size = (Self.bodySize * 1.5).rounded()
        let title = MacAppearance.noteFont(size, .semibold)
        s.enumerateAttributes(in: words) { attributes, range, _ in
            guard (attributes[.foregroundColor] as? NSColor) != NSColor.clear, let font = attributes[.font] as? NSFont else { return }
            let plain = font.fontName == body.fontName || font.fontName == MacAppearance.noteFont(font.pointSize, .semibold).fontName
            s.addAttributes([.font: plain ? title : NSFontManager.shared.convert(font, toSize: size), .kern: MacTokens.trackingSnug * size], range: range)
        }
    }

    static let cardHeight: CGFloat = 64
    /// With the page's picture across its top.
    static func cardHeight(under picture: MacCardPicture?) -> CGFloat { cardHeight + (picture?.height ?? 0) }

    /// The address of a line that is nothing but one http(s) link.
    static func cardURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://"), !trimmed.contains(" "),
              let url = URL(string: trimmed), url.host != nil else { return nil }
        return trimmed
    }

    private func isActive(_ line: NSRange) -> Bool {
        // Settings > Writing > Markdown syntax: Hide never shows the marks,
        // Show always does, Hybrid only on the caret's line.
        switch marks {
        case .hide: return false
        case .show: return true
        case .hybrid: return hasCaret(line)
        }
    }

    /// Whether the caret is on `line`, whatever the syntax setting.
    private func hasCaret(_ line: NSRange) -> Bool {
        guard let caret else { return false }
        return caret >= line.location && (caret < NSMaxRange(line) || (caret == NSMaxRange(line) && !(lineEndsWithNewline(line))))
    }

    /// The caret is on the line being styled. Words kept out of sight (a
    /// `%%comment%%`, a `![[Note]]` line under its card) show there even
    /// with the syntax always hidden: they are content, and must stay editable.
    private var editingLine = false

    private var currentText: NSString = ""
    private func lineEndsWithNewline(_ line: NSRange) -> Bool {
        line.length > 0 && NSMaxRange(line) <= currentText.length && currentText.character(at: NSMaxRange(line) - 1) == 10
    }

    /// A line that is only pictures, laid out: each fitted to the column
    /// (and its list indent), stacked above the line's hidden text.
    private func picturesLine(_ text: NSString, _ content: NSRange, raw: String) -> (embed: MacImageEmbed, paragraph: NSParagraphStyle)? {
        guard raw.contains("!["), let atoms = ImageAtoms.pictureLine(content, in: text) else { return nil }
        let line = text.paragraphRange(for: NSRange(location: content.location, length: 0))
        let indent = column(at: line.location).start
        var pictures: [MacImageEmbed.Picture] = []
        for atom in atoms {
            guard let url = imageURL?(atom.source), let natural = MacImages.shared.size(url) else { return nil }
            let pulled = stretched.flatMap { $0.at == atom.range.location ? $0.width : nil }
            let size = MacImages.fitted(natural, width: pulled ?? atom.width, column: max(1, columnWidth - indent))
            pictures.append(.init(url: url, size: size, offset: atom.range.location - line.location, length: atom.range.length, source: atom.source))
        }
        let embed = MacImageEmbed(stacked: pictures, indent: indent)
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = blockGap + embed.height
        p.paragraphSpacing = blockGap
        p.firstLineHeadIndent = indent; p.headIndent = indent
        return (embed, p)
    }

    /// `line` without its newline and the `lead` characters that only nest it.
    private static func words(of line: NSRange, after lead: Int, in text: NSString) -> NSRange {
        let content = trimmingNewline(line, text), lead = min(lead, content.length)
        return NSRange(location: content.location + lead, length: content.length - lead)
    }

    private func styleLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, lead: Int) {
        currentText = text
        let active = isActive(line)
        editingLine = hasCaret(line)
        // The line reads as if it were not nested (`hideLead`).
        let content = Self.words(of: line, after: lead, in: text)
        let raw = text.substring(with: content)
        /// A footnote set in under an item is the item's words.
        let isItemText = columns.line(at: line.location)?.isHeld == true && lead > zoomed?.lead(of: line, in: text) ?? 0
        let column = self.column(at: line.location)

        // Frontmatter: the properties under the title show it, here it is out
        // of sight. The caret never gets into it, but can stand right after
        // it, in a file that ends at its closing fence: that line keeps a
        // line's height for it.
        if let fm = frontmatter, NSIntersectionRange(fm, line).length > 0 || (fm.location == line.location) {
            if NSMaxRange(line) == text.length, !lineEndsWithNewline(line) { collapse(s, line) } else { hideLine(s, line) }
            return
        }

        // Outside the zoomed block: in the file, out of sight.
        if let zoom, !NSLocationInRange(line.location, zoom) { return hideLine(s, line) }

        // Under a folded heading, bullet or callout: it stays in the file,
        // out of sight.
        if fold(hiding: line.location, in: text) != nil { return hideLine(s, line) }

        // A page inside the note is one card, whatever the syntax setting:
        // its lines are read by opening it (page-block-plugin), and stand
        // under its title when it is open where it is.
        if let page = pages.first(where: { NSLocationInRange(line.location, $0.card) }) {
            guard line.location == page.line.location else { return hideLine(s, line) }
            let card = MacPageCard(page: page, in: text, fences: fences, column: columnWidth,
                                   indent: column.start, listStep: listStep)
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = card.height; p.maximumLineHeight = card.height
            p.firstLineHeadIndent = card.indent; p.headIndent = card.indent
            var shape = Self.hidden
            shape[.paragraphStyle] = p
            shape[.macPage] = card
            s.addAttributes(shape, range: line)
            return
        }

        // A collection, diagram or formula fence reads as its live card
        // (editor/collection-embed, mermaid-diagram); the caret inside it
        // shows the fence as typed.
        if let fence = fences.first(where: { NSIntersectionRange($0, line).length > 0 }),
           !(caret.map { fence.holds(caret: $0, in: text) } ?? false),
           let drawn = face(fence, text) {
            let p = NSMutableParagraphStyle()
            if line.location == fence.location {
                var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.clear]
                switch drawn {
                case .card(let block):
                    p.minimumLineHeight = block.height; p.maximumLineHeight = block.height
                    attrs[.macEmbed] = block
                case .link(let url, let large):
                    let picture = large ? MacCardPicture(of: url, column: columnWidth) : nil
                    let height = Self.cardHeight(under: picture)
                    p.minimumLineHeight = height; p.maximumLineHeight = height
                    attrs[.macCard] = url; attrs[.macURL] = url
                    attrs[.macCardPicture] = picture
                }
                p.paragraphSpacing = blockGap; p.paragraphSpacingBefore = blockGap
                attrs[.paragraphStyle] = p
                s.addAttributes(attrs, range: line)
            } else {
                hideLine(s, line)
            }
            return
        }

        // A line that is only a `%%comment%%` folds away (Obsidian keeps it
        // out of sight); the caret on it shows it, muted.
        if marks != .show, NoteMarks.isCommentLine(raw) {
            if editingLine {
                s.addAttributes(muted, range: content)
            } else {
                hideLine(s, line)
            }
            return
        }

        // A footnote's definition, `[^1]: words`: its number small, its words
        // a size down and quieter, so the notes read as a list at the foot.
        if marks != .show, !isItemText, let note = NoteMarks.definition(raw) {
            let small = MacAppearance.noteFont(Self.smallSize)
            s.addAttributes([.font: small, .foregroundColor: MacTokens.ns(.textSecondary), .paragraphStyle: paragraph(after: 2)], range: content)
            let label = NSRange(location: content.location + note.label.location, length: note.label.length)
            let head = NSRange(location: content.location, length: note.label.location)
            let tail = NSRange(location: NSMaxRange(label), length: note.words - NSMaxRange(note.label))
            for r in [head, tail] where r.length > 0 {
                if active { s.addAttributes(muted, range: r) } else { s.addAttributes(Self.hidden, range: r) }
            }
            if !active {
                footnoteNumber(s, label, base: small)
                // A breath between the number and its words.
                s.addAttribute(.kern, value: MacTokens.space1, range: NSRange(location: NSMaxRange(label) - 1, length: 1))
            }
            styleInline(s, text, NSRange(location: content.location + note.words, length: content.length - note.words), active: active, base: small)
            return
        }

        // A code block is one card (Tauri's `pre`): the code on a tinted,
        // rounded block; its fence lines show only while the caret is in it.
        if let fence = fences.first(where: { NSIntersectionRange($0, line).length > 0 }) {
            styleCodeLine(s, text, line, content, fence: fence)
            return
        }

        // A line that is one embed reads as its card, in place: the note it
        // names, a video or audio file's player, a YouTube video that plays
        // in the note, an iframe behind Show. The caret on it (or the syntax
        // always shown) shows the line as typed, small and muted, over the card.
        if drawsCards, let block = lineCard(raw, at: line, in: text) {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = blockGap
            if editingLine || marks == .show {
                p.paragraphSpacing = MacTokens.space2 + block.height + blockGap
                s.addAttributes([.font: MacTokens.mono(MacTokens.textXs), .foregroundColor: MacTokens.ns(.textMuted), .paragraphStyle: p, .macEmbed: block], range: line)
            } else {
                var hide = Self.hidden
                p.minimumLineHeight = block.height; p.maximumLineHeight = block.height
                p.paragraphSpacing = blockGap
                hide[.paragraphStyle] = p
                hide[.macEmbed] = block
                s.addAttributes(hide, range: line)
                if let item = ListItem.parse(raw), item.kind != .ordered {
                    mark(s, item, content: content, line: line, in: text, top: MacTokens.space4)
                    if item.kind.task != nil { s.addAttribute(.macTask, value: content.location, range: NSRange(location: content.location, length: item.markerLength)) }
                }
            }
            return
        }

        // An X post saved as its Markdown (placed-capture.ts): the byline and
        // the quoted post are one soft card, as Tauri's link-cards.css.
        if let card = EditorSyntax.xCard(text, line, walks: xWalks) {
            styleXCardLine(s, text, content, line, raw: raw, card: card, active: active)
            return
        }

        // A GFM table: one grid, its columns lined up.
        if raw.contains("|"), tables.advance(text, line, active: marks == .show, on: tablePage(in: s)) {
            styleTableLine(s, text, content, line, tables, shown: marks == .show)
            return
        }

        // Blank line: the first one under a block is its break, drawn as the
        // block gap only; the others are empty lines that show (BlockGaps).
        // The one holding the caret shows too, whatever the syntax setting.
        if raw.trimmingCharacters(in: .whitespaces).isEmpty {
            if !editingLine, BlockGaps.isBreak(line, in: text) {
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = 0.01; p.maximumLineHeight = 0.01; p.paragraphSpacing = 0
                s.addAttribute(.paragraphStyle, value: p, range: line)
            } else if lead > 0 {
                // The caret of a paragraph about to be written stands where its words will.
                s.addAttribute(.paragraphStyle, value: paragraph(head: column.start), range: line)
            }
            return
        }

        // A line of pictures (one or several embeds, nothing else) is drawn
        // as the pictures, one under the other (Tauri's image nodes). They
        // are solid blocks (ImageAtoms): the caret never stops inside one,
        // so the syntax never shows; the line's one caret stop sits under
        // them, at its end.
        if marks != .show, let pictures = picturesLine(text, content, raw: raw) {
            var hide = Self.hidden
            hide[.paragraphStyle] = pictures.paragraph
            hide[.macImage] = pictures.embed
            s.addAttributes(hide, range: content)
            // The last character keeps the body's size: the caret after the
            // pictures is a line of text tall, not a hairline.
            s.addAttributes([.font: body, .foregroundColor: NSColor.clear], range: NSRange(location: NSMaxRange(content) - 1, length: 1))
            return
        }

        // `![](url)` of an X post or a YouTube video is the real thing
        // (Tauri's Preview look), drawn from the snapshot Tauri saved after
        // it; the caret on it shows the line as typed, the snapshot muted.
        // (A video in the editor itself is a card that plays, above.)
        if let preview = LinkLooks.preview(raw) {
            if !active, let post = MacPostEmbed.make(raw, column: columnWidth, indent: column.start, remote: previewsAllowed) {
                var attrs = Self.hidden
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = post.size.height; p.maximumLineHeight = post.size.height
                p.paragraphSpacing = blockGap; p.paragraphSpacingBefore = blockGap
                attrs[.paragraphStyle] = p
                attrs[.macPost] = post
                attrs[.macURL] = post.url
                s.addAttributes(attrs, range: content)
                return
            }
            if active, preview.comment != NSNotFound, preview.comment < content.length {
                let head = NSRange(location: content.location, length: preview.comment)
                styleInline(s, text, head, active: active, base: body)
                s.addAttributes([.font: MacTokens.mono(MacTokens.textXs), .foregroundColor: MacTokens.ns(.textMuted)],
                                range: NSRange(location: content.location + preview.comment, length: content.length - preview.comment))
                return
            }
        }

        // A link on a line of its own reads as a card (links-storage.md: the
        // bare address is the card look); the caret on it shows the address.
        // The card asks the page for its preview, so a private note keeps the link.
        if !active, previewsAllowed, let url = Self.cardURL(raw) {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = Self.cardHeight; p.maximumLineHeight = Self.cardHeight
            p.paragraphSpacing = blockGap; p.paragraphSpacingBefore = blockGap
            s.addAttributes([.foregroundColor: NSColor.clear, .paragraphStyle: p, .macCard: url, .macURL: url], range: content)
            return
        }

        // Headings, at the margin or in the text of an item.
        if let level = BlockModel.headingLevel(raw) {
            let isTitle = titleFromFirstHeading && level == 1 && line.location == Self.titleLine(text, after: frontmatter)?.location
            let font: NSFont
            if isTitle {
                let size = MacTokens.titleSize
                font = MacAppearance.noteFont(size, .semibold)
                s.addAttributes([.kern: -0.02 * size, .paragraphStyle: paragraph(after: MacTokens.space4 + titleGap, spacing: Self.headingGap), .macTitle: true], range: content)
            } else {
                font = Self.headingFont(level)
                s.addAttributes([.kern: MacTokens.trackingSnug * font.pointSize,
                                 .paragraphStyle: paragraph(head: column.start, before: MacTokens.space3, after: Self.headingGap, spacing: Self.headingGap)], range: content)
            }
            s.addAttribute(.font, value: font, range: content)
            styleHeadingWords(s, text, content, level, font, active: active)
            if !isTitle, hasSection(line, in: text) { markFold(s, line, level: font, in: text) }
            return
        }

        // Thematic break: Tauri's divider, a hairline across the column;
        // the caret on it shows the `---` as typed.
        if EditorSyntax.isRule(raw) {
            if active {
                s.addAttributes(muted, range: content)
            } else {
                let p = NSMutableParagraphStyle()
                p.minimumLineHeight = Self.ruleHeight; p.maximumLineHeight = Self.ruleHeight
                s.addAttributes([.foregroundColor: NSColor.clear, .paragraphStyle: p, .macRule: true], range: content)
            }
            return
        }

        // Quotes and callouts.
        let quoteLead = raw.prefix { $0 == " " || $0 == "\t" }.count
        let quote = raw.dropFirst(quoteLead)
        if quote.first == ">" {
            let markerEnd = quoteLead + (quote.hasPrefix("> ") ? 2 : 1)
            if let callout = EditorSyntax.callout(text, line) {
                styleCallout(s, text, line, content, raw: raw, markerLength: markerEnd, callout: callout, active: active)
                return
            }
            let marker = NSRange(location: content.location, length: markerEnd)
            s.addAttributes([.foregroundColor: MacTokens.ns(.textSecondary), .paragraphStyle: paragraph(head: column.start + MacTokens.space4, first: column.start + (active ? 0 : MacTokens.space4))], range: content)
            styleLead(s, marker, of: content, active: active, words: body)
            styleInline(s, text, NSRange(location: NSMaxRange(marker), length: content.length - markerEnd), active: active, base: body)
            return
        }

        // Lists and tasks.
        if let item = ListItem.parse(raw) {
            let marker = NSRange(location: content.location, length: item.markerLength)
            let textRange = NSRange(location: NSMaxRange(marker), length: content.length - item.markerLength)
            // Its words can be a title (`- ## Words`): it looks like one at
            // the margin, beside the item's own mark.
            let level = BlockModel.headingLevel(text.substring(with: textRange)), font = level.map(Self.headingFont)
            let isFirst = columns.line(at: line.location)?.isFirst == true
            func shape(first: CGFloat? = nil) -> NSParagraphStyle {
                guard font != nil else { return paragraph(head: column.words, first: first, after: gap(afterItem: line, in: text)) }
                return paragraph(head: column.words, first: first, before: isFirst ? 0 : MacTokens.space3, after: Self.headingGap, spacing: Self.headingGap)
            }
            if active || item.kind == .ordered {
                s.addAttribute(.paragraphStyle, value: shape(first: column.start), range: content)
                showMark(s, marker, room: column.words - column.start)
            } else {
                s.addAttribute(.paragraphStyle, value: shape(), range: content)
                collapse(s, marker)
                mark(s, item, content: content, line: line, in: text, level: font ?? MacTokens.inter(Self.bodySize))
            }
            if let font { s.addAttributes([.font: font, .kern: MacTokens.trackingSnug * font.pointSize], range: textRange) }
            if let state = item.kind.task, state.isClosed {
                // Tauri reads a done task muted, without a strike; a cancelled one is struck out.
                s.addAttribute(.foregroundColor, value: MacTokens.ns(.textMuted), range: textRange)
                if state == .cancelled { s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: textRange) }
            }
            if item.kind.task != nil {
                s.addAttribute(.macTask, value: content.location, range: marker)
            }
            guard let level, let font else { return styleInline(s, text, textRange, active: active, base: body) }
            styleHeadingWords(s, text, textRange, level, font, active: active)
            if item.kind == .bullet, Self.hasNested(line, text) { markFold(s, line, level: font, in: text) }
            return
        }

        // An item's own words, set in under it, stand under its first ones.
        if lead > 0 { s.addAttribute(.paragraphStyle, value: paragraph(head: column.start), range: content) }
        styleInline(s, text, content, active: active, base: body)
    }

    private static func headingFont(_ level: Int) -> NSFont {
        let size = [MacTokens.text2xl, MacTokens.textXl, MacTokens.textLg, MacTokens.textBase, MacTokens.textBase, MacTokens.textBase][level - 1]
        return MacAppearance.noteFont((size * MacAppearance.textScale).rounded(), .semibold)
    }

    /// Between a heading's lines, and under the last one.
    private static let headingGap = MacTokens.space1

    /// A heading's hashes, which `content` starts with, and its words.
    private func styleHeadingWords(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ level: Int, _ font: NSFont, active: Bool) {
        let marks = NSRange(location: content.location, length: level + 1)
        styleLead(s, marks, of: content, active: active, words: font)
        styleInline(s, text, NSRange(location: NSMaxRange(marks), length: content.length - marks.length), active: active, base: font)
    }

    /// The arrow after the words of `line`, which has something to fold under
    /// it. Zoomed into, it shows all of it.
    private func markFold(_ s: NSTextStorage, _ line: NSRange, level font: NSFont, in text: NSString) {
        guard zoom?.location != line.location else { return }
        s.addAttribute(.macFold, value: MacFoldMark(isShut: isShut(under: line, in: text), font: font), range: line)
    }

    /// A list line's drawn dot or box, where the line starts.
    private func mark(_ s: NSTextStorage, _ item: ListItem, content: NSRange, line: NSRange, in text: NSString, top: CGFloat? = nil, level font: NSFont = MacTokens.inter(MacMarkdownStyler.bodySize)) {
        let foldable = item.kind == .bullet && Self.hasNested(line, text)
        let marker = MacListMarker(kind: item.kind, start: column(at: line.location).start,
                                   foldable: foldable, folded: foldable && isShut(under: line, in: text), top: top, font: font)
        s.addAttribute(.macMarker, value: marker, range: NSRange(location: content.location, length: 1))
    }

    // MARK: Inline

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

    private func styleInline(_ s: NSTextStorage, _ text: NSString, _ range: NSRange, active: Bool, base: NSFont) {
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

    private static func footnoteFont(_ size: CGFloat) -> NSFont { MacAppearance.noteFont(size * 0.7, .semibold) }

    /// A footnote's number: small, raised, in the accent.
    private func footnoteNumber(_ s: NSTextStorage, _ r: NSRange, base: NSFont) {
        s.addAttributes([.font: Self.footnoteFont(base.pointSize), .baselineOffset: base.pointSize * 0.35,
                         .foregroundColor: MacTokens.ns(.accent)], range: r)
    }

    // MARK: X posts

    /// The lines of one pass ask which post they are in once.
    private var xWalks = LazyWalks()
    private static let quoteMark = try! NSRegularExpression(pattern: #"^[ \t]*> ?"#)

    /// The room after a list item: the list's own, or a block's when an X
    /// post's card is the very next line, which stands as far off as under
    /// any words. An empty line between has its own room: were the post
    /// counted over it, a letter typed there would move the post.
    private func gap(afterItem line: NSRange, in text: NSString) -> CGFloat {
        let next = NSMaxRange(line)
        guard next < text.length else { return itemGap }
        let below = text.lineRange(for: NSRange(location: next, length: 0))
        return EditorSyntax.xCard(text, below, walks: xWalks) == nil ? itemGap : blockGap
    }

    /// A line of an X post card (the iPhone's styleCardLine): no bullet, the
    /// byline drawn as X does away from the caret, the post's words plain
    /// (not a quote) and its pictures drawn, all inside the card's padding.
    private func styleXCardLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange,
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
        let quote = Self.quoteMark.firstMatch(in: raw, range: NSRange(location: 0, length: (raw as NSString).length))
        let words = quote.map { (raw as NSString).substring(from: $0.range.length) } ?? raw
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
        let marker = NSRange(location: content.location, length: quote?.range.length ?? 0)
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
        if card.first, let item = ListItem.parse(raw) {
            // The byline as typed: its bullet muted, its words inline.
            let bullet = NSRange(location: content.location, length: item.markerLength)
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
    private func styleCallout(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ content: NSRange, raw: String, markerLength: Int, callout: (block: NSRange, kind: String, first: Bool, last: Bool), active: Bool) {
        let inset = MacBlock.padding
        let marker = NSRange(location: content.location, length: markerLength)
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
        let item = callout.first ? nil : ListItem.parse(String(raw.dropFirst(marker.length)))
        let listed = item.flatMap { $0.kind == .bullet || $0.kind == .ordered ? $0 : nil }
        if let listed {
            style.firstLineHeadIndent = inset + CGFloat(listed.depth) * listStep
            style.headIndent = style.firstLineHeadIndent + listStep
            if listed.kind == .bullet, !active { style.firstLineHeadIndent = style.headIndent }
        }
        s.addAttributes([.paragraphStyle: style,
                         .macBlock: block], range: content)
        styleLead(s, marker, of: content, active: active, words: self.body)
        var body = NSRange(location: NSMaxRange(marker), length: content.length - marker.length)
        if let listed {
            let listMarker = NSRange(location: NSMaxRange(marker), length: min(listed.markerLength, body.length))
            if listed.kind == .bullet, !active {
                collapse(s, listMarker)
                s.addAttribute(.macMarker, value: MacListMarker(kind: .bullet, start: inset + CGFloat(listed.depth) * listStep),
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

    // MARK: Line kinds

    static func trimmingNewline(_ line: NSRange, _ text: NSString) -> NSRange {
        var end = NSMaxRange(line)
        while end > line.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        return NSRange(location: line.location, length: end - line.location)
    }

    /// A divider line's height: the hairline sits in its middle.
    static let ruleHeight: CGFloat = 24
}

/// A list line's shape: its nesting, marker kind and marker length (indent
/// included), e.g. `\t- [ ] ` is depth 1, todo, 7.
struct ListItem {
    enum Kind: Equatable {
        case bullet, ordered
        /// A line with a box, in the state its mark says (`NoteMarks.TaskState`).
        case task(NoteMarks.TaskState)

        var task: NoteMarks.TaskState? { if case .task(let state) = self { state } else { nil } }
    }
    let depth: Int
    let kind: Kind
    let markerLength: Int

    private static let pattern = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(("# + NoteMarks.box + #")[ \t]+)?"#)

    static func parse(_ raw: String) -> ListItem? {
        let ns = raw as NSString
        guard !EditorSyntax.isRule(raw), let m = pattern.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let indent = ns.substring(with: m.range(at: 1))
        // A tab is one level; spaces count two to a level (Obsidian's and Kore's lists).
        let depth = indent.filter { $0 == "\t" }.count + indent.filter { $0 == " " }.count / 2
        let bullet = ns.substring(with: m.range(at: 2))
        let kind: Kind
        if m.range(at: 3).location != NSNotFound {
            // Group 4 is the whole box, `[x]`: its mark sits between the brackets.
            let box = m.range(at: 4)
            kind = .task(NoteMarks.TaskState(mark: ns.substring(with: NSRange(location: box.location + 1, length: 1))) ?? .todo)
        } else {
            kind = bullet.first?.isNumber == true ? .ordered : .bullet
        }
        return ListItem(depth: depth, kind: kind, markerLength: m.range.length)
    }
}

/// What `MacMarkerFragment` draws in a list line's gutter.
final class MacListMarker: NSObject {
    let kind: ListItem.Kind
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
    init(kind: ListItem.Kind, start: CGFloat, foldable: Bool = false, folded: Bool = false, top: CGFloat? = nil, font: NSFont = MacTokens.inter(MacMarkdownStyler.bodySize)) {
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
    fileprivate(set) var cells: TableCells?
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
