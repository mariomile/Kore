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

    private var blocks = Blocks(frontmatter: nil, fences: [], widgets: [])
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

    private var body = Tokens.prose(Tokens.bodySize)

    /// How syntax is put out of sight: TextKit 2 cannot leave a character
    /// without a glyph, so it is a font too small to see.
    private let hidden: [NSAttributedString.Key: Any] = [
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
    private func collapseMarker(_ s: NSMutableAttributedString, _ range: NSRange) {
        hiddenMarker.hide(range, of: s, in: body, hidden: hidden)
    }

    /// Tauri's iPhone prose (index.css): a 1.5 line, 0.4em between blocks,
    /// and list markers in a column one line high.
    private var lineMultiple: CGFloat = 0
    private var blockGap: CGFloat = 0
    /// `1lh`: how far right of its mark an item's words start.
    private var listStep: CGFloat = 0
    private var columnSizes = ListColumns.Sizes(step: 0, digit: 0, tail: 0)
    /// Where the lines of the lists start, as the page draws them.
    private var columns = ListColumns()
    /// How wide each list number is drawn with its space.
    private var numberWidths: [String: CGFloat] = [:]
    private var paragraph = NSParagraphStyle()

    override init() {
        super.init()
        measure()
    }

    /// The height of a line of plain text.
    static var lineHeight: CGFloat { Tokens.lineHeight(Tokens.leadingRelaxed * Tokens.bodySize) }

    /// The body size's own spacing, worked out again when the size moves.
    private func measure() {
        tables = EditorSyntax.TableLayout()
        body = Tokens.prose(Tokens.bodySize)
        letters = Self.letterWidths()
        lineMultiple = Self.lineHeight / body.lineHeight
        blockGap = (0.4 * body.pointSize).rounded()
        listStep = (Tokens.leadingRelaxed * body.pointSize).rounded()
        numberWidths = [:]
        columnSizes = ListColumns.Sizes(step: listStep, digit: numberWidth("0"), tail: numberWidth(".") + Tokens.space2)
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = lineMultiple
        p.paragraphSpacing = blockGap
        paragraph = p
    }

    /// How wide `number` is drawn in the text's own face.
    private func numberWidth(_ number: String) -> CGFloat {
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
    private lazy var collapsedParagraph: NSParagraphStyle = {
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
    private var composedTable: EditorSyntax.TableLayout?
    /// The table rows being styled, as they were before.
    private var drawnRows = DrawnRows()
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
    private var walks: LazyWalks?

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

    private func scan(_ text: NSString) -> NoteScan {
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
        // A zoomed section grows with typing at its very end (its last line may have no newline).
        if let zoomed = zoom {
            // Or at its very start, where TextKit reports a key typed anywhere in its first line.
            let atItsEdge = editedRange.location == zoomed.location || editedRange.location == NSMaxRange(zoomed)
            zoom = atItsEdge ? NSRange(location: zoomed.location, length: max(0, zoomed.length + delta)) : Blocks.moved(zoomed, at: editedRange.location, by: delta)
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
                if card != nil || Self.endsLazy(words) || Self.listItem(words) != nil { break }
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
    private func wash(_ storage: NSTextStorage, _ text: NSString, _ content: NSRange) {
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

    /// Keywords, strings, comments and numbers in a fenced code line, by the
    /// language its opener names (Tauri colours code blocks the same way).
    private func colourCode(_ storage: NSTextStorage, _ text: NSString, fence: NSRange, line: NSRange) {
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        guard line.location != opener.location else { return }
        let content = text.substring(with: line).trimmingCharacters(in: .newlines)
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("```"), !trimmed.hasPrefix("~~~") else { return }
        let language = CodeHighlight.language(ofOpener: text.substring(with: opener))
        for span in CodeHighlight.spans(content, language: language) {
            let color: UIColor
            switch span.kind {
            case .keyword: color = Tokens.accent
            case .string: color = Tokens.success
            case .comment: color = Tokens.textMuted
            case .number: color = Tokens.warning
            }
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: line.location + span.range.location, length: span.range.length))
        }
    }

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

    /// A line of an X post card: no bullet, the byline's links quiet beside
    /// the name, the post's words as plain text (not a quote), all inside
    /// the card's padding.
    private func styleCardLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ card: EditorSyntax.XCard, active: Bool) {
        // The post itself is closed: only the person's own words under it open.
        let active = active && line.location > NSMaxRange(card.post)
        let open = openWords.flatMap { $0.post == card.post.location ? $0 : nil }
        // Under a parent item the card starts where that item's words do.
        let inset = columns.item(at: card.item.location).start
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = inset + Tokens.space4
        p.headIndent = p.firstLineHeadIndent
        p.tailIndent = -Tokens.space4
        p.lineHeightMultiple = 1.15
        p.paragraphSpacing = 2
        if card.first { p.paragraphSpacingBefore = Tokens.space4 + Self.postMargin }
        if card.last { p.paragraphSpacing = Tokens.space4 + Self.postMargin }
        if content.length == 0 {
            p.minimumLineHeight = 8
            p.maximumLineHeight = 8
        }
        s.addAttribute(.koreCard, value: CardPart(first: card.first, last: card.last, inset: inset, marginAbove: Self.postMargin, dimmed: open != nil), range: line)
        if let field = open?.fields.first(where: { NSIntersectionRange($0.range, line).length > 0 }) {
            // Its field lies over the run's first line, as tall as the field;
            // the lines after it fold away.
            let height = line.location == field.range.location ? field.height : 0.01
            p.lineHeightMultiple = 0
            p.minimumLineHeight = height
            p.maximumLineHeight = height
            if !card.last { p.paragraphSpacing = 0 }
            s.addAttributes(hidden, range: line)
            s.addAttribute(.paragraphStyle, value: p, range: line)
            return
        }
        guard content.length > 0 else {
            s.addAttribute(.paragraphStyle, value: p, range: line)
            return
        }
        let lineText = text.substring(with: content)
        // Away from the caret the byline draws as X does: the face, the name
        // over the handle and the day, X's logo on the right.
        if card.first, let byline = XByline(lineText) {
            byline.isEditing = open != nil
            p.minimumLineHeight = XByline.height
            p.maximumLineHeight = XByline.height
            s.addAttribute(.paragraphStyle, value: p, range: line)
            s.addAttributes(hidden, range: content)
            s.addAttribute(.koreByline, value: byline, range: line)
            return
        }
        let heading = styleQuotedHeading(s, lineText, content, p, active: active)
        if heading != nil {
            // Its marker is put away with the quote's.
        } else if styleQuotedBullet(s, lineText, content, line, p, step: 22) {
            // Its marker is put away with the quote's too.
        } else if let m = lineText.range(of: #"^\s*([-*+] |> ?)"#, options: .regularExpression) {
            marker(s, NSRange(location: content.location, length: (String(lineText[m]) as NSString).length), active: active)
        }
        s.addAttribute(.paragraphStyle, value: p, range: line)
        styleInline(s, lineText, content, active: active, inCard: true, linkFont: heading)
        // Links in a post read as links: underlined, as Tauri's card.
        s.enumerateAttribute(.koreURL, in: content) { value, range, _ in
            if value != nil { s.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Tokens.accentMark], range: range) }
        }
        guard card.first else { return }
        // The byline: the name in ink, the handle, day and pill quiet.
        let local = NSRange(location: 0, length: content.length)
        let labels = EditorSyntax.link.matches(in: lineText, range: local).map { $0.range(at: 1) }
            + EditorSyntax.wiki.matches(in: lineText, range: local).map { m in
                m.range(at: 2).location == NSNotFound ? m.range(at: 1) : NSRange(location: m.range(at: 2).location + 1, length: m.range(at: 2).length - 1)
            }
        for label in labels {
            let r = NSRange(location: content.location + label.location, length: label.length)
            // Leave what is hidden (the avatar's embed) hidden.
            guard r.length > 0, (s.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? UIColor) != .clear else { continue }
            s.addAttributes([.foregroundColor: Tokens.textMuted, .font: Tokens.inter(Tokens.bodySize - 2)], range: r)
        }
    }

    // MARK: Callouts and tables

    static let calloutIconSize: CGFloat = 18
    /// Tauri's `0.6em` around a quote or callout (and a callout's padding).
    static var blockMargin: CGFloat { (Tokens.bodySize * 0.6).rounded() }

    /// The room above and below an X post's card, outside it: two posts in
    /// a row stand `space3` apart, as on the Mac (`MacBlock.outer`).
    static let postMargin = Tokens.space3 / 2

    /// The kind's ink.
    static func calloutTone(_ kind: String) -> UIColor {
        switch kind {
        // Tauri's callouts.css: the accent for note, info and todo, the
        // status inks, and a category hue for the rest.
        case "abstract", "tip": Tokens.cyan
        case "success": Tokens.success
        case "question": Tokens.amber
        case "warning": Tokens.warning
        case "failure", "danger", "bug": Tokens.destructive
        case "example": Tokens.purple
        case "quote": Tokens.coolgray
        default: Tokens.accent
        }
    }

    static let calloutIcons = SlashCommand.calloutIcons

    /// A line of an Obsidian callout (`> [!note] Title`): the whole callout
    /// one soft card tinted by its kind (no side bar), the title line led by
    /// the kind's icon in its ink, the body plain text. A callout with no
    /// title shows the kind's name, as Obsidian does.
    private func styleCalloutLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ callout: (block: NSRange, kind: String, first: Bool, last: Bool), active: Bool) {
        let tone = Self.calloutTone(callout.kind)
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = Tokens.space4 + (callout.first ? Self.calloutIconSize + Tokens.space2 : 0)
        p.headIndent = Tokens.space4
        p.tailIndent = -Tokens.space4
        p.lineHeightMultiple = 1.15
        p.paragraphSpacing = 2
        // Tauri's 0.6em padding inside and 0.6em margin outside, 1em
        // (space4) at the sides.
        if callout.first { p.paragraphSpacingBefore = Self.blockMargin * 2 }
        if callout.last { p.paragraphSpacing = Self.blockMargin * 2 }
        let lineText = text.substring(with: content)
        let heading = callout.first ? nil : styleQuotedHeading(s, lineText, content, p, active: active)
        let listed = !callout.first && heading == nil && !active && styleQuotedBullet(s, lineText, content, line, p, step: listStep)
        s.addAttribute(.paragraphStyle, value: p, range: line)
        let local = NSRange(location: 0, length: content.length)
        var label: String?
        if callout.first, let m = EditorSyntax.calloutHead.firstMatch(in: lineText, range: local) {
            let title = m.range(at: 3)
            let syntax = NSRange(location: content.location, length: title.location)
            if title.length > 0 {
                // The title's own ink and face first: what the inline pass
                // hides (a date's link, brackets, stars) has to stay hidden.
                marker(s, syntax, active: active)
                s.addAttributes([.foregroundColor: tone, .font: Tokens.prose(Tokens.bodySize, .semibold)], range: NSRange(location: content.location + title.location, length: title.length))
                styleInline(s, lineText, content, active: active, linkWeight: .semibold)
            } else if active {
                s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: syntax)
            } else {
                // The syntax keeps its room, unseen, so the line keeps its
                // height; the kind's name is drawn over it.
                s.addAttribute(.foregroundColor, value: UIColor.clear, range: syntax)
                label = callout.kind.prefix(1).uppercased() + callout.kind.dropFirst()
            }
        } else {
            if heading == nil, !listed, let m = lineText.range(of: #"^[ \t]*> ?"#, options: .regularExpression) {
                marker(s, NSRange(location: content.location, length: (String(lineText[m]) as NSString).length), active: active)
            }
            styleInline(s, lineText, content, active: active, linkFont: heading)
        }
        let part = CardPart(first: callout.first, last: callout.last, tone: tone, icon: callout.first ? Self.calloutIcons[callout.kind] : nil, label: label, marginAbove: Self.blockMargin)
        s.addAttribute(.koreCard, value: part, range: line)
    }

    /// A row of a GFM table: the table one soft card, its columns lined up
    /// (pipes hidden, each cell padded to its column's width), the header
    /// row semibold, the `|---|` row folded away but while it is written. The
    /// caret's row is drawn as the others are: its Markdown never shows. In a
    /// table wider than the page the words wrap inside their columns; one with
    /// too many columns for that scrolls sideways.
    private func styleTableLine(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ table: EditorSyntax.TableLayout, active: Bool) {
        // Tauri's table: full width, a 1pt grid, each cell padded.
        let pad = Tokens.space3
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = pad
        p.headIndent = pad
        p.tailIndent = -pad
        p.lineHeightMultiple = 1.15
        p.paragraphSpacingBefore = table.above
        p.paragraphSpacing = table.below
        s.addAttribute(.paragraphStyle, value: p, range: line)
        let part = { (columns: [CGFloat]) in
            CardPart(first: table.row == 0, last: table.last, grid: true, columns: columns, scroll: table.scroll)
        }
        s.addAttribute(.koreCard, value: part([]), range: line)
        let lineText = text.substring(with: content)
        let at = { (r: NSRange) in NSRange(location: content.location + r.location, length: r.length) }
        let (cells, pipes) = EditorSyntax.tableCells(lineText)
        if table.row == 1 {
            if active {
                s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: content)
            } else {
                s.addAttributes(hidden, range: line)
                s.addAttribute(.paragraphStyle, value: collapsedParagraph, range: line)
            }
            return
        }
        if table.row == 0 { s.addAttribute(.font, value: Tokens.prose(Tokens.bodySize, .semibold), range: content) }
        styleInline(s, lineText, content, active: false)
        let caret = active ? caret : nil
        if table.wraps { wrapCells(s, text, content, line, table, cells, caret: caret); return }
        s.addAttribute(.koreCard, value: part(table.edges), range: line)
        if let lead = lineText.range(of: #"^[ \t]*"#, options: .regularExpression), !lead.isEmpty {
            s.addAttributes(hidden, range: at(NSRange(lead, in: lineText)))
        }
        for pipe in pipes { s.addAttributes(hidden, range: at(NSRange(location: pipe, length: 1))) }
        let widths = cells.map { cell in
            let whole = at(cell), words = EditorSyntax.words(ofCell: whole, in: text, caret: caret)
            // The cell's own spaces take no room; the padding does it.
            s.addAttributes(hidden, range: NSRange(whole.location..<words.location))
            s.addAttributes(hidden, range: NSRange(NSMaxRange(words)..<NSMaxRange(whole)))
            return s.wordsWidth(words)
        }
        p.firstLineHeadIndent += table.lead(of: widths.first ?? 0, in: 0)
        // With no words in any cell nothing else keeps the row's height.
        if !widths.contains(where: { $0 > 0 }) { p.minimumLineHeight = body.lineHeight * p.lineHeightMultiple }
        // The columns take the whole line, to the point.
        p.tailIndent = 0
        s.addAttribute(.paragraphStyle, value: p, range: line)
        padCells(s, content, table, cells, pipes, widths)
    }

    /// Lines up the columns of a row whose cells fit on their line: the
    /// padding rides on the hidden pipe that closes each cell.
    private func padCells(_ s: NSTextStorage, _ content: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange], _ pipes: [Int], _ widths: [CGFloat]) {
        let hasSpace = { (place: Int) in s.mutableString.character(at: content.location + place) == 32 }
        let isHidden = { (place: Int) in (s.attribute(.font, at: content.location + place, effectiveRange: nil) as? UIFont)?.pointSize ?? 99 <= 1 }
        for (cell, room) in zip(cells, table.rooms(after: widths)) {
            guard var closer = pipes.first(where: { $0 >= NSMaxRange(cell) }) else { continue }
            // TextKit places what is right after a kern halfway through it, the
            // caret past the row's last pipe too: the space before has it then.
            if cell.length > 1, hasSpace(closer - 1), isHidden(closer - 1), closer + 1 >= content.length || !hasSpace(closer + 1) { closer -= 1 }
            s.addAttribute(.kern, value: room, range: NSRange(location: content.location + closer, length: 1))
        }
    }

    /// A row whose words wrap inside their columns: each cell taken as it is
    /// styled, the line itself folded away under the room they need (`TableCells`).
    private func wrapCells(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, _ line: NSRange, _ table: EditorSyntax.TableLayout, _ cells: [NSRange], caret: Int?) {
        wash(s, text, content)
        let images = s.attribute(.koreImages, at: line.location, effectiveRange: nil) as? EmbedImages
        let row = TableCells(cells, of: content, in: s, text, table: table, caret: caret, least: (body.lineHeight * 1.15).rounded(.up), prepare: Self.cellParagraph(in: s, at: line.location))
        for key in [NSAttributedString.Key.koreChips, .koreImages, .backgroundColor, .strikethroughStyle, .underlineStyle] { s.removeAttribute(key, range: line) }
        s.addAttributes(hidden, range: line)
        let p = collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
        p.paragraphSpacingBefore = table.above + row.height
        p.paragraphSpacing = table.below
        // Pictures with no size of their own stand above the row, as on any line.
        if let blocks = images?.blocks, !blocks.isEmpty {
            p.paragraphSpacingBefore += blocks.reduce(Tokens.space1) { $0 + $1.size.height + Tokens.space2 }
            s.addAttribute(.koreImages, value: EmbedImages(blocks, inline: [], indent: Tokens.space3), range: line)
        }
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreCard, value: CardPart(first: table.row == 0, last: table.last, grid: true, columns: table.edges, cells: row, scroll: table.scroll), range: line)
    }

    /// Makes the words of a cell a paragraph of their own, with the chips and
    /// the pictures that the row at `start` of `s` draws among them.
    private static func cellParagraph(in s: NSTextStorage, at start: Int) -> (NSMutableAttributedString, NSRange) -> Void {
        let images = s.attribute(.koreImages, at: start, effectiveRange: nil) as? EmbedImages
        let chips = (s.attribute(.koreChips, at: start, effectiveRange: nil) as? DateChips)?.chips ?? []
        return { shown, range in
            let whole = NSRange(location: 0, length: shown.length)
            let inline = (images?.inline ?? []).filter { NSLocationInRange($0.index, range) }
            let p = NSMutableParagraphStyle()
            p.lineHeightMultiple = 1.15
            p.minimumLineHeight = inline.map(\.size.height).max() ?? 0
            shown.addAttribute(.paragraphStyle, value: p, range: whole)
            for key in [NSAttributedString.Key.koreCard, .koreChips, .koreImages] { shown.removeAttribute(key, range: whole) }
            // What is drawn at a character counts from the paragraph's start.
            let own = chips.filter { NSLocationInRange($0.index, range) }.map { $0.moved(by: -range.location) }
            if !own.isEmpty { shown.addAttribute(.koreChips, value: DateChips(own), range: whole) }
            if !inline.isEmpty { shown.addAttribute(.koreImages, value: EmbedImages([], inline: inline.map { $0.moved(by: -range.location) }, indent: 0), range: whole) }
        }
    }

    /// Words being composed in a table: the text keeps its look until they are
    /// committed. The cells drawn are set again from a copy, and in a row that
    /// fits on its line the next columns stay in their place.
    private func composeCells(_ storage: NSTextStorage, _ text: NSString, _ edited: NSRange) {
        let line = text.lineRange(for: NSRange(location: edited.location, length: 0)), content = Self.trimmedLine(text, line)
        guard content.length > 0, let row = Self.tableRow(at: line.location, in: storage) else { return }
        guard let cells = row.cells else {
            guard !row.columns.isEmpty, let table = composedTable, table.rows.contains(where: { $0.location == line.location }) else { return }
            let widths = EditorSyntax.cellWords(in: content, of: text, caret: NSMaxRange(edited)).map { storage.wordsWidth($0.words) }
            let (cells, pipes) = EditorSyntax.tableCells(text.substring(with: content))
            return padCells(storage, content, table, cells, pipes, widths)
        }
        var face = baseAttributes
        if row.first { face[.font] = Tokens.prose(Tokens.bodySize, .semibold) }
        let words = text.substring(with: content), whole = NSRange(location: 0, length: content.length)
        let copy = NSTextStorage(string: words, attributes: face)
        styleInline(copy, words, whole, active: false)
        // What the keyboard marks the words with.
        storage.enumerateAttributes(in: NSIntersectionRange(edited, content)) { attributes, run, _ in
            let marks = attributes.filter { [.underlineStyle, .underlineColor, .backgroundColor].contains($0.key) }
            copy.addAttributes(marks, range: NSRange(location: run.location - content.location, length: run.length))
        }
        row.cells = cells.with(EditorSyntax.tableCells(words).cells, of: whole, in: copy, words as NSString, caret: NSMaxRange(edited) - content.location,
                               prepare: Self.cellParagraph(in: copy, at: 0))
        // A line more in a cell takes its room from the page at once.
        guard let grown = row.cells?.height, grown != cells.height,
              let p = (storage.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
        p.paragraphSpacingBefore += grown - cells.height
        storage.addAttribute(.paragraphStyle, value: p, range: line)
    }

    /// What a mention's pill adds to its words: the site's icon and the ends.
    private static let mentionRoom = 2 * DateChip.tagPad + DateChip.faviconSize + DateChip.iconGap + 2

    /// A cell's width as it reads, away from the caret: styled in a row of its own.
    private func cellWidth(_ raw: String, header: Bool) -> CGFloat {
        let words = raw.trimmingCharacters(in: .whitespaces), row = "| \(words) |"
        var face = baseAttributes
        if header { face[.font] = Tokens.prose(Tokens.bodySize, .semibold) }
        let s = NSTextStorage(string: row, attributes: face)
        styleInline(s, row, NSRange(location: 0, length: s.length), active: false)
        return ceil(s.wordsWidth(NSRange(location: 2, length: (words as NSString).length)))
    }

    private func isActive(_ line: NSRange) -> Bool {
        guard let caret else { return false }
        return caret >= line.location && caret <= NSMaxRange(line)
    }

    /// A `**bold**` run's face (semibold or heavier).
    static func isHeavy(_ font: UIFont) -> Bool {
        if font.fontDescriptor.symbolicTraits.contains(.traitBold) { return true }
        let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        return ((traits?[.weight] as? CGFloat) ?? 0) >= UIFont.Weight.semibold.rawValue - 0.01
    }

    private static let heading = try! NSRegularExpression(pattern: #"^([ \t]*)(#{1,6})\s+.*$"#)
    private static let task = try! NSRegularExpression(pattern: #"^(\s*)([-*+]) \[([ xX/?>-])\] "#)
    private static let bullet = try! NSRegularExpression(pattern: #"^(\s*)([-*+]) "#)
    private static let ordered = try! NSRegularExpression(pattern: #"^(\s*)(\d+)\. "#)
    // Indented too: Obsidian clippings nest quotes inside list items.
    private static let quote = try! NSRegularExpression(pattern: #"^\s*> ?"#)

    private static let emptyItem = try! NSRegularExpression(pattern: #"^\s*[-*+]$"#)
    private static let itemLine = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])(?:\s|$)"#)

    /// Is `line` right under a line of plain words? A lone `-` there
    /// underlines them in Markdown: it starts no list.
    private static func underWords(_ text: NSString, _ line: NSRange) -> Bool {
        guard line.location > 0 else { return false }
        let above = text.substring(with: text.lineRange(for: NSRange(location: line.location - 1, length: 0)))
        guard !endsLazy(above.trimmingCharacters(in: .newlines)),
              itemLine.firstMatch(in: above, range: NSRange(location: 0, length: (above as NSString).length)) == nil else { return false }
        // Words further in belong to the item above, which the dash comes after.
        let inset = { (l: String) in l.prefix { $0 == " " || $0 == "\t" }.count }
        return inset(above) <= inset(text.substring(with: line))
    }

    /// Anything but blank.
    private static let ink = CharacterSet.whitespacesAndNewlines.inverted

    /// The note's `#` title line: its first line after the frontmatter, when
    /// that line is a level 1 heading (or a bare `#` being typed). Only a line
    /// drawn as a heading: the fields' room is the heading's spacing, and ` # `
    /// is plain text, so fields under it stood over the note's words.
    func titleLineRange(in text: NSString) -> NSRange? {
        let start = blocks.frontmatter.map { NSMaxRange($0) } ?? 0
        guard start <= text.length else { return nil }
        let first = text.rangeOfCharacter(from: Self.ink, options: [], range: NSRange(location: start, length: text.length - start))
        guard first.location != NSNotFound else { return nil }
        let line = text.lineRange(for: NSRange(location: first.location, length: 0))
        let content = text.substring(with: line)
        return content.hasPrefix("# ") || content.trimmingCharacters(in: .newlines) == "#" ? line : nil
    }

    /// Is `line` the note's first line after its frontmatter?
    private func isTitleLine(_ text: NSString, _ line: NSRange) -> Bool {
        let start = blocks.frontmatter.map { NSMaxRange($0) } ?? 0
        guard line.location >= start else { return false }
        // Only blank text above it: the first character that is not one
        // decides, without copying everything above each heading (an H1
        // deep in a 300 KB note copied the whole note above it).
        let found = text.rangeOfCharacter(from: Self.ink, options: [], range: NSRange(location: start, length: line.location - start))
        return found.location == NSNotFound
    }

    /// Tauri's section steps: H2 text-lg (18), H3 text-base (16), weight 650.
    private static func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: Tokens.subjectSize
        case 2: 18 + Tokens.bodySize - 17
        case 3: 16 + Tokens.bodySize - 17
        default: Tokens.bodySize
        }
    }

    /// Tauri's heading: `1.25em 0 0.4em` around it on its paragraph, and the
    /// face of its words.
    private static func styleHeading(_ p: NSMutableParagraphStyle, _ level: Int, size: CGFloat) -> (font: UIFont, attributes: [NSAttributedString.Key: Any]) {
        let font = Tokens.prose(size, .semibold)
        p.paragraphSpacingBefore = (1.25 * size).rounded()
        p.paragraphSpacing = (0.4 * size).rounded()
        p.minimumLineHeight = 0
        p.lineHeightMultiple = (level == 1 ? 1.2 : 1.25) * size / font.lineHeight
        return (font, [.font: font, .kern: (level == 1 ? -0.02 : Tokens.trackingSnug) * size])
    }

    private static let quotedHeading = try! NSRegularExpression(pattern: #"^\s*> ?(#{1,6})\s+"#)

    /// A heading inside a quote, a callout or a saved post (`> ### Words`):
    /// its face and room, as outside one, and its marker put away with the
    /// quote's. The face, nil when the line is not one.
    private func styleQuotedHeading(_ s: NSTextStorage, _ lineText: String, _ content: NSRange, _ p: NSMutableParagraphStyle, active: Bool) -> UIFont? {
        guard let m = Self.quotedHeading.firstMatch(in: lineText, range: NSRange(location: 0, length: content.length)) else { return nil }
        let size = Self.headingSize(m.range(at: 1).length)
        let font = Tokens.prose(size, .semibold)
        p.paragraphSpacingBefore += size.rounded()
        p.paragraphSpacing += (0.4 * size).rounded()
        s.addAttributes([.font: font, .foregroundColor: Tokens.text, .kern: Tokens.trackingSnug * size], range: content)
        marker(s, NSRange(location: content.location, length: m.range.length), active: active)
        return font
    }

    private static let quotedBullet = try! NSRegularExpression(pattern: #"^\s*> ?([ \t]*)[-*+] (?!\[.\] )"#)

    /// A list item inside a callout or a saved post (`> - Words`): a real
    /// bullet, its lines hanging under it, `step` in for each level. Whether
    /// the line is one.
    private func styleQuotedBullet(_ s: NSTextStorage, _ lineText: String, _ content: NSRange, _ line: NSRange, _ p: NSMutableParagraphStyle, step: CGFloat) -> Bool {
        guard let m = Self.quotedBullet.firstMatch(in: lineText, range: NSRange(location: 0, length: content.length)) else { return false }
        p.firstLineHeadIndent += CGFloat(ListColumns.depth(m.range(at: 1), in: lineText as NSString) + 1) * step
        p.headIndent = p.firstLineHeadIndent
        s.addAttributes(hidden, range: NSRange(location: content.location, length: m.range.length))
        s.addAttribute(.koreMarker, value: ListMarker(kind: .bullet, room: step), range: line)
        return true
    }

    private func styleLine(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, active: Bool) {
        let lineText = text.substring(with: line)
        let local = NSRange(location: 0, length: line.length)
        let at = { (r: NSRange) in NSRange(location: line.location + r.location, length: r.length) }

        // A footnote's definition, `[^1]: words`: its number small, its words
        // a size down and quieter, so the notes read as a list at the foot.
        if let note = NoteMarks.definition(lineText) {
            let small = Tokens.prose(Self.footnoteSize)
            s.addAttributes([.font: small, .foregroundColor: Tokens.textSecondary], range: line)
            marker(s, at(NSRange(location: 0, length: note.label.location)), active: active)
            marker(s, at(NSRange(location: NSMaxRange(note.label), length: note.words - NSMaxRange(note.label))), active: active)
            if !active {
                footnoteNumber(s, at(note.label))
                // A breath between the number and its words.
                s.addAttribute(.kern, value: Tokens.space1, range: at(NSRange(location: NSMaxRange(note.label) - 1, length: 1)))
            }
            styleInline(s, lineText, line, active: active)
            return
        }

        let place = columns.line(at: line.location)

        // At the margin, or in the text of an item; set in under none, it is words.
        if let m = Self.heading.firstMatch(in: lineText, range: local), m.range(at: 1).length == 0 || place?.isHeld == true {
            let level = m.range(at: 2).length, lead = m.range(at: 1).length
            let title = isTitleLine(text, line)
            let size = level == 1 && demotesTitleLine && title ? 24 + Tokens.bodySize - 17 : Self.headingSize(level)
            let p = NSMutableParagraphStyle()
            var face = Self.styleHeading(p, level, size: size)
            p.firstLineHeadIndent = place?.start ?? 0
            p.headIndent = p.firstLineHeadIndent
            // None above a heading that opens the note (after its frontmatter,
            // when it has one), less above one that opens an item.
            if title { p.paragraphSpacingBefore = 0 } else if place?.isFirst == true { p.paragraphSpacingBefore = Self.blockMargin }
            if title, level == 1, titleRoom > 0 { p.paragraphSpacing = titleRoom }
            var icon: TitleIcon?
            if title, level == 1, let titleGlyph {
                icon = TitleIcon(glyph: titleGlyph, size: size)
                p.firstLineHeadIndent = icon!.room
            }
            if let icon { s.addAttribute(.koreTitleIcon, value: icon, range: line) }
            face.attributes[.paragraphStyle] = p
            s.addAttributes(face.attributes, range: line)
            hideLead(s, NSRange(location: line.location, length: lead), p)
            marker(s, NSRange(location: line.location + lead, length: level + 1), active: active)
            styleInline(s, lineText, line, active: active, linkFont: face.font)
            return
        }

        // Where the item on this line starts, and its words.
        var column: (start: CGFloat, words: CGFloat) { columns.item(at: line.location) }

        // Before the lists: `* * *` and `- - -` are dividers too. The line
        // keeps its room, so nothing moves as the caret comes and goes.
        if EditorSyntax.isRule(lineText) {
            s.addAttribute(.foregroundColor, value: active ? Tokens.textMuted : UIColor.clear, range: line)
            if !active { s.addAttribute(.koreRule, value: true, range: line) }
            return
        }

        if let m = Self.task.firstMatch(in: lineText, range: local) {
            let state = NoteMarks.TaskState(mark: (lineText as NSString).substring(with: m.range(at: 3))) ?? .todo
            let rest = NSRange(location: line.location + m.range.length, length: line.length - m.range.length)
            // The marker stays drawn on the caret's line too: the text never jumps.
            let heading = styleMark(s, text, line, m, .task(state), active: active)
            styleInline(s, lineText, line, active: active, linkFont: heading)
            if state.isClosed {
                // After the inline pass, so a link in a done task reads done
                // too. Its strike is drawn by `MarkerFragment`, which can sweep it.
                s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: rest)
            }
            // A dropped task is struck through, as Obsidian draws `[-]`.
            if state == .cancelled { s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: rest) }
            return
        }

        // An item left empty is saved as its marker alone (`-`): a bullet too,
        // but for the dash being typed, or one under a line of words.
        let empty = !active && Self.emptyItem.firstMatch(in: lineText, range: local) != nil && !Self.underWords(text, line)
        if let m = Self.bullet.firstMatch(in: empty ? lineText + " " : lineText, range: NSRange(location: 0, length: line.length + (empty ? 1 : 0))) {
            if empty {
                let p = listIndent(at: column.words)
                hideLead(s, line, p)
                s.addAttribute(.paragraphStyle, value: p, range: line)
                s.addAttribute(.koreMarker, value: ListMarker(kind: .bullet, room: listStep), range: line)
                return
            }
            // The marker stays drawn on the caret's line too: the text never jumps.
            let heading = styleMark(s, text, line, m, .bullet, active: active)
            styleInline(s, lineText, line, active: active, linkFont: heading)
            // A bullet that is nothing but a web link draws as its card too,
            // inset with the list; its dot stays, beside the card's top (Tauri).
            let rest = (lineText as NSString).substring(from: m.range.length)
            styleLinkCard(s, rest, line, active: active, indent: column.words)
            return
        }

        if let m = Self.ordered.firstMatch(in: lineText, range: local) {
            let lead = m.range(at: 1)
            // Tauri's numbers are the item's own text: body size and ink.
            s.addAttributes([.foregroundColor: Tokens.text, .font: body], range: at(m.range))
            // Nesting shows as indent, never as the raw tab or spaces.
            let p = listIndent(at: column.words, gap: !Self.continues(text, line, walks: walks))
            p.firstLineHeadIndent = column.start
            let heading = styleItemHeading(s, text, line, p, active: active)
            hideLead(s, at(lead), p)
            s.addAttribute(.paragraphStyle, value: p, range: line)
            styleInline(s, lineText, line, active: active, linkFont: heading)
            // All the room up to the words goes before its space: a caret
            // stands halfway through what follows a character.
            let number = (lineText as NSString).substring(with: Self.afterIndent(m))
            s.addAttribute(.kern, value: Tokens.trackingSnug * Tokens.bodySize + max(0, column.words - column.start - numberWidth(number)),
                           range: NSRange(location: line.location + m.range.length - 2, length: 1))
            return
        }

        if let m = Self.quote.firstMatch(in: lineText, range: local) {
            // A quote: muted prose 1em in, 0.6em above and below the whole
            // quote. Nothing is drawn beside it, as on the Mac.
            let isQuote = { (r: NSRange) in Self.quote.firstMatch(in: text.substring(with: r), range: NSRange(location: 0, length: r.length)) != nil }
            let first = line.location == 0 || !isQuote(text.paragraphRange(for: NSRange(location: line.location - 1, length: 0)))
            let end = NSMaxRange(text.paragraphRange(for: line))
            let last = end >= text.length || !isQuote(text.paragraphRange(for: NSRange(location: end, length: 0)))
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = column.start + Tokens.space4
            p.headIndent = p.firstLineHeadIndent
            p.lineHeightMultiple = lineMultiple
            if first { p.paragraphSpacingBefore = Self.blockMargin }
            p.paragraphSpacing = last ? Self.blockMargin : 0
            s.addAttributes([.foregroundColor: Tokens.textSecondary, .font: body], range: line)
            let heading = styleQuotedHeading(s, lineText, line, p, active: active)
            s.addAttribute(.paragraphStyle, value: p, range: line)
            if heading == nil { marker(s, at(m.range), active: active) }
            hideLead(s, NSRange(location: line.location, length: hiddenLead(of: line, in: text)), p)
            styleInline(s, lineText, line, active: active, linkFont: heading)
            return
        }

        if styleEmbedLine(s, lineText, line, active: active) { return }
        let indent = textIndent(of: line, in: text, walks: walks)
        if indent > 0 {
            let p = listIndent(at: indent, gap: !Self.continues(text, line, walks: walks))
            hideLead(s, NSRange(location: line.location, length: hiddenLead(of: line, in: text)), p)
            s.addAttribute(.paragraphStyle, value: p, range: line)
        }
        styleInline(s, lineText, line, active: active)
        styleLinkCard(s, lineText, line, active: active, indent: indent)
    }

    /// Where a line without a mark starts. An item's own words, set in under
    /// it, or written right under it with no blank line between (CommonMark's
    /// lazy continuation), are at the item's text column.
    private func textIndent(of line: NSRange, in text: NSString, walks: LazyWalks?) -> CGFloat {
        if let held = columns.line(at: line.location), held.isHeld { return held.start }
        guard scan(text).hasListItem, let item = Self.lazyItem(text, line, walks: walks) else { return 0 }
        return columns.item(at: item).words
    }

    /// A line led by a drawn mark, a dot or a box. The mark stays drawn on
    /// the caret's line too: the text never jumps. The face of its title, when
    /// its words are one.
    private func styleMark(_ storage: NSTextStorage, _ text: NSString, _ line: NSRange, _ found: NSTextCheckingResult, _ kind: ListMarker.Kind, active: Bool) -> UIFont? {
        let style = listIndent(at: columns.item(at: line.location).words, gap: !Self.continues(text, line, walks: walks)), lead = found.range(at: 1).length
        let heading = styleItemHeading(storage, text, line, style, active: active)
        hideLead(storage, NSRange(location: line.location, length: lead), style)
        collapseMarker(storage, NSRange(location: line.location + lead, length: found.range.length - lead))
        storage.addAttribute(.paragraphStyle, value: style, range: line)
        storage.addAttribute(.koreMarker, value: ListMarker(kind: kind, room: listStep, font: heading ?? body), range: line)
        return heading
    }

    /// A title that is an item's own words (`- ## Words`): the look of one at
    /// the margin, beside the item's mark. Its face, nil when they are none.
    private func styleItemHeading(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ p: NSMutableParagraphStyle, active: Bool) -> UIFont? {
        guard let marks = NoteLine.heading(on: line, in: text) else { return nil }
        let level = marks.length - 1, face = Self.styleHeading(p, level, size: Self.headingSize(level))
        if columns.line(at: line.location)?.isFirst == true || isTitleLine(text, line) { p.paragraphSpacingBefore = 0 }
        s.addAttributes(face.attributes, range: NSRange(location: marks.location, length: NSMaxRange(line) - marks.location))
        marker(s, marks, active: active)
        return face.font
    }

    /// A page's title in the note (`PageRow`): the line's own words, its mark
    /// put away for the page's icon. The one being read full size is an
    /// ordinary item, with its lines under it.
    private func stylePage(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, body: NSRange?, closed: Bool, active: Bool) {
        let lineText = text.substring(with: line), at = columns.item(at: line.location), font = PageRow.titleFont
        let row = PageRow(lineText, preview: body.map { PageBlocks.preview(of: $0, in: text) } ?? "", closed: closed, isEditing: active, start: at.start, words: at.words, width: contentWidth)
        let style = listIndent(at: at.words)
        row.space(style)
        s.addAttribute(.font, value: font, range: line)
        if let found = Self.pageMark.firstMatch(in: lineText, range: NSRange(location: 0, length: line.length)) {
            let lead = found.range(at: 1).length
            hideLead(s, NSRange(location: line.location, length: lead), style)
            collapseMarker(s, NSRange(location: line.location + lead, length: found.range.length - lead))
        }
        s.addAttributes([.paragraphStyle: style, .korePage: row], range: line)
        styleInline(s, lineText, line, active: active, linkFont: font)
    }
    private static let pageMark = try! NSRegularExpression(pattern: #"^(\s*)(?:[-*+]|\d+\.) (?:\#(TaskMarks.box) )?(?:#{1,6} )?"#)

    /// The last line of a page that is open where it is.
    private func endPage(_ s: NSTextStorage, _ line: NSRange) {
        guard let style = s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle, style !== collapsedParagraph,
              style.paragraphSpacing < PageRow.foot, let ended = style.mutableCopy() as? NSMutableParagraphStyle else { return }
        ended.paragraphSpacing = PageRow.foot
        s.addAttribute(.paragraphStyle, value: ended, range: line)
    }

    /// Where the item starts whose lazy continuation `line` is: the item just
    /// above it, through any continuation lines between. Nil when the line
    /// is blank or the paragraph above is not a list item. A paragraph more
    /// than 30 lines below its item is prose, not the item's tail.
    static func lazyItem(_ text: NSString, _ line: NSRange, walks: LazyWalks? = nil) -> Int? {
        guard line.location > 0, !endsLazy(text.substring(with: line).trimmingCharacters(in: .newlines)),
              let item = itemAbove(text, start: text.paragraphRange(for: line).location, walks: walks),
              item.steps <= 30 else { return nil }
        return item.location
    }

    /// The list item a walk up from the paragraph at `start` reaches before a
    /// line no list runs through: where it starts, and how many paragraphs up it is
    /// (1 for the paragraph right above). With `walks`, what one walk learnt
    /// serves the next line's, so a styling pass walks each line once.
    private static func itemAbove(_ text: NSString, start: Int, walks: LazyWalks?) -> LazyWalks.Item? {
        var walked: [Int] = [] // paragraph starts, nearest first
        var cursor = start
        var found: LazyWalks.Item?
        var settled = true // false: stopped at the cap, not at an answer
        while true {
            guard cursor > 0 else { break }
            guard walked.count < 30 else { settled = false; break }
            let above = text.paragraphRange(for: NSRange(location: cursor - 1, length: 0))
            if let walks, let known = walks.found[above.location] {
                found = known.map { LazyWalks.Item(location: $0.location, steps: $0.steps + walked.count) }
                break
            }
            walked.append(above.location)
            let aboveText = text.substring(with: above).trimmingCharacters(in: .newlines)
            if endsLazy(aboveText) { break }
            if listItem(aboveText) != nil {
                // A title ends with its line: what is right under it is a paragraph.
                if NoteLine.heading(on: above, in: text) == nil { found = LazyWalks.Item(location: above.location, steps: walked.count) }
                break
            }
            cursor = above.location
        }
        if let walks, settled {
            // Each paragraph walked through finds the same item, nearer.
            for (i, location) in walked.enumerated() {
                walks.found[location] = .some(found.map { LazyWalks.Item(location: $0.location, steps: $0.steps - i) })
            }
        }
        return found
    }

    /// A line no list item runs on through: blank, a heading, a quote, a
    /// fence, a rule or frontmatter's end, a table row, an embed.
    private static func endsLazy(_ lineText: String) -> Bool {
        let t = lineText.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || EditorSyntax.isRule(t) || ["#", ">", "```", "|", "!["].contains { t.hasPrefix($0) }
    }

    /// A list match's marker without its leading indent (group 1).
    private static func afterIndent(_ m: NSTextCheckingResult) -> NSRange {
        NSRange(location: NSMaxRange(m.range(at: 1)), length: m.range.length - m.range(at: 1).length)
    }

    /// The list item a line opens (a task, a bullet or a number), nil when none.
    private static func listItem(_ lineText: String) -> NSTextCheckingResult? {
        let local = NSRange(location: 0, length: (lineText as NSString).length)
        return task.firstMatch(in: lineText, range: local) ?? bullet.firstMatch(in: lineText, range: local) ?? ordered.firstMatch(in: lineText, range: local)
    }

    /// Whether the paragraph under `line` is a lazy continuation of it.
    static func continues(_ text: NSString, _ line: NSRange, walks: LazyWalks? = nil) -> Bool {
        let next = NSMaxRange(text.paragraphRange(for: line))
        guard next < text.length else { return false }
        let below = text.paragraphRange(for: NSRange(location: next, length: 0))
        let belowText = text.substring(with: below).trimmingCharacters(in: .newlines)
        if endsLazy(belowText) || listItem(belowText) != nil { return false }
        if emptyItem.firstMatch(in: belowText, range: NSRange(location: 0, length: (belowText as NSString).length)) != nil, !underWords(text, below) { return false }
        return lazyItem(text, below, walks: walks) != nil
    }

    /// A paragraph that is nothing but a web link draws as a card for that
    /// page or post above its line (Tauri's link-card-plugin); the link
    /// itself shows only on the caret's line.
    @discardableResult
    private func styleLinkCard(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool, indent: CGFloat = 0) -> Bool {
        // A bare URL is its card; `![](url)` of a video or a post is the real thing.
        let found: (url: String, layout: EmbedSyntax.Layout)
        if let url = EditorSyntax.cardURL(lineText) {
            found = (url, .card)
        } else if let preview = LinkLooks.preview(lineText) {
            if preview.comment != NSNotFound { LinkPreviews.shared.seed(preview.url, snapshot: lineText) }
            found = (preview.url, .large)
        } else {
            return false
        }
        guard previewsAllowed, let preview = LinkPreviews.shared.preview(found.url) else { return false }
        let moments = preview.kind == .video && found.layout == .large
            ? LinkIDs.youtube(found.url).map { LinkLooks.moments(in: s.string, id: $0) } ?? [] : []
        // The fragment already starts at a list's indent: the card is drawn
        // from there, as wide as the room left.
        // A post preview draws its saved snapshot (the date, every photo, the quoted post).
        let post = preview.kind == .post && found.layout == .large ? PostSnapshot.of(line: lineText, url: found.url) : nil
        let card = LinkCard(url: found.url, preview: preview, width: contentWidth - indent, indent: 0, layout: found.layout, moments: moments, post: post)
        if !active { s.addAttributes(hidden, range: line) }
        // Tauri's saved snapshot stays out of the way while the line is edited.
        if active, case let lineString = (s.string as NSString).substring(with: line) as NSString, case let open = lineString.range(of: "<!--"), open.location != NSNotFound {
            s.addAttributes([.font: Tokens.inter(9), .foregroundColor: Tokens.textMuted], range: NSRange(location: line.location + open.location, length: lineString.length - open.location))
        }
        let current = s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle ?? paragraph
        // Off the caret's line a list item's own line folds away under its
        // card (its minimum height would leave a blank line).
        let base: NSParagraphStyle = {
            guard !active, indent > 0 else { return current }
            let folded = collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
            folded.firstLineHeadIndent = current.firstLineHeadIndent
            folded.headIndent = current.headIndent
            folded.paragraphSpacing = current.paragraphSpacing
            return folded
        }()
        let p = base.mutableCopy() as! NSMutableParagraphStyle
        p.paragraphSpacingBefore += card.size.height + Tokens.space1 + Tokens.space2
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreLinkCard, value: card, range: line)
        return true
    }

    /// The line under a link's words (`Tokens.linkUnderline`).
    private func underline(_ s: NSTextStorage, _ range: NSRange) {
        s.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Tokens.linkUnderline], range: range)
    }

    /// Syntax on the caret's line is muted; elsewhere it takes no space.
    private func marker(_ s: NSTextStorage, _ range: NSRange, active: Bool) {
        guard range.length > 0 else { return }
        if active {
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: range)
        } else {
            s.addAttributes(hidden, range: range)
        }
    }

    /// A line of a list whose words start at `x`.
    private func listIndent(at x: CGFloat, gap: Bool = true) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.firstLineHeadIndent = x
        p.headIndent = x
        p.lineHeightMultiple = lineMultiple
        // An empty item ("- " just after Return) holds only its hidden
        // marker: without this its line collapsed to nothing, under the
        // footer, with a dot for a caret.
        p.minimumLineHeight = (body.lineHeight * p.lineHeightMultiple).rounded(.up)
        p.paragraphSpacing = gap ? blockGap : 0
        return p
    }

    /// The whitespace a line starts with to say which item it is in, out of
    /// sight. `p` is the line's own style, its indent set.
    private func hideLead(_ storage: NSMutableAttributedString, _ range: NSRange, _ style: NSMutableParagraphStyle) {
        guard range.length > 0 else { return }
        storage.addAttributes(hidden, range: range)
        style.closeTabs(in: (storage.string as NSString).substring(with: range))
    }

    // MARK: Inline

    private static let tag = try! NSRegularExpression(pattern: #"(?<![\w#/])#[\p{L}\p{N}_/-]+"#)

    /// A link in body text reads medium (`linkWeight`), a named web link as a
    /// mention's pill; in a heading (`linkFont`) both keep the heading's size
    /// and weight (Tauri's `## [[Links]]` reads bold), with no pill.
    private func styleInline(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool, inCard: Bool = false, linkFont headingFont: UIFont? = nil, linkWeight: Tokens.Weight = .medium) {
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
        if lineText.contains("*") || lineText.contains("_") {
            // Code, comments and addresses are one blank to them: a star inside is never a mark.
            var blanks = (codes + urls + plains).map(\.range) + comments
            blanks += links.map { $0.range(at: 2) }
            blanks += wikis.map { $0.range(at: 1) }
            let words = blanks.reduce(lineText) { text, blank in
                (text as NSString).replacingCharacters(in: blank, with: String(repeating: "\u{FFFC}", count: blank.length))
            }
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
        for m in lineText.contains("~~") ? EditorSyntax.strike.matches(in: lineText, range: local) : [] {
            s.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: at(m.range))
            ends(m.range, 2).forEach { marker(s, at($0), active: active) }
        }
        // `==words==`: a highlighter pen in the accent's tone (Meowdown's highlight mark).
        if lineText.contains("==") {
            for m in EditorSyntax.highlight.matches(in: lineText, range: local) {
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
                let chip = DateChip(label: label, index: m.range.location)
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
    private static func comments(_ lineText: String) -> [NSRange] {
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

    private static var footnoteFont: UIFont { Tokens.prose(Tokens.bodySize * 0.7, .semibold) }

    /// A footnote's number: small, raised, in the accent.
    private func footnoteNumber(_ s: NSTextStorage, _ r: NSRange) {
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
            let made = DateChip(label: label, index: range.location, icon: icon, tone: tone)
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
        let alone = rest.replacingOccurrences(of: #"^[\s>]*([-*+] (\#(TaskMarks.box) )?|\d+\. )?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).isEmpty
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
                    inline.append(InlineImage(source: embed.source, size: size, index: m.range.location, round: round))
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

    // MARK: Cards

    /// Room above the paragraph for the card, and the card on the paragraph
    /// (the fragment draws it there).
    private func attach(_ block: EmbedBlock, _ s: NSTextStorage, _ line: NSRange, collapsed: Bool) {
        let base = collapsed ? collapsedParagraph : ((s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle) ?? paragraph)
        let p = base.mutableCopy() as! NSMutableParagraphStyle
        p.paragraphSpacingBefore += block.size.height + Tokens.space1 + Tokens.space2
        s.addAttribute(.paragraphStyle, value: p, range: line)
        s.addAttribute(.koreBlock, value: block, range: line)
    }

    private func collapse(_ s: NSTextStorage, _ line: NSRange) {
        s.addAttributes(hidden, range: line)
        s.addAttribute(.paragraphStyle, value: collapsedParagraph, range: line)
    }

    /// Fences with the same text are cards of their own: "" for the first,
    /// then "#1", "#2" (the Mac's `twin(of:in:)`).
    private func twinSuffix(_ widget: Widget, in text: NSString) -> String {
        // The note's last fence may end without its newline.
        let above = blocks.widgets.filter { $0.range.location < widget.range.location && abs($0.range.length - widget.range.length) <= 2 }
        guard !above.isEmpty else { return "" }
        func typed(_ range: NSRange) -> String { text.substring(with: range).trimmingCharacters(in: .newlines) }
        let own = typed(widget.range)
        let count = above.filter { typed($0.range) == own }.count
        return count == 0 ? "" : "#\(count)"
    }

    /// A line of a fence that stands as a card: the card on its first line,
    /// every line folded away until the caret goes in. False when the lines
    /// read as ordinary text.
    private func styleWidget(_ s: NSTextStorage, _ text: NSString, _ line: NSRange, _ widget: Widget) -> Bool {
        let caretInside = caret.map { widget.range.holds(caret: $0, in: text) } ?? false
        let first = line.location == widget.range.location
        lazy var twin = twinSuffix(widget, in: text)
        var block: EmbedBlock?
        var linkCard: LinkCard?
        switch widget.kind {
        case .mermaid(let source):
            let key = "m:\(source.hashValue)" + twin
            if first { block = EmbedBlock(.web(WebSpec(key: key, source: .mermaid(source), height: embeds.height(key) ?? 200)), width: contentWidth) }
        case .math(let source):
            // Only its source while it is written: a web view a key would follow.
            if caretInside { return false }
            let key = "x:\(source.hashValue)" + twin
            if first { block = EmbedBlock(.web(WebSpec(key: key, source: .math(source), height: embeds.height(key) ?? 80)), width: contentWidth) }
        case .collection(let fence):
            let key = "c:\(fence.body.hashValue)" + twin
            if first { block = EmbedBlock(.web(WebSpec(key: key, source: .collection(fence), height: embeds.height(key) ?? 240)), width: contentWidth) }
        case .embed where !previewsAllowed:
            // A private note sends nothing out (embedded-media.tsx): a lock row.
            if first { block = EmbedBlock(.placeholder(icon: "Lock", title: "Private note", caption: "Remote embeds are disabled for private notes.", tap: nil), width: contentWidth) }
        case .embed(.url(let url, let layout)):
            // The page's card; until its preview arrives (or when it never
            // does) a compact row naming the address, as Tauri's.
            if first {
                if let preview = LinkPreviews.shared.preview(url) {
                    linkCard = LinkCard(url: url, preview: preview, width: contentWidth, indent: 0, layout: layout)
                } else {
                    block = EmbedBlock(.placeholder(icon: "Globe", title: LinkLooks.readable(url), caption: "Link", tap: .web(url)), width: contentWidth)
                }
            }
        case .embed(.html(let html)):
            let key = "h:\(html.hashValue)" + twin
            if first {
                let row = EmbedBlock(.placeholder(icon: "Layers", title: "HTML embed", caption: "Runs in a sandboxed frame. Nothing loads until you show it.", tap: .show(key)), width: contentWidth)
                // Shown, the row stays until its page is measured.
                let height = embeds.height(key)
                block = embeds.isShown(key)
                    ? EmbedBlock(.web(WebSpec(key: key, source: .html(html), height: height ?? row.size.height)), width: contentWidth, waiting: height == nil ? row : nil)
                    : row
            }
        }
        if caretInside {
            s.addAttributes([.font: Tokens.mono(15), .foregroundColor: Tokens.textSecondary], range: line)
        } else {
            collapse(s, line)
        }
        if let block { attach(block, s, line, collapsed: !caretInside) }
        if let linkCard {
            let base = caretInside ? ((s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle) ?? paragraph) : collapsedParagraph
            let p = base.mutableCopy() as! NSMutableParagraphStyle
            p.paragraphSpacingBefore += linkCard.size.height + Tokens.space1 + Tokens.space2
            s.addAttribute(.paragraphStyle, value: p, range: line)
            s.addAttribute(.koreLinkCard, value: linkCard, range: line)
        }
        return true
    }

    /// A paragraph that is one embedded note, one attached file or one
    /// pasted iframe draws as that card; its syntax shows only on the
    /// caret's line.
    private func styleEmbedLine(_ s: NSTextStorage, _ lineText: String, _ line: NSRange, active: Bool) -> Bool {
        guard lineText.contains("![") || lineText.contains("<iframe") else { return false }
        let block: EmbedBlock
        if let base = EmbedSyntax.baseEmbed(lineText) {
            let key = "b:\(base.target)#\(base.view ?? "")"
            block = EmbedBlock(.web(WebSpec(key: key, source: .base(base.target, view: base.view), height: embeds.height(key) ?? 200)), width: contentWidth)
        } else if let embed = EmbedSyntax.noteEmbed(lineText) {
            block = EmbedBlock(.note(embeds.note(embed), target: embed.target, heading: embed.heading), width: contentWidth)
        } else if let embed = EmbedSyntax.fileEmbed(lineText) {
            let file = embed.path, name = embed.name
            switch VaultMedia.kind(file) {
            case .video?, .audio?:
                let video = VaultMedia.kind(file) == .video
                let key = "m:\(file)"
                if let url = images?.fileURL(file) {
                    let height = video ? (embeds.height(key) ?? (contentWidth * 9 / 16).rounded()) : MediaCard.audioHeight
                    block = EmbedBlock(.web(WebSpec(key: key, source: .media(url, video: video, title: name), height: height)), width: contentWidth)
                } else {
                    block = EmbedBlock(.file(name), width: contentWidth)
                }
            case .pdf?:
                block = EmbedBlock(.pdf(title: VaultMedia.pdfName(name), file: file, stage: images?.pdfUndrawable(file) != true), width: contentWidth)
            case nil:
                block = EmbedBlock(.file(name), width: contentWidth)
            }
        } else if let frame = EmbedSyntax.iframe(lineText) {
            let key = "i:\(frame.url)"
            if embeds.isShown(key) {
                block = EmbedBlock(.web(WebSpec(key: key, source: .page(frame), height: frame.height(in: contentWidth))), width: contentWidth)
            } else {
                block = EmbedBlock(.placeholder(icon: "Globe", title: frame.name, caption: "Embedded page. Nothing loads until you open it.", tap: .show(key)), width: contentWidth)
            }
        } else {
            return false
        }
        if active {
            s.addAttributes([.foregroundColor: Tokens.textMuted, .font: Tokens.inter(13), .kern: 0], range: line)
        } else {
            s.addAttributes(hidden, range: line)
        }
        attach(block, s, line, collapsed: false)
        return true
    }

    /// A line's block id (`^abc123`) stays out of sight, as every block id in
    /// Kore; on the caret's line it reads muted. A page's never shows.
    private func hideBlockId(_ s: NSTextStorage, _ text: NSString, _ content: NSRange, active: Bool) {
        guard content.length > 0 else { return }
        let lineText = text.substring(with: content)
        guard lineText.contains("^"), let tail = BlockIds.hiddenTail(lineText) else { return }
        let range = NSRange(location: content.location + tail.start, length: content.length - tail.start)
        if active, PageBlocks.hiddenMark(in: lineText) == nil {
            s.addAttribute(.foregroundColor, value: Tokens.textMuted, range: range)
        } else {
            s.addAttributes(hidden, range: range)
        }
    }

    // MARK: Multi-line blocks

    /// A fence that draws as a card: its lines and what it is.
    struct Widget {
        enum Kind {
            case mermaid(String)
            case math(String)
            case embed(EmbedSyntax.Embed)
            case collection(CollectionFence)
        }
        var range: NSRange
        var kind: Kind
    }

    private struct Blocks {
        var frontmatter: NSRange?
        var fences: [NSRange]
        var widgets: [Widget]

        /// `range` grown to the whole of every card it touches (a diagram,
        /// an embed): one is drawn from all of its lines.
        func whole(_ range: NSRange) -> NSRange {
            widgets.map(\.range).filter { NSIntersectionRange($0, range).length > 0 }.reduce(range) { NSUnionRange($0, $1) }
        }

        /// `r` after an edit of `delta` characters at `location`.
        static func moved(_ r: NSRange, at location: Int, by delta: Int) -> NSRange {
            if delta == 0 { return r }
            if r.location >= location { return NSRange(location: r.location + delta, length: r.length) }
            // A block's range ends after its last newline: an edit right at
            // its end is on the next line, never inside (inserting `1. ` on
            // the line under the properties folded that line into them).
            if NSMaxRange(r) > location { return NSRange(location: r.location, length: max(0, r.length + delta)) }
            return r
        }

        /// Moves the cached ranges with an edit of `delta` characters at `location`.
        mutating func shift(at location: Int, by delta: Int) {
            guard delta != 0 else { return }
            frontmatter = frontmatter.map { Self.moved($0, at: location, by: delta) }
            fences = fences.map { Self.moved($0, at: location, by: delta) }
            for i in widgets.indices { widgets[i].range = Self.moved(widgets[i].range, at: location, by: delta) }
        }
    }

    private static func blockRanges(_ text: NSString) -> Blocks {
        let (frontmatter, fences) = BlockModel.protectedRanges(text)
        return Blocks(frontmatter: frontmatter, fences: fences, widgets: fences.compactMap { fenceWidget(text, $0) })
    }

    /// A closed ` ```mermaid ` or ` ```math `, or a well-formed ` ```embed ` fence is a card.
    private static func fenceWidget(_ text: NSString, _ fence: NSRange) -> Widget? {
        // At the margin: one in a list item shows its source.
        guard text.character(at: fence.location) == 96, BlockModel.isClosed(fence, in: text) else { return nil }
        let opener = text.lineRange(for: NSRange(location: fence.location, length: 0))
        let closer = text.lineRange(for: NSRange(location: NSMaxRange(fence) - 1, length: 0))
        let head = text.substring(with: trimmedLine(text, opener))
        let body = text.substring(with: NSRange(location: NSMaxRange(opener), length: closer.location - NSMaxRange(opener)))
        if EmbedSyntax.isMermaidFence(head) { return Widget(range: fence, kind: .mermaid(body)) }
        // An empty formula keeps its source in view, as in Tauri.
        if EmbedSyntax.isMathFence(head), !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return Widget(range: fence, kind: .math(body)) }
        if head.trimmingCharacters(in: .whitespaces) == "```collection", let collection = CollectionFence.parse(body) {
            return Widget(range: fence, kind: .collection(collection))
        }
        if head.trimmingCharacters(in: .whitespaces) == "```embed", let embed = EmbedSyntax.embedFence(body) {
            return Widget(range: fence, kind: .embed(embed))
        }
        return nil
    }

    private static func trimmedLine(_ text: NSString, _ line: NSRange) -> NSRange {
        var length = line.length
        while length > 0 {
            let c = text.character(at: line.location + length - 1)
            if c == 10 || c == 13 { length -= 1 } else { break }
        }
        return NSRange(location: line.location, length: length)
    }
}

// MARK: Drawn list markers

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
    /// left edge (empty in the row of dashes).
    let columns: [CGFloat]
    /// A table row's cells, drawn above its folded line when they wrap: set
    /// again under words being composed, which keep the line's look.
    fileprivate(set) var cells: TableCells?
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

    init(first: Bool, last: Bool, tone: UIColor? = nil, icon: String? = nil, label: String? = nil, grid: Bool = false, columns: [CGFloat] = [], cells: TableCells? = nil, scroll: TableScroll? = nil, inset: CGFloat = 0, marginAbove: CGFloat = 0, dimmed: Bool = false) {
        self.first = first
        self.last = last
        self.tone = tone
        self.icon = icon
        self.label = label
        self.grid = grid
        self.columns = columns
        self.cells = cells
        self.scroll = scroll
        self.inset = inset
        self.marginAbove = marginAbove
        self.dimmed = dimmed
    }
}

final class ListMarker: NSObject {
    /// A bullet's dot, or a task's box in its state (`NoteMarks`).
    enum Kind: Equatable {
        case task(NoteMarks.TaskState)
        case bullet
    }
    let kind: Kind
    /// How far left of the line's words the mark's own column starts.
    let room: CGFloat
    /// The face of the words it is level with.
    let font: UIFont
    /// Its children are folded away: a bullet draws Tauri's collapsed ring.
    var folded = false

    init(kind: Kind, room: CGFloat, font: UIFont = Tokens.prose(Tokens.bodySize)) {
        self.kind = kind
        self.room = room
        self.font = font
    }
}

/// Hands TextKit 2 a `MarkerFragment` for every list paragraph with a hidden marker.
final class EditorLayout: NSObject, NSTextLayoutManagerDelegate {
    weak var host: UITextView?

    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager,
        textLayoutFragmentFor location: NSTextLocation,
        in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        let range = textElement.elementRange
        if let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0 {
            let first = paragraph.attributedString.attributes(at: 0, effectiveRange: nil)
            let marker = first[.koreMarker] as? ListMarker
            let images = first[.koreImages] as? EmbedImages
            let card = first[.koreCard] as? CardPart
            let linkCard = first[.koreLinkCard] as? LinkCard
            let chips = first[.koreChips] as? DateChips
            let block = first[.koreBlock] as? EmbedBlock
            let page = first[.korePage] as? PageRow
            let fold = first[.koreFold] as? FoldMark
            let byline = first[.koreByline] as? XByline
            let titleIcon = first[.koreTitleIcon] as? TitleIcon
            let divider = first[.koreRule] != nil
            if divider || titleIcon != nil || marker != nil || images != nil || card != nil || linkCard != nil || chips != nil || block != nil || page != nil || fold != nil || byline != nil {
                let fragment = MarkerFragment(textElement: textElement, range: range)
                fragment.marker = marker
                fragment.images = images
                fragment.card = card
                fragment.linkCard = linkCard
                fragment.block = block
                fragment.page = page
                fragment.chips = chips
                fragment.fold = fold
                fragment.byline = byline
                fragment.titleIcon = titleIcon
                fragment.divider = divider
                fragment.host = host
                return fragment
            }
        }
        return NSTextLayoutFragment(textElement: textElement, range: range)
    }
}

/// A list paragraph that draws its checkbox or bullet dot in the gutter left
/// of the text, centred on the first line's cap height. Just after a tick
/// the box springs.
/// A paragraph with picture embeds draws the pictures in the room its
/// paragraph style keeps above the line.
final class MarkerFragment: NSTextLayoutFragment {
    var marker: ListMarker?
    var images: EmbedImages?
    var card: CardPart?
    var linkCard: LinkCard?
    var block: EmbedBlock?
    var page: PageRow?
    var chips: DateChips?
    var fold: FoldMark?
    var byline: XByline?
    var titleIcon: TitleIcon?
    var divider = false
    weak var host: UITextView?

    private static let box: CGFloat = 17
    /// The box of a fold's arrow.
    static let arrow: CGFloat = 24

    /// The text's width (the card spans it).
    private var textWidth: CGFloat {
        guard let host else { return layoutFragmentFrame.width }
        return host.textContainer.size.width - 2 * host.textContainer.lineFragmentPadding
    }

    /// The text column's left edge in this fragment's coordinates, which
    /// start wherever TextKit placed the fragment.
    private var columnLeft: CGFloat {
        -layoutFragmentFrame.minX + (host?.textContainer.lineFragmentPadding ?? 0)
    }

    /// TextKit drops the space before a note's first paragraph. What draws in
    /// that room (a card, a page, a picture, a table's edge) keeps it there
    /// too: without it the next line was drawn over the card and the card,
    /// outside its own fragment, took no tap.
    override var topMargin: CGFloat {
        guard block != nil || page != nil || linkCard != nil || images != nil || card != nil,
              let start = textLayoutManager?.documentRange.location, rangeInElement.location.compare(start) == .orderedSame,
              let style = (textElement as? NSTextParagraph)?.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        else { return super.topMargin }
        return style.paragraphSpacingBefore
    }

    /// Seconds since its box was ticked or its fold turned, while that shows.
    private var turnAge: CFTimeInterval? { (host as? NoteTextView)?.turnAge(at: rangeInElement.location) }

    /// The gutter sits left of the text, outside the glyph bounds TextKit
    /// would otherwise clip the drawing to; a springing box reaches a little
    /// above and below the line. Pictures and cards reach across the text.
    override var renderingSurfaceBounds: CGRect {
        var bounds = super.renderingSurfaceBounds.union(CGRect(x: -60, y: -4, width: 120, height: layoutFragmentFrame.height + 8))
        bounds = imageFrames.reduce(bounds) { $0.union($1.rect) }
        if card != nil { bounds = bounds.union(CGRect(x: columnLeft, y: 0, width: textWidth, height: layoutFragmentFrame.height + (card?.last == true ? Tokens.space4 : 1))) }
        if let linkCard { bounds = bounds.union(linkCard.frame.offsetBy(dx: 0, dy: linkCardDrop)) }
        if let blockFrame { bounds = bounds.union(blockFrame) }
        bounds = chipFrames.reduce(bounds) { $0.union($1.rect) }
        if let foldFrame { bounds = bounds.union(foldFrame) }
        if byline != nil || divider { bounds = bounds.union(CGRect(x: columnLeft, y: 0, width: textWidth, height: layoutFragmentFrame.height)) }
        // An open task's pill sits after its words, wherever they end.
        if case .task(let state) = marker?.kind, state.pill != nil { bounds = bounds.union(CGRect(x: columnLeft, y: 0, width: textWidth, height: layoutFragmentFrame.height)) }
        return bounds
    }

    /// Each picture's frame from this fragment's top-left: the ones above
    /// the line stacked in the room kept there, the ones in the line where
    /// their syntax starts, centred on that line. A picture never passes the
    /// column, or its card's inside, when the text narrows for the selection
    /// rings: it draws smaller in the room it was given (`reserved`), so no
    /// line moves and its pixels stay the ones already decoded.
    var imageFrames: [(source: String, rect: CGRect, round: Bool, reserved: CGSize)] {
        guard let images else { return [] }
        // A post's card keeps its inset on the right (`styleEmbeds`); a callout's does not.
        let inPost = card.map { $0.tone == nil } ?? false
        let column = textWidth - images.indent - (inPost ? Tokens.space4 : 0)
        var y = Tokens.space1
        var frames = images.blocks.map { embed in
            defer { y += embed.size.height + Tokens.space2 }
            let fit = min(1, max(0, column) / max(1, embed.size.width))
            let size = CGSize(width: embed.size.width * fit, height: embed.size.height * fit)
            return (embed.source, CGRect(origin: CGPoint(x: columnLeft + images.indent, y: y), size: size), false, embed.decoded)
        }
        for image in images.inline {
            guard let line = textLineFragments.first(where: { NSLocationInRange(image.index, $0.characterRange) }) ?? textLineFragments.last else { continue }
            let bounds = line.typographicBounds
            let x = bounds.minX + line.locationForCharacter(at: image.index).x
            frames.append((image.source, CGRect(x: x, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height), image.round, image.size))
        }
        return frames
    }

    /// The picture under `point` (in this fragment's own coordinates).
    func imageSource(at point: CGPoint) -> String? {
        if let cells = card?.cells, let origin = cellsOrigin, let cell = cells.fragment(at: CGPoint(x: point.x - origin.x, y: point.y - origin.y)) {
            return (cell.fragment as? MarkerFragment)?.imageSource(at: cell.point)
        }
        return imageFrames.first { $0.rect.insetBy(dx: -4, dy: -4).contains(point) }?.source
    }

    /// The picture under `point` that stands on its own above the line, not in
    /// a card or a table: its embed's place in the paragraph, its frame, and
    /// the room the line gives it.
    func ownPicture(at point: CGPoint) -> (index: Int, frame: CGRect, column: CGFloat)? {
        guard card == nil, let images else { return nil }
        for (embed, frame) in zip(images.blocks, imageFrames) where frame.rect.contains(point) {
            return (embed.index, frame.rect, textWidth - images.indent)
        }
        return nil
    }

    /// Each date chip's frame from this fragment's top-left, where its
    /// link starts, centred on the line's capitals.
    private var chipFrames: [(chip: DateChip, rect: CGRect)] {
        guard let chips else { return [] }
        return chips.chips.compactMap { chip in
            guard let line = textLineFragments.first(where: { NSLocationInRange(chip.index, $0.characterRange) }) ?? textLineFragments.last else { return nil }
            let bounds = line.typographicBounds
            let x = bounds.minX + line.locationForCharacter(at: chip.index).x
            let centerY = bounds.minY + line.glyphOrigin.y - Tokens.inter(Tokens.bodySize).capHeight / 2
            if chip.tone == .tag {
                let end = bounds.minX + line.locationForCharacter(at: min(chip.index + chip.length, NSMaxRange(line.characterRange))).x
                return (chip, CGRect(x: x - DateChip.tagPad, y: centerY - DateChip.height / 2, width: end - x + DateChip.tagPad, height: DateChip.height))
            }
            if chip.tone == .mention {
                // The pill wraps the icon tile before the words and the words.
                let end = bounds.minX + line.locationForCharacter(at: min(chip.index + chip.length, NSMaxRange(line.characterRange))).x
                // A character's location sits halfway through the kern before
                // it (and after it): the room for the icon is `lead` either way.
                let lead = DateChip.tagPad + DateChip.faviconSize + DateChip.iconGap + 2
                let h = DateChip.height + 4
                let left = x + lead / 2 - lead + 2, right = end + DateChip.tagPad / 2
                return (chip, CGRect(x: left, y: centerY - h / 2, width: right - left, height: h))
            }
            return (chip, CGRect(x: x, y: centerY - DateChip.height / 2, width: chip.width, height: DateChip.height))
        }
    }

    /// An X post's byline, inside its card.
    private var bylineFrame: CGRect? {
        guard byline != nil, let line = textLineFragments.first else { return nil }
        let left = (card?.inset ?? 0) + Tokens.space4
        return CGRect(x: columnLeft + left, y: line.typographicBounds.maxY - XByline.height,
                      width: textWidth - left - Tokens.space4, height: XByline.height)
    }

    /// X's logo on that byline, the button that opens the post.
    var logoButton: CGRect? { bylineFrame.flatMap { byline?.logoButton(in: $0) } }

    /// The fold chevron, just after the last word and level with its letters.
    var foldFrame: CGRect? {
        guard fold != nil, let line = ownLines.last else { return nil }
        return CGRect(x: line.lastWordEnd + (page?.unnamedWidth ?? 0) + Tokens.space2, y: line.lettersMidY - Self.arrow / 2, width: Self.arrow, height: Self.arrow)
    }

    /// The folded heading's key when `point` is on its chevron (a 44pt target).
    func foldKey(at point: CGPoint) -> String? {
        guard let fold, let frame = foldFrame, frame.insetBy(dx: -10, dy: -10).contains(point) else { return nil }
        return fold.key
    }

    /// The card's frame from this fragment's top-left, at the text column; a
    /// page's is around its title.
    var blockFrame: CGRect? {
        if let page, let first = textLineFragments.first, let last = ownLines.last {
            return page.frame(top: first.typographicBounds.minY, bottom: last.typographicBounds.maxY, left: columnLeft, width: textWidth)
        }
        return block.map { CGRect(x: columnLeft, y: Tokens.space1, width: $0.size.width, height: $0.size.height) }
    }

    /// What a tap on the card under `point` (in this fragment's own coordinates) does.
    func blockTap(at point: CGPoint) -> EmbedBlock.Tap? {
        guard let card: any DrawnCard = page ?? block, let frame = blockFrame, frame.contains(point) else { return nil }
        return card.tap
    }

    /// The link card's frame in this fragment's own coordinates.
    var linkCardFrame: CGRect? {
        linkCard.map { $0.frame.offsetBy(dx: 0, dy: linkCardDrop) }
    }

    /// The middle of the marker of a bullet whose link draws as a card, from
    /// this fragment's top: beside the card's first line.
    var cardMarkerY: CGFloat? {
        marker == nil ? nil : linkCardFrame.map { $0.minY + (Tokens.leadingRelaxed * Tokens.bodySize) / 2 }
    }

    /// The page of the link card under `point` (in this fragment's own coordinates).
    func linkCardURL(at point: CGPoint) -> String? {
        guard let linkCard, linkCard.frame.offsetBy(dx: 0, dy: linkCardDrop).contains(point) else { return nil }
        return linkCard.url
    }

    /// How far the link card sits below the fragment's top: it rides just
    /// above its line, so when the line is pushed down (by the fields under
    /// the title) the card moves with it instead of drawing over them.
    private var linkCardDrop: CGFloat {
        guard let linkCard, let line = textLineFragments.first else { return 0 }
        return max(0, line.typographicBounds.minY - (linkCard.size.height + Tokens.space1 + Tokens.space2))
    }

    /// A `---` line's hairline, across the text column (Tauri's `hr`): on
    /// whole pixels, so it is as crisp wherever the page has scrolled to.
    var dividerFrame: CGRect? {
        guard divider, let line = textLineFragments.first else { return nil }
        let scale = host?.window?.screen.scale ?? host?.traitCollection.displayScale ?? 3
        let top = ((layoutFragmentFrame.minY + line.typographicBounds.midY) * scale).rounded() / scale - layoutFragmentFrame.minY
        return CGRect(x: columnLeft, y: top, width: textWidth, height: 1)
    }

    /// Where a table row's wrapped cells start: at the text column, their
    /// foot on the row's folded line.
    var cellsOrigin: CGPoint? {
        guard let cells = card?.cells, let line = textLineFragments.first else { return nil }
        return CGPoint(x: columnLeft, y: line.typographicBounds.minY - cells.height)
    }

    /// A table row's slice of the grid, without the room above and below the table.
    var gridFrame: CGRect? {
        guard let card, card.grid else { return nil }
        let top = card.first ? Tokens.space2 : 0
        return CGRect(x: columnLeft, y: top, width: textWidth, height: cardHeight(card) - top - (card.last ? Tokens.space2 : 0))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        if let dividerFrame {
            context.setFillColor(Tokens.rule.resolvedColor(with: host?.traitCollection ?? .current).cgColor)
            context.fill(dividerFrame.offsetBy(dx: point.x, dy: point.y))
        }
        if let page, let frame = blockFrame?.offsetBy(dx: point.x, dy: point.y), let line = textLineFragments.first {
            let traits = host?.traitCollection ?? UITraitCollection.current
            UIGraphicsPushContext(context)
            page.draw(in: frame, middle: point.y + line.lettersMidY, traits: traits)
            UIGraphicsPopContext()
        }
        if let card {
            UIGraphicsPushContext(context)
            if card.scroll != nil {
                // The words and lines of a table wider than the page are laid over the text.
                let lent = card.cells?.lent(to: self) ?? []
                MainActor.assumeIsolated { (host as? NoteTextView)?.wideTables?.stage.redraw(card.cells ?? card, lent: lent) }
            } else {
                drawCard(card, at: point)
                if let cells = card.cells, let origin = cellsOrigin {
                    cells.draw(at: CGPoint(x: point.x + origin.x, y: point.y + origin.y), lent: cells.lent(to: self), host: host, in: context)
                }
            }
            UIGraphicsPopContext()
        }
        if chips != nil {
            let traits = host?.traitCollection ?? UITraitCollection.current
            UIGraphicsPushContext(context)
            for (chip, rect) in chipFrames where chip.tone == .tag || chip.tone == .mention {
                let pill = rect.offsetBy(dx: point.x, dy: point.y)
                chip.fill.resolvedColor(with: traits).setFill()
                UIBezierPath(roundedRect: pill, cornerRadius: chip.tone == .mention ? pill.height / 2 : DateChip.radius).fill()
                guard chip.tone == .mention else { continue }
                let tile = CGRect(x: pill.minX + 4, y: pill.midY - DateChip.faviconSize / 2, width: DateChip.faviconSize, height: DateChip.faviconSize)
                let shape = UIBezierPath(roundedRect: tile, cornerRadius: 5)
                if let source = chip.favicon, let icon = (host as? NoteTextView)?.images?.image(source, filling: CGSize(width: DateChip.faviconSize, height: DateChip.faviconSize)) {
                    UIGraphicsGetCurrentContext()?.saveGState()
                    shape.addClip()
                    icon.draw(in: tile)
                    UIGraphicsGetCurrentContext()?.restoreGState()
                } else {
                    // Until the site's icon arrives: its first letter on a quiet tile.
                    Tokens.surface.resolvedColor(with: traits).setFill()
                    shape.fill()
                    let mark = NSAttributedString(string: chip.letter, attributes: [.font: Tokens.inter(11, .semibold), .foregroundColor: Tokens.textSecondary.resolvedColor(with: traits)])
                    let size = mark.size()
                    mark.draw(at: CGPoint(x: tile.midX - size.width / 2, y: tile.midY - size.height / 2))
                }
            }
            UIGraphicsPopContext()
        }
        super.draw(at: point, in: context)
        if let titleIcon, let line = textLineFragments.first {
            UIGraphicsPushContext(context)
            let bounds = line.typographicBounds
            let size = titleIcon.glyphSize
            NSAttributedString(string: titleIcon.glyph, attributes: [.font: UIFont.systemFont(ofSize: titleIcon.size * 0.85)])
                // The first-line indent is the icon's room: it draws just before the text.
                .draw(at: CGPoint(x: point.x + columnLeft, y: point.y + bounds.midY - size.height / 2))
            UIGraphicsPopContext()
        }
        if let byline, let bylineFrame {
            UIGraphicsPushContext(context)
            byline.draw(in: bylineFrame.offsetBy(dx: point.x, dy: point.y), showsLogo: (host as? NoteTextView)?.isUserInteractionEnabled == true,
                        images: (host as? NoteTextView)?.images, traits: host?.traitCollection ?? UITraitCollection.current)
            UIGraphicsPopContext()
        }
        if let fold, let frame = foldFrame {
            UIGraphicsPushContext(context)
            let traits = host?.traitCollection ?? UITraitCollection.current
            // Just turned, it swings from where it was.
            let left = turnAge.map { 1 - min(1, $0 / Tokens.durationBase) } ?? 0
            context.saveGState()
            context.translateBy(x: point.x + frame.midX, y: point.y + frame.midY)
            context.rotate(by: (fold.folded ? 1 : -1) * left * left * .pi / 2)
            UIImage.kore(fold.folded ? "ChevronRight" : "ChevronDown", size: 16)?
                .withTintColor((page == nil ? Tokens.textMuted : Tokens.textSecondary).resolvedColor(with: traits), renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: -8, y: -8, width: 16, height: 16))
            context.restoreGState()
            UIGraphicsPopContext()
        }
        if images != nil {
            UIGraphicsPushContext(context)
            drawImages(at: point)
            UIGraphicsPopContext()
        }
        if let linkCard {
            UIGraphicsPushContext(context)
            linkCard.draw(at: CGPoint(x: point.x, y: point.y + linkCardDrop), images: (host as? NoteTextView)?.images, traits: host?.traitCollection ?? UITraitCollection.current)
            UIGraphicsPopContext()
        }
        if let block, let frame = blockFrame {
            UIGraphicsPushContext(context)
            block.draw(at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y), images: (host as? NoteTextView)?.images, traits: host?.traitCollection ?? UITraitCollection.current)
            UIGraphicsPopContext()
        }
        if chips != nil {
            // Tauri's date chip: 6pt corners, a neutral fill.
            let traits = host?.traitCollection ?? UITraitCollection.current
            UIGraphicsPushContext(context)
            for (chip, rect) in chipFrames where chip.tone != .tag && chip.tone != .mention {
                let frame = rect.offsetBy(dx: point.x, dy: point.y)
                chip.fill.resolvedColor(with: traits).setFill()
                UIBezierPath(roundedRect: frame, cornerRadius: DateChip.radius).fill()
                let ink = chip.ink.resolvedColor(with: traits)
                let text = NSAttributedString(string: chip.label, attributes: [.font: DateChip.font, .foregroundColor: ink])
                let size = text.size()
                var x = frame.midX - size.width / 2
                if let icon = chip.icon, let image = UIImage.kore(icon, size: DateChip.iconSize) {
                    x = frame.minX + Tokens.space2
                    image.withTintColor(ink, renderingMode: .alwaysOriginal).draw(in: CGRect(x: x, y: frame.midY - DateChip.iconSize / 2, width: DateChip.iconSize, height: DateChip.iconSize))
                    x += DateChip.iconSize + DateChip.iconGap
                }
                text.draw(at: CGPoint(x: x, y: frame.midY - size.height / 2))
            }
            UIGraphicsPopContext()
        }
        guard let marker, let mark = markerFrame?.offsetBy(dx: point.x, dy: point.y) else { return }
        let traits = host?.traitCollection ?? UITraitCollection.current
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        switch marker.kind {
        case .task(let state):
            let age = turnAge
            let size = Self.box * TaskTick.scale(age)
            let frame = mark.insetBy(dx: (Self.box - size) / 2, dy: (Self.box - size) / 2)
            switch state {
            case .done:
                // Tauri's ticked box: a filled accent circle with a check, the text muted, no strike.
                context.setFillColor(Tokens.accentFill.resolvedColor(with: traits).withAlphaComponent(0.6).cgColor)
                context.fillEllipse(in: frame)
                let check = size * 0.62, line = TaskTick.line(check)
                context.addPath(TaskTick().path(in: CGRect(x: frame.midX - check / 2, y: frame.midY - check / 2, width: check, height: check))
                    .trimmedPath(from: 0, to: TaskTick.drawn(age)).cgPath)
                context.setStrokeColor(Tokens.textOnAccent.resolvedColor(with: traits).cgColor)
                context.setLineWidth(line.lineWidth)
                context.setLineCap(line.lineCap)
                context.setLineJoin(line.lineJoin)
                context.strokePath()
            case .todo:
                UIImage.kore("Circle", size: Self.box)?
                    .withTintColor(Tokens.textMuted.resolvedColor(with: traits), renderingMode: .alwaysOriginal)
                    .draw(in: frame)
            default:
                // In progress, dropped, deferred: drawn the same on the Mac.
                TaskGlyph.draw(state, in: frame, accent: Tokens.accent.resolvedColor(with: traits).cgColor,
                               muted: Tokens.textMuted.resolvedColor(with: traits).cgColor,
                               warning: Tokens.warning.resolvedColor(with: traits).cgColor, context: context)
                drawPill(state, at: point, traits: traits)
            }
        case .bullet:
            // Folded, the themed accent dot on a soft ring (meowdown's collapsed item).
            if marker.folded {
                context.setFillColor(Tokens.accent.resolvedColor(with: traits).withAlphaComponent(0.16).cgColor)
                context.fillEllipse(in: mark.insetBy(dx: -5, dy: -5))
            }
            context.setFillColor((marker.folded ? Tokens.accent : Tokens.textMuted).resolvedColor(with: traits).cgColor)
            context.fillEllipse(in: mark)
        }
    }

    /// The dot or box a list line starts with, in this fragment's coordinates.
    var markerFrame: CGRect? {
        guard let marker, let line = textLineFragments.first else { return nil }
        let baseline = line.typographicBounds.minY + line.glyphOrigin.y
        let centerY = cardMarkerY ?? baseline - marker.font.xHeight / 2
        // From the paragraph's indent, not the glyphs: an empty item's
        // collapsed marker would otherwise shift its dot off the column.
        let indent = (textElement as? NSTextParagraph)?.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        // A box starts at its column's edge, right under the words above it;
        // a dot (Tauri's 5px) a hair in, where a round thing looks flush with letters.
        let isDot = marker.kind == .bullet, size = isDot ? ListColumns.dotSize : Self.box
        return CGRect(x: columnLeft + (indent?.firstLineHeadIndent ?? 0) - marker.room + (isDot ? ListColumns.dotInset : 0), y: centerY - size / 2, width: size, height: size)
    }

    /// What an open task's box alone can't say (`in progress`, `deferred`),
    /// as a small pill after its last word, when the line has room for it.
    private func drawPill(_ state: NoteMarks.TaskState, at point: CGPoint, traits: UITraitCollection) {
        guard let words = state.pill, let line = ownLines.last, line.characterRange.length > 0,
              let string = (textElement as? NSTextParagraph)?.attributedString.string as NSString? else { return }
        // The paragraph's newline ends the line: the pill follows the last word.
        var last = line.characterRange.upperBound
        if last - 1 < string.length, string.character(at: last - 1) == 10 { last -= 1 }
        let end = line.locationForCharacter(at: last)
        let label = NSAttributedString(string: words, attributes: [.font: Tokens.inter(12, .medium),
                                                                   .foregroundColor: Tokens.textMuted.resolvedColor(with: traits)])
        let size = label.size()
        let x = line.typographicBounds.minX + end.x + Tokens.space2
        let width = size.width + Tokens.space2 * 2
        guard x + width <= columnLeft + textWidth else { return }
        let height = size.height + 2
        let centerY = line.typographicBounds.minY + line.glyphOrigin.y - Tokens.prose(Tokens.bodySize).xHeight / 2
        let box = CGRect(x: point.x + x, y: point.y + centerY - height / 2, width: width, height: height)
        Tokens.surfaceActive.resolvedColor(with: traits).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: height / 2).fill()
        label.draw(at: CGPoint(x: box.minX + Tokens.space2, y: box.minY + 1))
    }

    /// `top` laid over the opaque `base`, as one solid colour.
    static func over(_ top: UIColor, _ base: UIColor) -> UIColor {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        top.getRed(&r, green: &g, blue: &b, alpha: &a)
        base.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return UIColor(red: r * a + br * (1 - a), green: g * a + bg * (1 - a), blue: b * a + bb * (1 - a), alpha: 1)
    }

    /// This line's slice of a soft card (an X post, a table, a callout):
    /// rounded at its first and last line, one surface tone up from the
    /// page, or a wash of a callout's ink with its icon on the first line.
    /// How far down this paragraph's slice of `card` reaches.
    func cardHeight(_ card: CardPart) -> CGFloat {
        // The note's last paragraph carries the page's empty end in its
        // frame, or no room at all after it with no final newline: a card
        // ends its padding under its last line either way.
        guard card.last, let line = ownLines.last else { return layoutFragmentFrame.height }
        if card.grid { return line.typographicBounds.maxY + Tokens.space3 + Tokens.space2 }
        return line.typographicBounds.maxY + (card.tone == nil ? Tokens.space4 : MarkdownStyler.blockMargin)
    }

    private func drawCard(_ card: CardPart, at point: CGPoint) {
        let traits = host?.traitCollection ?? UITraitCollection.current
        // From the text column's left edge, whatever this fragment's own indent.
        let height = cardHeight(card)
        // Each slice's edges on whole pixels, opaque and a point over the next
        // slice: no hairline between lines, wherever the page has scrolled to.
        let scale = host?.window?.screen.scale ?? host?.traitCollection.displayScale ?? 3
        let snap = { (y: CGFloat) in (y * scale).rounded() / scale }
        let top = snap(layoutFragmentFrame.minY) - layoutFragmentFrame.minY
        let bottom = snap(layoutFragmentFrame.minY + height) - layoutFragmentFrame.minY
        let margin = card.first ? card.marginAbove : 0
        let overlap = card.last ? 0 : 1
        let rect = CGRect(x: point.x + columnLeft + card.inset, y: point.y + top + margin, width: textWidth - card.inset, height: bottom - top - margin + CGFloat(overlap))
        if card.grid {
            // Tauri's table grid: the outline, a rule under every row, and
            // the column edges.
            Tokens.border.resolvedColor(with: traits).setFill()
            let w: CGFloat = 1
            let inner = CGRect(x: rect.minX, y: rect.minY + (card.first ? Tokens.space2 : 0), width: rect.width,
                               height: rect.height - (card.first ? Tokens.space2 : 0) - (card.last ? Tokens.space2 : 0))
            guard inner.height > 1 else { return }
            if card.first { UIRectFill(CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: w)) }
            UIRectFill(CGRect(x: inner.minX, y: inner.maxY - w, width: inner.width, height: w))
            UIRectFill(CGRect(x: inner.minX, y: inner.minY, width: w, height: inner.height))
            UIRectFill(CGRect(x: inner.maxX - w, y: inner.minY, width: w, height: inner.height))
            for edge in card.columns.dropFirst().dropLast() {
                UIRectFill(CGRect(x: inner.minX + edge - w / 2, y: inner.minY, width: w, height: inner.height))
            }
            return
        }
        let tone = card.tone?.resolvedColor(with: traits)
        // A callout is Tauri's (#980): a 9% wash of its ink, radius-md on
        // every corner and no bar; its icon and title carry the kind. Other
        // cards are one surface step up, rounded at radius-xl.
        var corners: UIRectCorner = []
        if card.first { corners.formUnion([.topLeft, .topRight]) }
        if card.last { corners.formUnion([.bottomLeft, .bottomRight]) }
        let radius = tone == nil ? Tokens.radiusXl : Tokens.radiusMd
        let wash = tone?.withAlphaComponent(0.09) ?? Tokens.surfaceHover.resolvedColor(with: traits)
        Self.over(wash, Tokens.surfaceApp.resolvedColor(with: traits)).setFill()
        UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius)).fill()
        guard let tone, card.icon != nil || card.label != nil, let line = textLineFragments.first else { return }
        let bounds = line.typographicBounds
        let baseline = point.y + bounds.minY + line.glyphOrigin.y
        let size = MarkdownStyler.calloutIconSize
        let x = point.x + columnLeft + Tokens.space4
        if let name = card.icon {
            let centerY = baseline - Tokens.inter(Tokens.bodySize).capHeight / 2
            UIImage.kore(name, size: size)?.withTintColor(tone, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: x, y: centerY - size / 2, width: size, height: size))
        }
        if let label = card.label {
            let font = Tokens.inter(Tokens.bodySize, .semibold)
            NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: tone])
                .draw(at: CGPoint(x: x + size + Tokens.space2, y: baseline - font.ascender))
        }
    }

    /// Each picture on a rounded card; a quiet card while its pixels decode.
    private func drawImages(at point: CGPoint) {
        let store = (host as? NoteTextView)?.images
        let traits = host?.traitCollection ?? UITraitCollection.current
        for (source, rect, round, reserved) in imageFrames {
            let frame = rect.offsetBy(dx: point.x, dy: point.y)
            let card = round ? UIBezierPath(ovalIn: frame) : UIBezierPath(roundedRect: frame, cornerRadius: min(Tokens.radiusXl, frame.height / 4))
            if let image = store?.image(source, filling: reserved) {
                UIGraphicsGetCurrentContext()?.saveGState()
                if self.card?.dimmed == true { UIGraphicsGetCurrentContext()?.setAlpha(0.45) }
                card.addClip()
                // Filled, not squeezed: a face cropped to its tile.
                let scale = max(frame.width / image.size.width, frame.height / image.size.height)
                let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
                UIGraphicsGetCurrentContext()?.restoreGState()
            } else {
                Tokens.surfaceActive.resolvedColor(with: traits).setFill()
                card.fill()
            }
        }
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

extension [NSRange] {
    /// Whether one of them holds the character at `location`.
    func holds(_ location: Int) -> Bool { contains { NSLocationInRange(location, $0) } }
}
