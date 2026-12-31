import UIKit

/// Live Markdown styling for the native editor. The text stays the exact
/// Markdown on disk (no conversion, no round-trip loss); only its attributes
/// change. Away from the caret the syntax disappears (`#`, `**`, `[[ ]]`, list
/// and task markers) and tasks and bullets are drawn as real checkboxes and
/// dots by `MarkerFragment`; on the caret's line the Markdown shows, muted,
/// so it stays editable.
///
/// Speed: a keystroke restyles only its own paragraph. Multi-line blocks (code
/// fences, frontmatter) are cached and shifted on each edit; they are rebuilt
/// only when an edit can open or close one.
final class MarkdownStyler: NSObject, NSTextStorageDelegate {
    /// Caret offset while editing; its line shows its Markdown. Nil when the
    /// keyboard is down: the whole note reads clean.
    var caret: Int?

    /// Set by the editor when a replaced range held block syntax, so the next
    /// edit rebuilds the block cache.
    var needsFullRestyle = false

    /// The note's name is drawn above its first `#` line (#872): that line
    /// reads as the text's first heading, one step under the name (Kore's
    /// `text-2xl`).
    var demotesTitleLine = false
    /// Marked text is being composed (dictation, IME): edits are not styled.
    var composing = false
    private var needsRestyleAfterComposing = false

    var blocks = Blocks(frontmatter: nil, fences: [], widgets: [])
    /// Where the text starts under the note's properties; nil without them.
    var textStart: Int? { blocks.frontmatter.map(NSMaxRange) }

    /// What the embeds draw from (an embedded note's words, shown frames, card heights).
    var embeds = EmbedServices()
    /// The block the page is zoomed into: only its lines show (a view state,
    /// the Markdown never changes). Moves with edits.
    private(set) var zoom: NSRange?

    /// The post whose words are open for editing (`PostWords`), and the room
    /// each run of them keeps for its field. Moves with edits.
    var openWords: OpenWords?
    struct OpenWords {
        /// The start of the post's byline.
        var post: Int
        var fields: [(range: NSRange, height: CGFloat)]
    }

    /// Where embedded pictures come from; nil draws embeds as their syntax.
    var images: EditorImages?
    /// The Type field above shows the note's tags as chips, so a leading or
    /// trailing paragraph of only `#tags` collapses (Tauri's
    /// tag-membership-paragraph). Set where the fields are drawn.
    var hidesTagMembership = false
    /// Those paragraphs in the text now; open while the caret is in one.
    private var membership: [NSRange] = []
    /// The text holds only these tags, as `#a #b`: the membership line.
    static func isTagOnly(_ paragraph: String) -> Bool {
        // Kore's tag: `#` after the start or a space, then a letter first.
        let ns = paragraph as NSString
        let all = NSRange(location: 0, length: ns.length)
        guard membershipTag.firstMatch(in: paragraph, range: all) != nil else { return false }
        return membershipTag.stringByReplacingMatches(in: paragraph, range: all, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private static let membershipTag = try! NSRegularExpression(pattern: #"(^|\s)#\p{L}[\p{L}\p{N}/_-]*"#)

    /// The membership lines in the text: the paragraph under the title (or
    /// the first one with no title) and the last one, the only two places
    /// one can sit, when they hold only tags. Each walk stops at the first
    /// line with words in it: on every key, a note of one long paragraph
    /// would otherwise be read whole, twice.
    func membershipParagraphs(_ text: NSString) -> [NSRange] {
        let length = text.length
        func blank(_ line: NSRange) -> Bool {
            text.rangeOfCharacter(from: Self.ink, options: [], range: line).location == NSNotFound
        }
        func tagsOnly(_ line: NSRange) -> Bool { Self.isTagOnly(text.substring(with: line)) }
        let from = blocks.frontmatter.map { NSMaxRange($0) } ?? 0
        guard from < length else { return [] }
        var found: [NSRange] = []
        // Down from under the title.
        var start = titleLineRange(in: text).map { NSMaxRange($0) } ?? from
        while start < length, case let line = text.lineRange(for: NSRange(location: start, length: 0)), blank(line) { start = NSMaxRange(line) }
        if start < length {
            var end = start
            while end < length {
                let line = text.lineRange(for: NSRange(location: end, length: 0))
                if blank(line) { break }
                guard tagsOnly(line) else { end = -1; break }
                end = NSMaxRange(line)
            }
            if end > start { found.append(NSRange(location: start, length: end - start)) }
        }
        // Up from the end.
        var end = length
        while end > from, case let line = text.lineRange(for: NSRange(location: end - 1, length: 0)), blank(line) { end = line.location }
        if end > from {
            var top = end
            while top > from {
                let line = text.lineRange(for: NSRange(location: top - 1, length: 0))
                if blank(line) { break }
                guard tagsOnly(line) else { top = -1; break }
                top = line.location
            }
            if top >= from, top < end, case let last = NSRange(location: top, length: end - top), last != found.first { found.append(last) }
        }
        return found.filter { range in
            range.location >= from
                && !blocks.fences.contains { NSIntersectionRange($0, range).length > 0 }
                && !blocks.widgets.contains { NSIntersectionRange($0.range, range).length > 0 }
                && !sections(text).contains { $0.isPage && NSIntersectionRange($0.whole, range).length > 0 }
        }
    }

    /// The folds a person turned in this note, by their key: the headings
    /// folded away behind their chevron (Tauri's heading-fold plugin), the
    /// callouts turned from how they are written, the pages open where they are.
    var folded: Set<String> = []
    var openPages: PageBlocks.Open { .init(zoom: zoom, inPlace: folded) }
    /// The text's width, which pictures fit into.
    var contentWidth: CGFloat = 320
    /// False in a `private: true` note: no link card, favicon or page title
    /// is fetched for it (Kore's note pane turns previews off there).
    var previewsAllowed = true

    var body = Tokens.prose(Tokens.bodySize)

    /// How syntax is put out of sight: TextKit 2 cannot leave a character
    /// without a glyph, so it is a font too small to see.
    let hidden: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: 0.01),
        .foregroundColor: UIColor.clear,
        .kern: 0,
    ]

    private var hiddenMarker = HiddenMarker()

    /// A list line's own marker (`- `, `- [ ] `), invisible and taking no
    /// room, but in the body font: an empty item keeps a body-text line, so
    /// its caret is text height and its dot sits on the text's centre.
    /// The nesting indent before it is put away with `hideLead`, which gives
    /// a tab its stop: it has no width of its own to cancel.
    func collapseMarker(_ s: NSMutableAttributedString, _ range: NSRange) {
        hiddenMarker.hide(range, of: s, in: body, hidden: hidden)
    }

    /// Tauri's iPhone prose (index.css): a 1.5 line, 0.4em between blocks,
    /// and list markers in a column one line high.
    var lineMultiple: CGFloat = 0
    var blockGap: CGFloat = 0
    /// `1lh`: how far right of its mark an item's words start.
    var listStep: CGFloat = 0
    private var columnSizes = ListColumns.Sizes(step: 0, digit: 0, tail: 0)
    /// Where the lines of the lists start, as the page draws them.
    var columns = ListColumns()
    /// How wide each list number is drawn with its space.
    private var numberWidths: [String: CGFloat] = [:]
    var paragraph = NSParagraphStyle()

    override init() {
        super.init()
        measure()
    }

    /// The height of a line of plain text.
    static var lineHeight: CGFloat { Tokens.lineHeight(Tokens.leadingRelaxed * Tokens.bodySize) }
    /// Between a paragraph and the block under it.
    static var blockGap: CGFloat { (0.4 * Tokens.prose(Tokens.bodySize).pointSize).rounded() }

    /// The body size's own spacing, worked out again when the size moves.
    private func measure() {
        tables = EditorSyntax.TableLayout()
        body = Tokens.prose(Tokens.bodySize)
        letters = Self.letterWidths()
        lineMultiple = Self.lineHeight / body.lineHeight
        blockGap = Self.blockGap
        listStep = (Tokens.leadingRelaxed * body.pointSize).rounded()
        numberWidths = [:]
        columnSizes = ListColumns.Sizes(step: listStep, digit: numberWidth("0"), tail: numberWidth(".") + Tokens.space2)
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = lineMultiple
        p.paragraphSpacing = blockGap
        paragraph = p
    }

    /// How wide `number` is drawn in the text's own face.
    func numberWidth(_ number: String) -> CGFloat {
        if let known = numberWidths[number] { return known }
        let width = (number as NSString).size(withAttributes: [.font: body, .kern: Tokens.trackingSnug * Tokens.bodySize]).width
        numberWidths[number] = width
        return width
    }

    /// The system text size changed (Dynamic Type): the note restyles at
    /// the new size where it stands.
    func resize(_ storage: NSTextStorage) {
        guard body.pointSize != Tokens.bodySize else { return }
        measure()
        storage.beginEditing()
        restyleAll(storage)
        storage.endEditing()
    }

    /// The block break, the first blank line under a block
    /// (`BlockGaps.isBreak`), which Tauri draws as no line at all (the
    /// block gap is the space). Every other blank line is an empty line.
    private lazy var blankParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = 0.01
        p.maximumLineHeight = 0.01
        p.lineHeightMultiple = 0.01
        return p
    }()

    /// Collapsed lines: the frontmatter, a folded card.
    lazy var collapsedParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = 0.01
        p.maximumLineHeight = 0.01
        p.lineHeightMultiple = 0.01
        p.paragraphSpacing = 0
        p.paragraphSpacingBefore = 0
        return p
    }()

    /// The columns of the table styled last, kept from one pass to the next:
    /// a long table fills in over many, and each would measure all of it.
    private var tables = EditorSyntax.TableLayout()
    /// The table's columns as they were drawn before words being composed in it.
    var composedTable: EditorSyntax.TableLayout?
    /// The table rows being styled, as they were before.
    var drawnRows = DrawnRows()
    private var letters = MarkdownStyler.letterWidths()
    private static func letterWidths() -> LetterWidths {
        LetterWidths(regular: Tokens.prose(Tokens.bodySize), heavy: Tokens.prose(Tokens.bodySize, .semibold), tracking: Tokens.trackingSnug * Tokens.bodySize)
    }
    func tablePage(in storage: NSTextStorage) -> EditorSyntax.TablePage {
        EditorSyntax.TablePage(width: contentWidth, pad: Tokens.space3, margin: Tokens.space2, measure: { [unowned self] in cellWidth($0, header: $1) }, added: letters.width, caret: caret) { [drawnRows] rows in
            guard let row = rows.first?.location else { return nil }
            return drawnRows.tables[row] ?? Self.tableRow(at: row, in: storage).map { .init(scroll: $0.scroll) }
        }
    }

    /// The row of a table drawn at `location`.
    static func tableRow(at location: Int, in storage: NSAttributedString) -> CardPart? {
        guard location < storage.length, let card = storage.attribute(.koreCard, at: location, effectiveRange: nil) as? CardPart, card.grid else { return nil }
        return card
    }

    /// Lazy list walks of the styling pass under way.
    var walks: LazyWalks?

    var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: body,
            .foregroundColor: Tokens.text,
            .paragraphStyle: paragraph,
            .kern: Tokens.trackingSnug * Tokens.bodySize,
        ]
    }

    // MARK: Profiling

    /// Set by the typing profile (TypingProfileTests): each named step of a
    /// key's styling, in milliseconds. Nil everywhere else, where a step is
    /// only a nil check.
    static var probe: ((String, Double) -> Void)?

    private static func timed<T>(_ name: String, _ body: () -> T) -> T {
        guard let probe else { return body() }
        let began = DispatchTime.now().uptimeNanoseconds
        defer { probe(name, Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6) }
        return body()
    }

    // MARK: The text's shape

    /// The text's lines that shape others, and its sections: read once for a
    /// text, however many passes style it.
    private var scanned: NoteScan?
    private var sectioned: (title: NSRange?, sections: [HeadingFolds.Section])?

    func scan(_ text: NSString) -> NoteScan {
        if let scanned { return scanned }
        Self.probe?("scan.build", 1)
        let scan = NoteScan(text)
        scanned = scan
        return scan
    }

    func sections(_ text: NSString) -> [HeadingFolds.Section] {
        let title = titleLineRange(in: text)
        if let sectioned, sectioned.title == title { return sectioned.sections }
        let sections = HeadingFolds.sections(text, title: title, scan: scan(text), protected: (blocks.frontmatter, blocks.fences))
        sectioned = (title, sections)
        return sections
    }

    /// The headings' sections folded shut, each from its heading on. (A
    /// bullet's lines are its block already.)
    func shut(in text: NSString) -> [NSRange] {
        folded.isEmpty ? [] : sections(text).filter { !$0.startsFolded && $0.isFolded(folded) }.map(\.whole)
    }

    // MARK: Slices

    /// The stretch of the note on screen, with some room around it. A page
    /// that fills in over a few frames sets this: a restyle of the whole
    /// note then styles that stretch at once and leaves the rest `pending`.
    /// Nil styles everything at once (a short snippet, a version to read).
    var shown: (() -> NSRange)?
    /// What still wears an older style, or none: never on screen.
    private(set) var pending = IndexSet()
    /// The characters of `range` changed, `delta` more than before.
    var onEdited: ((_ range: NSRange, _ delta: Int) -> Void)?
    /// Characters were replaced: where in the text as it was, and by what.
    var onReplaced: ((_ range: NSRange, _ text: String) -> Void)?
    /// The Undo of the text it styles, told of every change to it.
    var history: TextHistory?
    /// `range` has its style.
    var onStyled: ((_ range: NSRange) -> Void)?

    /// Styles what is pending in `range`, out to whole paragraphs and cards.
    func style(_ storage: NSTextStorage, pendingIn range: Range<Int>) {
        let waiting = pending.intersection(IndexSet(integersIn: range))
        guard let last = waiting.last else { return }
        let text = storage.string as NSString
        guard last < text.length else { pending = []; return }
        storage.beginEditing()
        for run in waiting.rangeView where pending.contains(run.lowerBound) || pending.contains(run.upperBound - 1) {
            styleRange(storage, in: blocks.whole(text.paragraphRange(for: NSRange(run))))
        }
        storage.endEditing()
    }

    // MARK: Entry points

    /// When the last edit of characters reached the text: the
    /// `keystroke_work` timer's start for a typed key. Not when the keyboard
    /// first offered the key: its own bookkeeping before the insert is the
    /// system's, the same in any text view.
    private(set) var editStarted: UInt64 = 0

    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        editStarted = DispatchTime.now().uptimeNanoseconds
    }

    /// The folds as the last pass drew them: an edit that changes them away
    /// from its own lines (an undone fold, a folded bullet split in two, a
    /// folded heading's twin typed above it) restyles the whole note.
    private var drawnFolds = DrawnFolds()

    /// The line the last edit was in, where its words end (before its line
    /// break), and what it was to the note's shape.
    private var editedLine: (range: NSRange, wordsEnd: Int, shape: LineShape)?

    /// What one line is to the note's shape: all that the bullets' folds
    /// (`BlockModel.parentItems`, `HeadingFolds.items`) and the lines that
    /// shape others (`NoteScan`, headings, callouts, the title) read of it.
    private struct LineShape: Equatable {
        let blank: Bool, width: Int, item: Bool, bullet: Bool, folded: Bool, post: Bool
        /// What the lists' columns read of it (`ListColumns.digits`).
        let digits: Int?
        /// Which it holds of a heading, a quote or callout, a fence, a rule, a
        /// callout's head and a page id: one more or less is a line the
        /// note's scan gains or loses.
        let marks: [Bool]

        init(_ text: NSString, _ line: NSRange) {
            let raw = text.substring(with: line)
            blank = BlockModel.isBlank(raw)
            width = BlockModel.width(of: raw)
            item = BlockModel.isItem(raw)
            bullet = item && BlockModel.isBullet(raw)
            folded = bullet && BlockModel.isFoldedBullet(raw)
            post = item && raw.contains("**") && EditorSyntax.xCard(text, line) != nil
            let lead = raw.drop { $0 == " " || $0 == "\t" }
            digits = ListColumns.digits(line, lead: line.location + raw.utf16.count - lead.utf16.count, in: text)
            marks = [lead.hasPrefix("#") || item && NoteLine.heading(on: line, in: text) != nil, lead.hasPrefix(">"), BlockModel.fenceMark(raw) != nil, EditorSyntax.isRule(raw.trimmingCharacters(in: .newlines)),
                     raw.contains("[!"), raw.contains("^p")]
        }

        /// Words only: nothing that shapes other lines.
        var plain: Bool { digits == nil && !item && !marks.contains(true) }
    }

    /// What an edit did to the note's shape, read from its own line.
    private enum Reshape {
        /// Line breaks came or went, or the line's shape changed: read it all again.
        case unknown
        /// A list item's or marked line's words changed: the bullets and
        /// their folds are as they were, the sections' keys may not be.
        case words
        /// A plain line's words changed: every line and section only moves.
        case plain
    }

    private func reshape(_ text: NSString, _ edited: NSRange, _ delta: Int, _ lines: NSRange) -> Reshape {
        func unknown(_ why: String) -> Reshape { Self.probe?("reshape." + why, 1); return .unknown }
        guard let last = editedLine else { return unknown("first") }
        // TextKit can report the whole paragraph as edited (a key typed with
        // the typing attributes): the edit is read from the line itself.
        guard edited.location >= last.range.location, NSMaxRange(edited) <= NSMaxRange(lines) else { return unknown("outside") }
        guard lines.location == last.range.location, lines.length == last.range.length + delta else { return unknown("lines") }
        // Still one paragraph, ending as it did (with its line break or as the note's end).
        var end = 0, wordsEnd = 0
        text.getParagraphStart(nil, end: &end, contentsEnd: &wordsEnd, for: NSRange(location: lines.location, length: 0))
        guard end == NSMaxRange(lines), (end > wordsEnd) == (NSMaxRange(last.range) > last.wordsEnd) else { return unknown("paragraph") }
        let typed = NSRange(location: edited.location, length: max(0, min(NSMaxRange(edited), wordsEnd) - edited.location))
        guard text.substring(with: typed).rangeOfCharacter(from: .newlines) == nil else { return unknown("newline") }
        guard LineShape(text, lines) == last.shape else { return unknown("shape") }
        Self.probe?(last.shape.plain ? "reshape.plain" : "reshape.words", 1)
        return last.shape.plain ? .plain : .words
    }

    private func noteEditedLine(_ text: NSString, _ lines: NSRange) {
        // One paragraph only: an edit over several lines is read in full next time.
        guard NSMaxRange(lines) == NSMaxRange(text.paragraphRange(for: NSRange(location: lines.location, length: 0))) else {
            editedLine = nil
            return
        }
        var end = 0
        text.getParagraphStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: lines.location, length: 0))
        editedLine = (lines, end, LineShape(text, lines))
    }

    /// The text's shape after an edit of a plain line's words at `location`:
    /// lines below move, sections holding the line grow or shrink.
    private func moveShape(at location: Int, by delta: Int, oldLength: Int) {
        func line(_ r: NSRange) -> NSRange { r.location > location ? NSRange(location: r.location + delta, length: r.length) : r }
        func body(_ r: NSRange) -> NSRange {
            if r.location > location { return NSRange(location: r.location + delta, length: r.length) }
            let holds = location < NSMaxRange(r) || NSMaxRange(r) == oldLength
            return holds ? NSRange(location: r.location, length: max(0, r.length + delta)) : r
        }
        moveScan(at: location, by: delta, oldLength: oldLength)
        sectioned = sectioned.map { cached in
            (cached.title.map(line), cached.sections.map { Section(line: line($0.line), body: body($0.body), key: $0.key, startsFolded: $0.startsFolded) })
        }
    }

    /// The scan's lines after an edit inside one of them or above them: the
    /// line holding `location` (or the note's last, typed at its end) grows
    /// or shrinks, the lines below move.
    private func moveScan(at location: Int, by delta: Int, oldLength: Int) {
        scanned?.move { r in
            if r.location > location { return NSRange(location: r.location + delta, length: r.length) }
            let holds = location < NSMaxRange(r) || NSMaxRange(r) == oldLength && location == oldLength
            return holds ? NSRange(location: r.location, length: max(0, r.length + delta)) : r
        }
    }

    private typealias Section = HeadingFolds.Section

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        // The bench splits a key's work: this styling, then the layout.
        let began = PerfBench.on ? DispatchTime.now().uptimeNanoseconds : 0
        defer { if PerfBench.on { Perf.shared.record("key_style", ms: Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000) } }
        let text = textStorage.string as NSString
        history?.changed(to: text, edited: editedRange, delta: delta)
        let lines = text.paragraphRange(for: editedRange)
        composedTable = composing ? composedTable ?? tables : nil
        let tableChange = tables.edit(text, lines, delta: delta, on: tablePage(in: textStorage))
        // Typing in a line's words leaves the note's shape as it was: it is
        // moved, not read again, on every key of a long note.
        let shape = reshape(text, editedRange, delta, lines)
        switch shape {
        case .plain:
            moveShape(at: editedRange.location, by: delta, oldLength: text.length - delta)
        case .words:
            // The same lines shape the note; a list item's or heading's key may not be the same.
            moveScan(at: editedRange.location, by: delta, oldLength: text.length - delta)
            sectioned = nil
        case .unknown:
            scanned = nil
            sectioned = nil
        }
        noteEditedLine(text, lines)
        Self.timed("heights") { onEdited?(editedRange, delta) }
        if !pending.isEmpty {
            let replaced = editedRange.length - delta
            pending.remove(integersIn: editedRange.location..<(editedRange.location + replaced))
            pending.shift(startingAt: editedRange.location + replaced, by: delta)
        }
        onReplaced?(NSRange(location: editedRange.location, length: editedRange.length - delta), text.substring(with: editedRange))
        // The membership lines move with the edit: only a change in them restyles far lines.
        // One the edit replaced any of is gone: read again, it restyles.
        if !membership.isEmpty {
            let end = editedRange.location + editedRange.length - delta
            membership = membership.compactMap { line in
                if NSMaxRange(line) <= editedRange.location { return line }
                return line.location >= end ? NSRange(location: line.location + delta, length: line.length) : nil
            }
        }
        if let open = openWords {
            openWords?.post = open.post >= editedRange.location ? open.post + delta : open.post
            openWords?.fields = open.fields.map { (Blocks.moved($0.range, at: editedRange.location, by: delta), $0.height) }
        }
        if let zoomed = zoom {
            let replaced = NSRange(location: editedRange.location, length: editedRange.length - delta)
            let moved = BlockModel.moved(zoomed, replacing: replaced, by: delta, in: text)
            zoom = moved.zoom
            if moved.elsewhere { needsFullRestyle = true }
        }
        columns.move(editedRange, replaced: editedRange.length - delta)
        // Text still being composed (dictation, IME) is styled once committed.
        if composing {
            editedLine = nil
            needsRestyleAfterComposing = true
            blocks.shift(at: editedRange.location, by: delta)
            composeCells(textStorage, text, editedRange)
            return
        }
        if needsRestyleAfterComposing { needsRestyleAfterComposing = false; needsFullRestyle = true }
        let touched = text.substring(with: lines)
        let inFrontmatter = blocks.frontmatter.map { lines.location < NSMaxRange($0) } ?? false
        let opensFrontmatter = lines.location == 0 && touched.hasPrefix("---")
        let inWidget = blocks.widgets.contains { NSIntersectionRange($0.range, lines).length > 0 || NSMaxRange($0.range) == lines.location }
        // The caret moves with the edit: its line is styled with the caret
        // where it lands, not where it stood. Deleting back to `> ` styled
        // the line as away from the caret, its marker collapsed under it:
        // a caret 0.01 pt high (EditorFuzzTests).
        if let old = caret {
            let replaced = editedRange.length - delta
            if old >= editedRange.location + replaced { caret = old + delta }
            // Inside the edit when TextKit reports the key's whole paragraph:
            // the caret went on by what was typed. Put at the edit's end, it
            // opened the next line's syntax on every key.
            // It can name the letter after the caret as edited too.
            else if old > editedRange.location || old == editedRange.location && delta > 0 { caret = min(max(old + delta, editedRange.location), NSMaxRange(editedRange)) }
        }
        if needsFullRestyle || editedRange.length > Self.slice * 2 || touched.contains("```") || shape == .unknown && isCodeReshaped(text, editedRange, by: delta) || inWidget || inFrontmatter || opensFrontmatter {
            needsFullRestyle = false
            restyleAll(textStorage, edited: editedRange)
        } else {
            blocks.shift(at: editedRange.location, by: delta)
            // A card's lines draw as one piece: an edit in it restyles it
            // whole (a callout's kind, a table's column widths).
            // A lazy continuation line takes its indent from the item above,
            // and that item its gap from the line below: both restyle. So does
            // the blank line under a block, its break (BlockGaps).
            var range = lines
            if range.location > 0 { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: range.location - 1, length: 0))) }
            // An edit that ends in a newline leaves the rest of its line on the next one.
            // Not a key in a table's row, which TextKit can report as the whole row.
            if tableChange != .words { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: NSMaxRange(editedRange), length: 0))) }
            if NSMaxRange(range) < text.length { range = NSUnionRange(range, text.paragraphRange(for: NSRange(location: NSMaxRange(range), length: 0))) }
            if let card = EditorSyntax.xCard(text, lines) { range = NSUnionRange(range, card.item) }
            if let callout = EditorSyntax.callout(text, lines) { range = NSUnionRange(range, callout.block) }
            // A 10th item, or one set in or out, moves lines the edit is not in.
            if shape == .unknown {
                let drawn = columns
                columns = listColumns(text)
                if let moved = columns.moved(since: drawn) { range = NSUnionRange(range, onScreen(text.paragraphRange(for: moved), around: lines, in: text)) }
            }
            // New words that leave a table's columns in place redraw their row alone.
            // Rows the edit made a table, or ended as one, change their look with it.
            for rows in tables.rows(after: tableChange, touching: range, in: text, isDrawn: { Self.tableRow(at: $0.location, in: textStorage) != nil }) {
                range = NSUnionRange(range, onScreen(rows.range, around: lines, in: text))
            }
            if shape != .plain { range = leftBehind(under: range, textStorage, text) }
            // A closed page says on its title's line what the lines in it say.
            if let page = closedPage(over: lines.location, in: text) { range = NSUnionRange(range, page.line) }
            if shape != .plain, drawnFolds.changed(to: folds(text), by: editedRange, delta: delta, outside: range) {
                restyleAll(textStorage, edited: editedRange)
            } else {
                style(textStorage, in: range)
            }
        }
    }

    /// Whether an edit made code of other lines, or ended some: a mark of a
    /// block came, went or lost a character, or a block was cut away whole.
    private func isCodeReshaped(_ text: NSString, _ edited: NSRange, by delta: Int) -> Bool {
        var drawn = blocks
        drawn.shift(at: edited.location, by: delta)
        return drawn.fences != BlockModel.fences(in: text)
    }

    /// How many characters at the start of `line` only nest it in a list: out
    /// of sight, and never a place for the caret.
    func hiddenLead(of line: NSRange, in text: NSString) -> Int { columns.lead(of: line, in: text) }

    /// The mark of a page at the end of the line around `offset`, never a
    /// place for the caret either: it stays at the end of the words.
    func hiddenPageMark(around offset: Int, in text: NSString) -> NSRange? {
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(max(0, offset), text.length - 1), length: 0))
        guard let mark = PageBlocks.hiddenMark(in: text.substring(with: Self.trimmedLine(text, line))),
              !(blocks.fences + [blocks.frontmatter].compactMap { $0 }).contains(where: { NSLocationInRange(line.location, $0) }) else { return nil }
        return NSRange(location: line.location + mark.location, length: mark.length)
    }

    private func listColumns(_ text: NSString) -> ListColumns {
        guard scan(text).hasListItem else { return ListColumns(step: listStep) }
        return ListColumns(text, skipping: (blocks.frontmatter, blocks.fences), sizes: columnSizes)
    }

    /// `range` and the lines right under it still drawn as part of a callout
    /// or a list item that an edit ended, or not yet of one it began.
    private func leftBehind(under range: NSRange, _ storage: NSTextStorage, _ text: NSString) -> NSRange {
        let walks = LazyWalks()
        var end = NSMaxRange(range)
        while end < text.length {
            let line = text.paragraphRange(for: NSRange(location: end, length: 0))
            let words = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            let card = storage.attribute(.koreCard, at: end, effectiveRange: nil) as? CardPart
            if words.hasPrefix(">") {
                // Only a callout's card has a tone; a post's quote has none.
                if (card?.tone != nil) == (EditorSyntax.callout(text, line) != nil) { break }
            } else {
                if card != nil || NoteLine.endsItem(words) || NoteLine.onPage(line, in: text).item != nil { break }
                let drawn = (storage.attribute(.paragraphStyle, at: end, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? 0
                if drawn == textIndent(of: line, in: text, walks: walks) { break }
            }
            end = NSMaxRange(line)
        }
        return NSRange(location: range.location, length: end - range.location)
    }

    /// The rows of the table `block` to style now, the ones on screen and the
    /// edited `lines`; the others follow over the next frames.
    private func onScreen(_ block: NSRange, around lines: NSRange, in text: NSString) -> NSRange {
        guard let shown, block.length > Self.slice else { return block }
        pending.insert(integersIn: block.location..<NSMaxRange(block))
        let near = NSIntersectionRange(shown(), block)
        // An edit from elsewhere (sync, an agent) may be far from the page.
        guard near.length > 0, abs(near.location - lines.location) < 2 * Self.slice else { return lines }
        return text.paragraphRange(for: near)
    }

    /// The page's width changed: a table's columns share it out again.
    func restyleTables(_ storage: NSTextStorage) {
        var hasTable = false
        storage.enumerateAttribute(.koreCard, in: NSRange(location: 0, length: storage.length)) { value, _, stop in
            hasTable = (value as? CardPart)?.grid == true
            stop.pointee = ObjCBool(hasTable)
        }
        if hasTable { restyleUnlessComposing(storage) }
    }

    /// About a screen and a half of text: what one frame's slice styles.
    static let slice = 2000

    /// Restyles the whole note: all of it now, or (`shown`) the text on
    /// screen and around the edit now and the rest over the next frames.
    func restyleAll(_ storage: NSTextStorage, edited: NSRange? = nil) {
        let text = storage.string as NSString
        let all = NSRange(location: 0, length: text.length)
        scanned = nil
        sectioned = nil
        blocks = Self.blockRanges(text)
        columns = listColumns(text)
        pending = []
        guard let shown, all.length > 0 else { style(storage, in: all); return }
        pending = IndexSet(integersIn: 0..<all.length)
        // An edit as long as a page (a paste) is only styled where it shows.
        for part in [shown(), edited.flatMap { $0.length > Self.slice ? nil : $0 }].compactMap({ $0 }) {
            let inside = NSRange(location: min(part.location, all.length), length: min(part.length, all.length - min(part.location, all.length)))
            style(storage, in: blocks.whole(text.paragraphRange(for: inside)))
        }
    }

    /// Composing ended (the words were committed, or dictation stopped):
    /// what arrived meanwhile is styled now.
    func finishComposing(_ storage: NSTextStorage) {
        composing = false
        guard needsRestyleAfterComposing else { return }
        needsRestyleAfterComposing = false
        storage.beginEditing()
        restyleAll(storage)
        storage.endEditing()
    }

    /// Restyles the paragraphs holding `offsets` (old and new caret lines).
    /// `apart`: each line in an edit of its own. TextKit lays out again all
    /// that lies between two lines styled in one, a long note or a whole card.
    func restyleLines(_ storage: NSTextStorage, at offsets: [Int], apart: Bool = false) {
        let text = storage.string as NSString
        guard text.length > 0 else { return }
        if !apart { storage.beginEditing() }
        // A folded section opens and closes whole: the caret going in or out
        // of it restyles every line under its heading or bullet, not just the caret's.
        let foldedSections = folded.isEmpty && !scan(text).hasCallout && !scan(text).hasListItem ? [] : sections(text).filter { $0.isFolded(folded) }
        for offset in Set(offsets) {
            var line = text.paragraphRange(for: NSRange(location: min(max(0, offset), text.length - 1), length: 0))
            for section in foldedSections where section.body.holds(caret: offset, in: text) {
                line = NSUnionRange(line, NSUnionRange(section.line, section.body))
            }
            // A fence reads as one piece: all of it again.
            if let widget = blocks.widgets.first(where: { NSIntersectionRange($0.range, line).length > 0 }) { line = NSUnionRange(line, widget.range) }
            styleApart(storage, line)
        }
        for rows in offsets.compactMap({ settledRows(around: $0, storage) }) { styleApart(storage, rows) }
        if !apart { storage.endEditing() }
    }

    private func styleApart(_ storage: NSTextStorage, _ lines: NSRange) {
        storage.beginEditing()
        style(storage, in: lines)
        storage.endEditing()
    }

    /// The rows on screen of the table at `offset`, when the caret leaving it
    /// lets it scroll sideways, or fit the page again; the others follow.
    private func settledRows(around offset: Int, _ storage: NSTextStorage) -> NSRange? {
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: min(max(0, offset), text.length), length: 0))
        guard Self.tableRow(at: line.location, in: storage) != nil,
              let rows = tables.settle(text, line, on: tablePage(in: storage)) else { return nil }
        return onScreen(rows, around: line, in: text)
    }

    /// Restyles every paragraph that holds a card (a note arrived, a height was measured).
    func restyleBlocks(_ storage: NSTextStorage) {
        var starts: [Int] = []
        storage.enumerateAttribute(.koreBlock, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil { starts.append(range.location) }
        }
        restyleLines(storage, at: starts)
    }

    /// The picture two fingers are resizing, by its embed's start: its width
    /// now, and the size it had, whose pixels it draws with until they let go.
    var stretched: (at: Int, width: CGFloat, from: CGSize)?

    /// Zooms into `range` (nil: back out) and restyles the whole note.
    /// Room under the note's title line for the fields drawn there (type,
    /// tags, properties), as that line's spacing after. An exclusion path did
    /// this before, and made TextKit lay out the whole note again on every
    /// key (80 ms a key on a long note).
    private(set) var titleRoom: CGFloat = 0

    /// The note's icon, drawn at the start of its `#` title line, left of
    /// the title text (Tauri's note-title-icon); nil when the note has none
    /// or its title is not the text's own line.
    private(set) var titleGlyph: String?

    func setTitleGlyph(_ glyph: String?, in storage: NSTextStorage) {
        guard glyph != titleGlyph else { return }
        titleGlyph = glyph
        guard let line = titleLineRange(in: storage.string as NSString) else { return }
        storage.beginEditing()
        style(storage, in: line)
        storage.endEditing()
    }

    /// The title line's chevron, which folds the note's properties: whether
    /// they are folded, nil for a note with none to fold.
    private(set) var titleFold: Bool?

    func setTitleFold(_ folded: Bool?, in storage: NSTextStorage) {
        guard folded != titleFold else { return }
        titleFold = folded
        guard let line = titleLineRange(in: storage.string as NSString) else { return }
        storage.beginEditing()
        style(storage, in: line)
        storage.endEditing()
    }

    func setTitleRoom(_ height: CGFloat, in storage: NSTextStorage) {
        guard height != titleRoom else { return }
        titleRoom = height
        guard let line = titleLineRange(in: storage.string as NSString) else { return }
        storage.beginEditing()
        style(storage, in: line)
        storage.endEditing()
    }

    /// The parts of the note its page does not show: the properties, what a
    /// fold or the zoom put away, the lines that are only tags.
    func unseen(_ text: NSString) -> [NSRange] {
        var parts = folds(text).hidden + membership
        if let frontmatter = blocks.frontmatter { parts.append(frontmatter) }
        if let zoom {
            parts.append(NSRange(location: 0, length: zoom.location))
            parts.append(NSRange(location: NSMaxRange(zoom), length: max(0, text.length - NSMaxRange(zoom))))
        }
        return parts
    }

    /// The line that wears an agent's mark for `line`: its own, and the first
    /// of the callout, the table or the fence it is in, which reads as one piece
    /// (`corner`). A card has only its first. Nil for a line the page does not show.
    func markedLine(for line: NSRange, in text: NSString, unseen: [NSRange]) -> (line: NSRange, corner: NSRange?)? {
        guard !unseen.holds(line.location), !NoteMarks.isCommentLine(text.substring(with: line).trimmingCharacters(in: .newlines)) else { return nil }
        guard let piece = self.piece(at: line, in: text) else { return (line, nil) }
        let corner = text.lineRange(for: NSRange(location: piece.range.location, length: 0))
        return (piece.isCard ? corner : line, corner)
    }

    /// The closed page that stands for the line at `location`, the outermost one.
    func closedPage(over location: Int, in text: NSString) -> HeadingFolds.Section? {
        foldableSections(text).first { $0.isPage && $0.isFolded(folded) && NSLocationInRange(location, $0.whole) }
    }

    /// The card, the callout, the table or the fence `line` is in.
    func piece(at line: NSRange, in text: NSString) -> (range: NSRange, isCard: Bool)? {
        let card = blocks.widgets.first { NSLocationInRange(line.location, $0.range) }?.range ?? closedPage(over: line.location, in: text)?.whole
        if let card { return (card, true) }
        return BlockModel.whole(at: line, in: text, fences: fences(in: text)).map { ($0, false) }
    }

    /// Words still being composed keep their marks: `finishComposing` styles
    /// the text once they are committed.
    private func restyleUnlessComposing(_ storage: NSTextStorage) {
        guard !composing else { needsRestyleAfterComposing = true; return }
        storage.beginEditing()
        restyleAll(storage)
        storage.endEditing()
    }

    /// Attributes laid over the styling, for a version's differences.
    var overlays: [(range: NSRange, attributes: [NSAttributedString.Key: Any])] = []

    /// What lies over a line once its words are styled: what changed in it.
    func wash(_ storage: NSTextStorage, _ text: NSString, _ content: NSRange) {
        for overlay in overlays {
            let part = NSIntersectionRange(overlay.range, content)
            if part.length > 0 { storage.addAttributes(overlay.attributes, range: part) }
        }
    }

    func setZoom(_ range: NSRange?, in storage: NSTextStorage) {
        zoom = range
        storage.beginEditing()
        // Zoom moves the viewport immediately. Collapse or restore every
        // paragraph before the scroll position is resolved.
        pending = []
        style(storage, in: NSRange(location: 0, length: storage.length))
        storage.endEditing()
    }

    /// The note's code fences from the last styling pass, for `BlockModel`
    /// (it skips its own scan with them). Between full passes the ranges only
    /// shift with edits, so an edit across a fence's edge can leave one that
    /// no longer opens on a fence line or runs past the text: then nil, and
    /// `BlockModel` scans `text` itself.
    func fences(in text: NSString) -> [NSRange]? {
        let fresh = blocks.fences.allSatisfy { fence in
            guard fence.location >= 0, fence.length > 0, NSMaxRange(fence) <= text.length else { return false }
            let opener = text.substring(with: text.lineRange(for: NSRange(location: fence.location, length: 0)))
                .trimmingCharacters(in: .whitespaces)
            return opener.hasPrefix("```") || opener.hasPrefix("~~~")
        }
        return fresh ? blocks.fences : nil
    }

    // MARK: Paragraphs

    private func style(_ storage: NSTextStorage, in range: NSRange) {
        let text = storage.string as NSString
        guard text.length > 0, range.length > 0 else { return }
        guard hidesTagMembership else { membership = []; styleRange(storage, in: range); return }
        let previous = membership
        membership = Self.timed("membership") { membershipParagraphs(text) }
        styleRange(storage, in: range)
        // A line that became, or stopped being, a membership line away from
        // the edit restyles too; only those: TextKit invalidates the span
        // between attribute edits, and rewriting an unchanged lead paragraph
        // on an append moves the whole viewport.
        let changed = membership.filter { !previous.contains($0) } + previous.filter { !membership.contains($0) && NSMaxRange($0) <= text.length }
        for extra in changed where NSIntersectionRange(extra, range).length == 0 {
            styleRange(storage, in: text.paragraphRange(for: extra))
        }
    }

    /// The sections that fold on this page. Zoomed into a block, the page is
    /// that block: neither its own fold nor one it lies in hides its lines, as
    /// on the Mac.
    func foldableSections(_ text: NSString) -> [HeadingFolds.Section] {
        guard let zoom else { return sections(text) }
        return sections(text).filter { !NSLocationInRange(zoom.location, $0.whole) }
    }

    /// The folded lines around `place`, out of sight now.
    func fold(hiding place: Int) -> NSRange? { drawnFolds.hidden.first { NSLocationInRange(place, $0) } }

    /// Whether the lines of `section` are out of sight now.
    func isShut(_ section: HeadingFolds.Section) -> Bool { drawnFolds.hidden.contains(section.body) }

    /// The sections folded away: a folded one shows while the caret is in it.
    private func folds(_ text: NSString) -> DrawnFolds {
        let sections = foldableSections(text)
        return DrawnFolds(sections: sections, hidden: sections.filter { $0.isFolded(folded) && $0.body.length > 0 }
            .map(\.body).filter { body in !(caret.map { body.holds(caret: $0, in: text) } ?? false) })
    }

    private func styleRange(_ storage: NSTextStorage, in range: NSRange) {
        let text = storage.string as NSString
        // The text holds still for the pass: lazy list walks are shared.
        walks = LazyWalks()
        defer { walks = nil }
        drawnRows = DrawnRows(in: range, of: storage, text, key: .koreCard) { value in
            (value as? CardPart).flatMap { $0.grid ? .init(scroll: $0.scroll) : nil }
        }
        defer { drawnRows = DrawnRows() }
        Self.timed("base") { storage.setAttributes(baseAttributes, range: range) }
        pending.remove(integersIn: range.location..<NSMaxRange(range))
        Self.timed("styled") { onStyled?(range) }
        drawnFolds = Self.timed("sections") { folds(text) }
        let sections = drawnFolds.sections
        let linesBegan = Self.probe == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        defer { if let probe = Self.probe { probe("lines", Double(DispatchTime.now().uptimeNanoseconds - linesBegan) / 1e6) } }
        let hiddenBodies = drawnFolds.hidden
        // Where the pages open where they are end, a card's room above what follows.
        let pageEnds = Set(sections.lazy.filter { $0.isPage && !hiddenBodies.contains($0.body) }.map { NSMaxRange($0.body) })
        let foldable = Dictionary(sections.map { ($0.line.location, $0) }, uniquingKeysWith: { first, _ in first })
        var location = range.location
        let end = NSMaxRange(range)
        while location < end {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let content = Self.trimmedLine(text, line)
            let active = isActive(content)
            if let zoom, !NSLocationInRange(line.location, zoom) {
                storage.addAttributes(hidden, range: line)
                storage.addAttribute(.paragraphStyle, value: collapsedParagraph, range: line)
            } else if hiddenBodies.contains(where: { NSLocationInRange(line.location, $0) }) {
                collapse(storage, line)
            } else if let tags = membership.first(where: { NSLocationInRange(line.location, $0) }),
                      !(caret.map { $0 >= tags.location && $0 <= NSMaxRange(tags) } ?? false) {
                collapse(storage, line)
            } else if let widget = blocks.widgets.first(where: { NSIntersectionRange($0.range, line).length > 0 }), styleWidget(storage, text, line, widget) {
                // A card stands for this fence.
            } else if let properties = blocks.frontmatter, NSIntersectionRange(properties, line).length > 0 {
                // Kore shows them as fields, never as raw YAML (the Mac, Tauri).
                storage.addAttributes(hidden, range: line)
                storage.addAttribute(.paragraphStyle, value: collapsedParagraph, range: line)
            } else if let fence = blocks.fences.first(where: { NSIntersectionRange($0, line).length > 0 }) {
                storage.addAttributes([.font: Tokens.mono(15), .foregroundColor: Tokens.textSecondary], range: line)
                if let held = columns.line(at: fence.location), held.isHeld {
                    let p = paragraph.mutableCopy() as! NSMutableParagraphStyle
                    p.firstLineHeadIndent = held.start
                    p.headIndent = held.start
                    hideLead(storage, NSRange(location: line.location, length: hiddenLead(of: line, in: text)), p)
                    storage.addAttribute(.paragraphStyle, value: p, range: line)
                }
                colourCode(storage, text, fence: fence, line: line)
            } else if line.location != zoom?.location, PageBlocks.isTitle(line, in: text) {
                let section = foldable[line.location], shut = section.map { hiddenBodies.contains($0.body) } ?? true
                stylePage(storage, text, content, body: section?.body, closed: shut, active: active)
                hideBlockId(storage, text, content, active: active)
                if let section { storage.addAttribute(.koreFold, value: FoldMark(key: section.key, folded: shut), range: line) }
            } else if let card = EditorSyntax.xCard(text, line, walks: walks) {
                styleCardLine(storage, text, content, line, card, active: active)
            } else if var callout = EditorSyntax.callout(text, line) {
                // A foldable callout's chevron, after its title; folded, the
                // title is the callout's last line and closes the card.
                let section = callout.first ? sections.first(where: { $0.line.location == line.location && $0.body.length > 0 }) : nil
                let shut = section.map { hiddenBodies.contains($0.body) } ?? false
                if shut { callout.last = true }
                styleCalloutLine(storage, text, content, line, callout, active: active)
                if let section {
                    storage.addAttribute(.koreFold, value: FoldMark(key: section.key, folded: shut), range: line)
                }
            } else if tables.advance(text, line, active: false, on: tablePage(in: storage)) {
                styleTableLine(storage, text, content, line, tables, active: active)
            } else if BlockGaps.isBlank(text, line) {
                if !active, BlockGaps.isBreak(line, in: text) {
                    storage.addAttribute(.paragraphStyle, value: blankParagraph, range: line)
                } else if let held = columns.line(at: line.location) {
                    // The caret of a paragraph about to be written stands where its words will.
                    let p = listIndent(at: held.start)
                    hideLead(storage, content, p)
                    collapseMarker(storage, content)
                    storage.addAttribute(.paragraphStyle, value: p, range: line)
                }
            } else if !active, content.length > 4, text.character(at: content.location) == 0x25,
                      NoteMarks.isCommentLine(text.substring(with: content)) {
                // A line that is only a `%%comment%%` folds away (Obsidian
                // keeps it out of sight); the caret on it shows it, muted.
                collapse(storage, line)
            } else {
                styleLine(storage, text, content, active: active)
                hideBlockId(storage, text, content, active: active)
                // Every heading or list item with something under it has its
                // fold chevron, as Tauri's iPhone draws a heading's; one with
                // nothing to fold has none. A folded bullet wears Tauri's ring.
                if let section = foldable[line.location],
                   section.body.length > 0 || section.isFolded(folded) {
                    let shut = hiddenBodies.contains(section.body)
                    storage.addAttribute(.koreFold, value: FoldMark(key: section.key, folded: shut), range: line)
                    if shut { (storage.attribute(.koreMarker, at: line.location, effectiveRange: nil) as? ListMarker)?.folded = true }
                } else if let titleFold, titleLineRange(in: text) == line {
                    storage.addAttribute(.koreFold, value: FoldMark(key: HeadingFolds.properties, folded: titleFold), range: line)
                }
            }
            if pageEnds.contains(NSMaxRange(line)) { endPage(storage, line) }
            wash(storage, text, content)
            location = NSMaxRange(line)
        }
    }
}

extension [NSRange] {
    /// Whether one of them holds the character at `location`.
    func holds(_ location: Int) -> Bool { contains { NSLocationInRange(location, $0) } }
}
