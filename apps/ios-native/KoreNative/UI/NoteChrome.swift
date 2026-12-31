import Observation
import SwiftUI
import UIKit

// The note page around the text, as on Kore's note page: the cover and icon,
// where the note lives, its tags and properties above the title, the notes
// that link to it below the last line. Both scroll with the text, inside the
// editor's own scroll view.

/// Cover and icon, folder path and the note's name above the text; its
/// type, tags and fields under the title (vault v2), as `part: .fields`
/// when the title is the text's own `#` line.
struct NoteHeader: View {
    enum Part { case top, fields }

    let folder: String
    let model: NoteChromeModel
    var part: Part = .top

    var body: some View {
        switch part {
        case .top: top
        case .fields:
            if model.fieldsBelowTitle, model.week == nil, hasFields {
                fields
                    .padding(.horizontal, Tokens.space4)
                    .padding(.top, Tokens.space2)
                    .padding(.bottom, Tokens.space3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var top: some View {
        if let week = model.week {
            WeekHeader(week: week, model: model)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                let appearance = model.appearance
                if let cover = appearance.cover {
                    NoteCoverView(source: cover, position: appearance.coverY, vault: model.vault)
                        .padding(.bottom, Tokens.space3)
                }
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    if let glyph = appearance.glyph, !model.fieldsBelowTitle {
                        Text(glyph)
                            .font(.system(size: 48))
                            .accessibilityHidden(true)
                    }
                    // The note's name, when the text has no title line of its
                    // own or one that says something else (#872).
                    if let name = model.inlineName {
                        HStack(spacing: 0) {
                            Text(name)
                                .font(Font(Tokens.prose(Tokens.subjectSize, .semibold)))
                                .foregroundStyle(Color(token: Tokens.text))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, Tokens.space1)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("note-inline-title")
                            if model.foldsFromTitle {
                                Button { model.toggleProperties() } label: {
                                    KoreIcon(name: "ChevronDown", size: 16)
                                        .rotationEffect(.degrees(model.propertiesOpen ? 0 : -90))
                                        .foregroundStyle(Color(token: Tokens.textMuted))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(PressScaleStyle())
                                .padding(.vertical, -Tokens.space1)
                                .accessibilityIdentifier("properties-title-fold")
                                .accessibilityLabel(model.propertiesOpen ? "Hide properties" : "Show properties")
                            }
                        }
                    }
                    if !model.fieldsBelowTitle { fields }
                }
                .padding(.horizontal, Tokens.space4)
            }
            .padding(.top, Tokens.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasFields: Bool { !model.isOutside || !model.head.isEmpty }

    @ViewBuilder private var fields: some View {
        if let store = model.store {
            TypedNoteHeader(model: model, folder: folder).environment(store)
        } else if hasFields {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                chips
                pills
            }
            .disabled(model.readOnly)
        }
    }

    /// The note's tags, a tap shows All notes filtered by that tag; the icon
    /// of a tag's type leads the chip, a long press removes it, and the last
    /// chip adds one (Kore's Tags row, `note-type-field.tsx`).
    @ViewBuilder private var chips: some View {
        let tags = model.tags
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                ForEach(tags, id: \.self) { tag in
                    Button {
                        NotificationCenter.default.post(name: .koreOpenTag, object: tag)
                    } label: {
                        HStack(spacing: Tokens.space1) {
                            Text(model.icon(of: tag) ?? "#")
                            Text(tag).lineLimit(1)
                        }
                        .font(.kore(.secondary, .medium))
                        .foregroundStyle(Color(token: Tokens.accentSoftText))
                        .padding(.horizontal, Tokens.space3)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(Color(token: Tokens.accentSoft)))
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(PressScaleStyle())
                    .contextMenu {
                        Button(role: .destructive) { model.removeTag(tag) } label: { Label("Remove tag", image: "Close") }
                    }
                    .accessibilityLabel("Tag \(tag)")
                    .accessibilityHint("Shows the notes with this tag")
                    .accessibilityAction(named: "Remove tag") { model.removeTag(tag) }
                }
                Button { model.addTag() } label: {
                    HStack(spacing: Tokens.space1) {
                        KoreIcon(name: "Hash", size: 14)
                        if tags.isEmpty { Text("Add tag") }
                    }
                    .font(.kore(.secondary, .medium))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, Tokens.space3)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                    .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Add tag")
            }
        }
        .scrollClipDisabled()
    }

    /// The note's properties as rows, with the private mark above them.
    @ViewBuilder private var pills: some View {
        if model.isPrivate {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: "Lock", size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
                Text("Private").foregroundStyle(Color(token: Tokens.text))
            }
            .font(.kore(.secondary, .medium))
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 32)
            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
            .frame(minHeight: 44)
        }
        NoteFieldList(model: model, types: [])
    }
}

/// The editor's text view, with room for a header above the text and a
/// footer below it that scroll along with it.
final class NoteTextView: HistoryTextView {
    /// The menu a link card's appearance button opens, and where that
    /// button draws (this view's coordinates), for a point; nil elsewhere.
    var cardMenu: ((CGPoint) -> (menu: UIMenu, rect: CGRect)?)?
    /// One invisible button that takes a touch on a card's appearance
    /// glyph, so the "Show link as" menu opens from a tap as on Tauri.
    private lazy var cardMenuButton: UIButton = {
        let button = UIButton(type: .custom)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = "Link appearance"
        addSubview(button)
        return button
    }()

    /// The keyboard's bar, which the note takes with the caret.
    var takeBar: (() -> UIView?)?

    /// The page's own views around the text, whose buttons take their taps.
    private var pageViews: [UIView] { [header, belowTitle, footer, zoomBar].compactMap { $0 } }
    /// What takes touches in this view beside its text.
    private var overText: [UIView] { pageViews + (laidOver ?? []) }
    /// The agents' marks and the shade an open one brings. Optional, as every
    /// stored property here (`turns`).
    var laidOver: [UIView]?
    /// The tables wider than the page, once the note shows one.
    var wideTables: WideTables?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if focusedSinceTouch, event?.type == .touches {
            focusedSinceTouch = false
            layOutShown()
        }
        if let found = cardMenu?(point) {
            cardMenuButton.frame = found.rect
            cardMenuButton.menu = found.menu
            return cardMenuButton
        }
        var hit = super.hitTest(point, with: event)
        if isHeaderFoot(point), let header, hit?.isDescendant(of: header) == true { hit = self }
        // Asked without a touch (another gesture looking for its scroller).
        // Nor does a pointer passing over the note count as one.
        guard let event, event.type == .touches else { return hit }
        // The text itself, not a button or a view laid over it.
        let onText = hit.map { found in found.isDescendant(of: self) && !overText.contains { found.isDescendant(of: $0) } } ?? false
        holdsCaret = false
        leftCaret.letGo()
        landing = nil
        arrow = nil
        keepPlace(of: point, at: event.timestamp, onText: onText)
        touch = onText ? (point, CACurrentMediaTime()) : nil
        return hit
    }

    /// After the header and footer were measured and placed.
    var onChromeLaidOut: (() -> Void)?
    /// Every frame of scrolling, after the text is laid out.
    var onFollow: (() -> Void)?
    /// The empty strip the header ends with: a tap there is meant for the
    /// first line under it.
    var headerFoot: CGFloat = 0

    private func isHeaderFoot(_ point: CGPoint) -> Bool {
        guard let header, headerFoot > 0, header.frame.contains(point) else { return false }
        return point.y > header.frame.maxY - headerFoot
    }

    var header: UIView? { didSet { oldValue?.removeFromSuperview(); header.map(addSubview) } }
    /// The type, tags and fields, laid under the note's `#` title line
    /// (`titleLine`) with the text after it flowing below them.
    var belowTitle: UIView? { didSet { oldValue?.removeFromSuperview(); belowTitle.map(addSubview) } }
    var titleLine: NSRange? { didSet { chromeChanged() } }
    var footer: UIView? { didSet { oldValue?.removeFromSuperview(); footer.map(addSubview); chromeChanged() } }
    /// The least room the text takes before the footer, as Tauri's note
    /// screen (`min-h-[30dvh]`): backlinks never sit right under the title.
    var bodyMinHeight: CGFloat = 0
    /// The text's own insets, before room for the header and footer.
    var baseInsets = UIEdgeInsets.zero
    /// The pictures embeds draw (`MarkerFragment` asks for their pixels).
    var images: EditorImages?
    /// Called when the text's width changes (rotation, a resized window),
    /// so embedded pictures fit again.
    var onTextWidth: ((CGFloat) -> Void)?
    private var textWidth: CGFloat?
    /// The caret was on screen when the width began to change (a rotation,
    /// a resized window): it is brought back on screen once the text has
    /// wrapped again, as the lines above it grow or shrink.
    private var caretOnScreenBeforeResize = false

    override var bounds: CGRect { willSet { noteCaret(beforeWidth: newValue.width) } }
    override var frame: CGRect { willSet { noteCaret(beforeWidth: newValue.width) } }

    private func noteCaret(beforeWidth width: CGFloat) {
        guard width != bounds.width, bounds.width > 0, let end = selectedTextRange?.end else { return }
        let caret = caretRect(for: end)
        caretOnScreenBeforeResize = caretOnScreenBeforeResize || (caret.maxY > bounds.minY && caret.minY < bounds.maxY)
    }
    /// Paste: true when the editor handled it (a picture, a link over a
    /// selection); otherwise the system pastes the text.
    var onPaste: (() -> Bool)?
    /// An edit reshapes lines away from it: everything restyles.
    var onFullEdit: (() -> Void)?
    /// The live cards (diagrams, HTML, framed pages) laid over the text.
    var webEmbeds: WebEmbeds?
    /// The zoom bar: pinned at the top while the page is zoomed into a block.
    var zoomBar: UIView? { didSet { oldValue?.removeFromSuperview(); zoomBar.map(addSubview) } }
    /// Room right of the text kept for the selection rings while blocks are
    /// selected (Mario 2026-12-21: the text narrows only while selecting).
    var selectionGutter: CGFloat = 0 { didSet { if selectionGutter != oldValue { chromeChanged() } } }
    private static let zoomBarHeight: CGFloat = 40

    // MARK: Find

    /// ⌘F and Find in Note: Kore's own find over the page (`NoteFinder`),
    /// so a match inside hidden syntax is not one, and closing it puts the
    /// caret back. Replaces UIKit's built-in find interaction.
    private lazy var finder = NoteFinder(view: self)
    private var ownFind: UIFindInteraction?

    func enableFind() {
        guard ownFind == nil else { return }
        let interaction = UIFindInteraction(sessionDelegate: finder)
        addInteraction(interaction)
        ownFind = interaction
    }

    override var findInteraction: UIFindInteraction? { ownFind }

    override func find(_ sender: Any?) { ownFind?.presentFindNavigator(showingReplace: false) }
    override func findAndReplace(_ sender: Any?) { ownFind?.presentFindNavigator(showingReplace: true) }
    override func findNext(_ sender: Any?) { ownFind?.findNext() }
    override func findPrevious(_ sender: Any?) { ownFind?.findPrevious() }

    /// True when every character of `range` is drawn hidden.
    func isHidden(_ range: NSRange) -> Bool {
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else { return false }
        var hidden = true
        textStorage.enumerateAttributes(in: range) { attributes, _, stop in
            let font = attributes[.font] as? UIFont
            let clear = (attributes[.foregroundColor] as? UIColor) == .clear
            if !((font.map { $0.pointSize < 1 } ?? false) || clear) { hidden = false; stop.pointee = true }
        }
        return hidden
    }

    /// No Genmoji: a note is a Markdown file, which cannot hold an image
    /// glyph, so the keyboard does not offer them here.
    override var supportsAdaptiveImageGlyph: Bool {
        get { false }
        set {}
    }

    override func paste(_ sender: Any?) {
        if onPaste?() != true { super.paste(sender) }
    }

    /// A copy carries the Markdown, HTML for Mail and Notes, and clean
    /// text for Messages, never the hidden marks the page draws over.
    override func copy(_ sender: Any?) {
        let range = selectedRange
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else { return super.copy(sender) }
        RichText.copy((textStorage.string as NSString).substring(with: Self.outsideMarkers(range, in: textStorage.string as NSString)))
    }

    /// A selection edge inside a run of inline syntax (between the two
    /// stars of a hidden `**`) steps out of it, so a copy never carries half
    /// a marker: the part of the run inside the selection is left out.
    static func outsideMarkers(_ range: NSRange, in text: NSString) -> NSRange {
        let markers: Set<unichar> = [42, 95, 126, 61, 96] // * _ ~ = `
        var start = range.location, end = NSMaxRange(range)
        while start < end, start > 0, markers.contains(text.character(at: start)), text.character(at: start - 1) == text.character(at: start) { start += 1 }
        while end > start, end < text.length, markers.contains(text.character(at: end - 1)), text.character(at: end) == text.character(at: end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    override func cut(_ sender: Any?) {
        let range = selectedRange
        guard isEditable, range.length > 0, NSMaxRange(range) <= textStorage.length else { return super.cut(sender) }
        RichText.copy((textStorage.string as NSString).substring(with: range))
        // Through the text input path, so Undo and the delegate see a cut.
        replace(textRange(from: position(from: beginningOfDocument, offset: range.location)!, to: position(from: beginningOfDocument, offset: NSMaxRange(range))!)!, withText: "")
    }

    /// A picture or rich text alone on the pasteboard can be pasted too.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if [#selector(find(_:)), #selector(findAndReplace(_:)), #selector(findNext(_:)), #selector(findPrevious(_:))].contains(action) { return ownFind != nil }
        if action == #selector(paste(_:)), isEditable, UIPasteboard.general.hasImages { return true }
        // A file copied in Files or Mail pastes into attachments.
        if action == #selector(paste(_:)), isEditable, PastedFile.type(UIPasteboard.general.types) != nil { return true }
        // Rich text alone (a web copy with no plain text) pastes as Markdown.
        if action == #selector(paste(_:)), isEditable, UIPasteboard.general.contains(pasteboardTypes: ["public.html", "public.rtf"]) { return true }
        if onCommand != nil, action == #selector(toggleBoldface(_:)) || action == #selector(toggleItalics(_:)) { return isEditable }
        // Underline has no Markdown.
        if onCommand != nil, action == #selector(toggleUnderline(_:)) { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    /// Scrolls only as far as a rect needs to be seen, in the page really
    /// left above the keyboard. UIKit asked to see the caret's line down to
    /// the end of the room below the text (its tail and the footer), which
    /// on a short page with the keyboard up scrolled every line out of view.
    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        ScrollProbe.log("asked_rect \(Int(rect.minY))-\(Int(rect.maxY)) \(ScrollProbe.state) by=\(ScrollProbe.caller())")
        guard !going, !leftCaret.stands() else { return }
        // The scroll that goes with the place UIKit wanted (`selectedTextRange`
        // below): the end of the note, however far from the line tapped.
        if holdsCaret, let caret = selectedTextRange?.end {
            bring(caretRect(for: caret), animated: animated)
            return
        }
        guard !styledAway || key != .none else { return }
        // UIKit wants the caret in view, and it is screens away (an undo):
        // where is only a guess until the page is there.
        if abs(rect.midY - contentOffset.y) > 3 * bounds.height, let caret = selectedTextRange?.end, rect.intersects(caretRect(for: caret).insetBy(dx: -1, dy: -1)) {
            DispatchQueue.main.async { [weak self] in self?.revealCaret() }
            return
        }
        bring(rect, animated: animated)
    }

    func bring(_ rect: CGRect, animated: Bool) {
        var visible = bounds.height - adjustedContentInset.top
        if let keyboard = Self.keyboard.frame, window != nil {
            visible -= max(0, bounds.maxY - convert(keyboard, from: nil).minY)
        }
        var target = rect.insetBy(dx: 0, dy: -Tokens.space2)
        // UIKit asks for the caret's line down to the end of the bottom
        // inset; only the text is worth bringing into view.
        // Only a rect reaching past the text laid out so far can reach its end.
        let laidOut = (textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0) + textContainerInset.top
        if target.maxY > laidOut - Tokens.space4,
           let end = lastLineBottom().map({ $0 + textContainerInset.top + Tokens.space4 }), target.maxY > end {
            target.size.height = max(0, end - target.minY)
        }
        let windowTop = contentOffset.y + adjustedContentInset.top
        var y = contentOffset.y
        if target.maxY > windowTop + visible { y += target.maxY - (windowTop + visible) }
        // A rect taller than the page shows its top.
        if target.minY < y + adjustedContentInset.top { y = target.minY - adjustedContentInset.top }
        let most = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        y = min(max(-adjustedContentInset.top, y), most)
        if abs(y - contentOffset.y) > 0.5 { setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: animated) }
    }

    /// Where the keyboard sits on screen, nil while it is down.
    private static let keyboard = KeyboardFrame()

    /// Counts the text's edits and restyles, so the footer is placed again.
    private var editGeneration = 0
    private var editObserver: NSObjectProtocol?

    private lazy var leftCaret = LeftCaret(view: self)

    override func didMoveToWindow() {
        super.didMoveToWindow()
        fill?.updateVisibility()
        _ = leftCaret
        if let editObserver {
            NotificationCenter.default.removeObserver(editObserver)
            self.editObserver = nil
        }
        // The note went away: its list goes with it.
        guard window != nil else { outlinePanel?.close(); return }
        editGeneration += 1
        editObserver = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: textStorage, queue: .main) { [weak self] _ in
            self?.editGeneration += 1
            // Typed since the tap: the caret goes on with the words.
            if self?.textStorage.editedMask.contains(.editedCharacters) == true { self?.holdsCaret = false }
            self?.setNeedsLayout()
        }
    }

    // MARK: The page's height

    /// Styles and measures the note beyond the screen; nil in a view that
    /// shows a short text whole (a backlink's snippet).
    var fill: PageFill?

    /// The page is as tall as its text: what is laid out down to the last
    /// line on screen, and the paragraphs' own heights after it. TextKit's
    /// figure is a guess for all it has not laid out, and moves as it goes.
    override var contentSize: CGSize {
        get { super.contentSize }
        set {
            var size = newValue
            // UIKit sets the size first and then moves the offset with the
            // text, when the text above changed height: a page cut short in
            // between would stop that move. The layout pass after it (here
            // asked for) gives the page its end.
            if let height = pageHeight() {
                let floor = contentOffset.y + bounds.height - adjustedContentInset.bottom
                size.height = max(height, floor)
                if height < floor { setNeedsLayout() }
            }
            resize(size)
        }
    }

    private func pageHeight() -> CGFloat? {
        textEnd().map { ($0 + textContainerInset.top + textContainerInset.bottom).rounded(.up) }
    }

    private func resize(_ size: CGSize) {
        let old = super.contentSize
        guard size != old else { return }
        super.contentSize = size
        guard old.height != size.height else { return }
        ScrollProbe.log(String(format: "content_size %.0f -> %.0f offset=%.0f tracking=%d", old.height, size.height, contentOffset.y, isScrolling ? 1 : 0))
        // The footer moves to the new end.
        if footer != nil { setNeedsLayout() }
    }

    var isScrolling: Bool { isTracking || isDecelerating || isScrollAnimating }

    /// The page takes its height: paragraphs were measured, or UIKit's own
    /// moves are done.
    func heightsChanged() {
        if let height = pageHeight() { resize(CGSize(width: super.contentSize.width, height: height)) }
    }

    /// The characters on screen, and about `margin` more on each side; nil
    /// before the first layout.
    func textOnScreen(around margin: Int) -> NSRange? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return nil }
        let length = textStorage.length
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        guard start != NSNotFound, end != NSNotFound else { return nil }
        let from = min(max(0, start - margin), length)
        return NSRange(location: from, length: min(length, max(from, end + margin)) - from)
    }

    /// Where the text ends, in the text container. TextKit places a screen
    /// it jumped to by its own guess of what is above it: `drift` is how far
    /// that is from the paragraphs' heights, and the end moves with it.
    private func textEnd() -> CGFloat? {
        guard let fill else { return nil }
        // An empty page is one line tall. Without its own length the footer
        // stood at the page's end, which counts the footer's room: the two
        // moved each other for ever.
        guard textStorage.length > 0 else { return Tokens.prose(Tokens.bodySize).lineHeight }
        if let shown = textOnScreen(around: 0), shown.length > 0 {
            let end = NSMaxRange(shown)
            fill.measureEnd(after: end)
            if let bottom = end >= textStorage.length ? lastLineBottom() : laidOutBottom(before: end) {
                drift = bottom - fill.heights.above(end)
            }
        }
        return fill.heights.total + drift
    }

    private var drift: CGFloat = 0

    /// Text was styled off screen. UIKit takes any change of the text as
    /// typing and scrolls to the caret in the next layout: not for that one.
    var styledAway = false

    /// The key at work, until the layout that follows what it wrote. The
    /// scroll to the caret is for it then, also when that pass styles lines:
    /// UIKit asks once, and a letter typed on a page still styling left the
    /// caret off the screen. The keyboard may write a pass later than it asks.
    /// `none` comes first: it is what the zeros this view starts with mean
    /// (`ticks`), where an optional's would be its first case, a key at work.
    private enum Key { case none, coming, written }
    private var key = Key.none

    func keyComes() {
        key = .coming
        leftCaret.letGo()
    }

    /// The text has changed: by the key, if one is at work.
    func textWritten() {
        if key != .none { key = .written }
    }

    /// The editor has done what the key does, maybe nothing.
    func keyDone() {
        if key == .coming { key = .none }
    }

    /// The bottom of the paragraph that ends at `offset`, nil while it waits
    /// for its layout (its place reads zero until then).
    private func laidOutBottom(before offset: Int) -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let last = content.location(content.documentRange.location, offsetBy: offset - 1),
              let fragment = layout.textLayoutFragment(for: last), fragment.state == .layoutAvailable else { return nil }
        return fragment.layoutFragmentFrame.maxY
    }

    /// The bottom of the last line (an empty last line included), in the text
    /// container. The lines on screen are laid out first: TextKit keeps the
    /// old places of those under an edit until then.
    private func lastLineBottom() -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        if let shown = layout.textViewportLayoutController.viewportRange { layout.ensureLayout(for: shown) }
        var end: CGFloat?
        layout.enumerateTextLayoutFragments(from: content.documentRange.endLocation, options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            end = fragment.layoutFragmentFrame.minY + Self.bottom(of: fragment)
            return false
        }
        return end
    }

    /// A paragraph's height, the note's empty last line under it included.
    static func bottom(of fragment: NSTextLayoutFragment) -> CGFloat {
        fragment.emptyLastLine(height: MarkdownStyler.lineHeight)?.maxY ?? fragment.layoutFragmentFrame.height
    }

    override var contentOffset: CGPoint {
        didSet {
            guard ScrollProbe.on else { return }
            let delta = contentOffset.y - oldValue.y
            // A finger moves the page a few points a frame; a jump is a big
            // move nobody's finger made, or any move against the drag.
            if abs(delta) > 120 || (!isTracking && !isDecelerating && abs(delta) > 40) {
                ScrollProbe.log(String(format: "offset_jump %.0f -> %.0f tracking=%d decel=%d by=%@", oldValue.y, contentOffset.y, isTracking ? 1 : 0, isDecelerating ? 1 : 0, ScrollProbe.caller()))
            }
        }
    }

    override var textContainerInset: UIEdgeInsets {
        didSet { if oldValue != textContainerInset { ScrollProbe.log(String(format: "inset top %.0f -> %.0f bottom %.0f -> %.0f", oldValue.top, textContainerInset.top, oldValue.bottom, textContainerInset.bottom)) } }
    }

    /// What the header, footer and fields were last measured for, and what
    /// they were last placed for. A frame of scrolling changes neither, and a
    /// key only the second: measuring SwiftUI views on each of them dropped
    /// frames on a phone (bench/feedback/2026-12-09/scroll-jump).
    private struct ChromeKey: Equatable { let size: CGSize; let revision: Int }
    private struct PlaceKey: Equatable { let edits: Int; let content: CGFloat }
    private var chromeKey: ChromeKey?
    private var placeKey: PlaceKey?
    private var chromeRevision = 0
    /// The measured heights.
    private var headerHeight: CGFloat = 0
    private var fieldsHeight: CGFloat = 0
    private var footerHeight: CGFloat = 0

    /// Something above or below the text may have changed size (the header's
    /// fields, the backlinks, a picture, the title line): measure again on
    /// the next layout pass.
    func chromeChanged() {
        chromeRevision += 1
        setNeedsLayout()
    }

    /// "What’s on your mind?": where the first words will stand, after the
    /// starting bullet when there is one.
    var placeholderLabel: UILabel? { didSet { oldValue?.removeFromSuperview(); placeholderLabel.map(addSubview) } }

    /// The paragraph being said (`SpokenNote`), after the note's last line.
    var spoken: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            spoken.map(addSubview)
            placeholderLabel?.alpha = spoken == nil ? 1 : 0
            chromeChanged()
        }
    }
    var spokenHeight: CGFloat = 0 { didSet { if spokenHeight != oldValue { chromeChanged() } } }

    /// Puts `spoken` where its words will be written, on the note's empty last
    /// line or a block's gap under its words: where it ends.
    private func placeSpoken(under end: CGFloat, insets: UIEdgeInsets, width: CGFloat) -> CGFloat {
        guard let spoken else { return end }
        let top = textStorage.length == 0 ? insets.top : textStorage.string.hasSuffix("\n") ? end - MarkdownStyler.lineHeight : end + MarkdownStyler.blockGap
        let left = insets.left + textContainer.lineFragmentPadding
        spoken.frame = CGRect(x: left, y: top, width: max(0, width - left - insets.right - textContainer.lineFragmentPadding), height: spokenHeight)
        return spoken.frame.maxY
    }

    private func placePlaceholder() {
        guard let label = placeholderLabel, !label.isHidden else { return }
        let caret = caretRect(for: endOfDocument)
        let size = label.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        label.frame = CGRect(x: caret.minX, y: caret.midY - size.height / 2,
                             width: max(0, bounds.width - caret.minX - textContainerInset.right), height: size.height)
    }

    override func layoutSubviews() {
        let began = PerfBench.on ? DispatchTime.now().uptimeNanoseconds : 0
        defer { if PerfBench.on { Perf.shared.record("view_layout", ms: Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000) } }
        if !going { fill?.styleNear() }
        super.layoutSubviews()
        styledAway = false
        if key == .written { key = .none }
        heightsChanged()
        holdLanding()
        placePlaceholder()
        let width = bounds.width
        let key = ChromeKey(size: bounds.size, revision: chromeRevision)
        let measures = key != chromeKey
        if measures {
            chromeKey = key
            measureChrome(width: width)
        }
        // Scrolled up from a held page end: the held room goes as it leaves the screen.
        let released = footerHold > 0 && contentOffset.y + bounds.height - adjustedContentInset.bottom < footerHoldBase + footerHold - 1
        let place = PlaceKey(edits: editGeneration, content: contentSize.height)
        if measures || released || place != placeKey {
            placeKey = place
            placeChrome(width: width)
        }
        // Every frame, outside the key: the live cards follow the scroll
        // (made near the viewport, dropped past it).
        webEmbeds?.place()
        placeWideTables()
        onFollow?()
        followOutline()
        if let zoomBar {
            let size = zoomBar.sizeThatFits(CGSize(width: width - 2 * Tokens.space4, height: 44))
            // In the room kept for it under the header, then at the top of the screen as the page scrolls.
            let y = max(baseInsets.top + headerHeight, contentOffset.y + adjustedContentInset.top) + Tokens.space2
            zoomBar.frame = CGRect(x: Tokens.space4, y: y, width: min(size.width, width - 2 * Tokens.space4), height: Self.zoomBarHeight)
            bringSubviewToFront(zoomBar)
        }
        updateCaret()
        selectionDisplay.follow()
        updatePostRing()
        postWords?.place()
    }

    // MARK: Saved X posts

    /// The card of the post the selection is, in this view's coordinates.
    var selectedPost: (() -> CGRect?)?
    /// What VoiceOver can do with the selected post.
    enum PostAction { case open, editText }
    var onPostAction: ((PostAction) -> Void)?
    /// What VoiceOver can do with the posts on the screen.
    var postActions: (() -> [UIAccessibilityCustomAction])?
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { (super.accessibilityCustomActions ?? []) + (postActions?() ?? []) }
        set { super.accessibilityCustomActions = newValue }
    }
    /// Where a finger came down on the text; nil when it left or moved away.
    var onTouch: ((CGPoint?) -> Void)?
    /// Before words go in over the selection with no question to the delegate:
    /// the keyboard composes, or dictation and AutoFill write.
    var willInsert: (() -> Void)?
    /// A post's words open for editing in its card.
    var postWords: PostWords?
    private var postRing: UIView?
    var wearsPostRing: Bool { postRing != nil }
    /// While the post is lifted: the ring is no part of the block in hand.
    var hidesPostRing = false { didSet { postRing?.isHidden = hidesPostRing } }

    /// The selected post wears the ring a selected picture has on the Mac, in
    /// place of UIKit's tint and handles (`selectionRects` gives it none).
    func updatePostRing() {
        guard isFirstResponder, selectedRange.length > 0, let card = selectedPost?() else {
            guard postRing != nil else { return }
            postRing?.removeFromSuperview()
            postRing = nil
            return
        }
        let ring = postRing ?? UIView()
        if ring.superview == nil {
            ring.isUserInteractionEnabled = false
            ring.layer.borderWidth = 2
            ring.layer.cornerRadius = Tokens.radiusXl + 2
            ring.layer.cornerCurve = .continuous
            ring.isAccessibilityElement = true
            ring.accessibilityLabel = "Post selected"
            ring.accessibilityIdentifier = "selected-post"
            ring.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "Open on X") { [weak self] _ in self?.onPostAction?(.open) != nil },
                UIAccessibilityCustomAction(name: "Edit text") { [weak self] _ in self?.onPostAction?(.editText) != nil },
            ]
            addSubview(ring)
            postRing = ring
        }
        ring.layer.borderColor = Tokens.accent.resolvedColor(with: traitCollection).cgColor
        let frame = card.insetBy(dx: -2, dy: -2)
        if ring.frame != frame { ring.frame = frame }
        ring.isHidden = hidesPostRing
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        willInsert?()
        // Words composed over several cells take the place of theirs, and leave the pipes.
        if markedTextRange == nil, let cleared = TableKeys.clearing(self.selectedRange, in: textStorage.mutableString) {
            edit(cleared.range, cleared.text, selecting: NSRange(location: cleared.caret, length: 0))
        }
        super.setMarkedText(markedText, selectedRange: selectedRange)
    }

    override func insertText(_ text: String) {
        willInsert?()
        super.insertText(text)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if touches.count == 1, let touch = touches.first { onTouch?(touch.location(in: self)) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
        if isDragging { onTouch?(nil) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        onTouch?(nil)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        onTouch?(nil)
    }

    /// Keeps UIKit's drawn selection and caret on their words as the page restyles
    /// and lays out around it.
    private(set) lazy var selectionDisplay = SelectionDisplay(view: self)

    /// Room kept under the footer after it shrank, and the page's length without it.
    private var footerHold: CGFloat = 0
    private var footerHoldBase: CGFloat = 0
    /// Added below the page by `raise`.
    private var raisedRoom: CGFloat = 0

    /// The header, the fields and the footer measured, and the text's width.
    private func measureChrome(width: CGFloat) {
        let text = textContainer.size.width - 2 * textContainer.lineFragmentPadding
        if text > 0, text != textWidth {
            let resized = textWidth != nil
            textWidth = text
            onTextWidth?(text)
            if resized {
                fill?.widthChanged()
                // Every line wrapped anew: the caret's line has moved.
                if caretOnScreenBeforeResize || isFirstResponder {
                    caretOnScreenBeforeResize = false
                    DispatchQueue.main.async { [weak self] in self?.revealCaret(afterResize: true) }
                }
            }
        }
        let room = CGSize(width: width, height: .greatestFiniteMagnitude)
        headerHeight = header?.sizeThatFits(room).height ?? 0
        footerHeight = footer?.sizeThatFits(room).height ?? 0
        fieldsHeight = belowTitle?.sizeThatFits(room).height ?? 0
        guard header != nil else { return }
        // The header and the fields under the title can settle late, and the
        // text starts below them.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let late = [(self.header, self.headerHeight), (self.belowTitle, self.fieldsHeight)].contains { view, height in
                view.map { abs($0.sizeThatFits(room).height - height) > 0.5 } ?? false
            }
            if late { self.chromeChanged() }
        }
    }

    /// The header and footer placed, the text's insets made room for them,
    /// and the fields' room under the title.
    private func placeChrome(width: CGFloat) {
        var insets = baseInsets
        insets.right += selectionGutter
        if let header {
            header.frame = CGRect(x: 0, y: baseInsets.top, width: width, height: headerHeight)
            insets.top += headerHeight
        }
        // The zoomed block starts under the bar, not behind it.
        if zoomBar != nil { insets.top += Self.zoomBarHeight + 2 * Tokens.space2 }
        if let footer {
            let laidOut = textEnd().map { $0 + insets.top }
            // The fields' room is the title's spacing, which TextKit leaves out
            // when the title is the note's last line: the footer clears them too.
            let fieldsEnd = fieldsTop.map { $0 + fieldsHeight + Tokens.space4 } ?? 0
            let wordsEnd = laidOut.map { placeSpoken(under: $0, insets: insets, width: width) }
            let textEnd = max(wordsEnd.map { $0 + Tokens.space4 } ?? contentSize.height, insets.top + max(bodyMinHeight, fieldsEnd))
            footer.frame = CGRect(x: 0, y: textEnd, width: width, height: footerHeight)
            // A section folding under "On this day" shortens the page: held
            // at its length while the page shows its end, so the header stays
            // under the finger instead of the page clamping down by the
            // folded rows (as Tauri's page does). Scrolling up gives it back.
            let contentEnd = textEnd + footerHeight + insets.bottom
            footerHoldBase = contentEnd
            footerHold = max(0, contentOffset.y + bounds.height - adjustedContentInset.bottom - contentEnd)
            // The page ends below the footer: the room between the last line
            // and the footer (the gap, or the body's least height on a short
            // day) counts too, or the end of "On this day" stayed under the
            // tab bar by that much.
            let gap = laidOut.map { max(0, textEnd - $0) } ?? 0
            insets.bottom += gap + footerHeight + footerHold
        }
        if textContainerInset != insets { textContainerInset = insets }
        placeBelowTitle(width: width)
        onChromeLaidOut?()
    }

    /// Where the fields start in the text, right under the title's own lines;
    /// nil with no title or no field, or zoomed into a block.
    private var fieldsTop: CGFloat? {
        guard zoomBar == nil, let titleLine, belowTitle != nil, fieldsHeight > 0 else { return nil }
        // From the note's top: the title keeps its old place until what is
        // over it is laid out.
        if let layout = textLayoutManager, let content = layout.textContentManager,
           let end = content.location(content.documentRange.location, offsetBy: NSMaxRange(titleLine)),
           let above = NSTextRange(location: content.documentRange.location, end: end) { layout.ensureLayout(for: above) }
        return lineBottom(titleLine)
    }

    /// Places `belowTitle` under the title line and asks for that much room
    /// there (`makeTitleRoom`: the title's spacing after).
    private func placeBelowTitle(width: CGFloat) {
        guard let belowTitle else { return }
        var room: CGFloat = 0
        if let fieldsTop {
            // On whole pixels: a fraction off each pass would restyle the
            // title and move the note under it every time.
            let scale = max(1, traitCollection.displayScale)
            room = (fieldsHeight * scale).rounded() / scale
            belowTitle.frame = CGRect(x: 0, y: textContainerInset.top + fieldsTop, width: width, height: room)
        }
        belowTitle.isHidden = room == 0
        if room != titleRoom {
            titleRoom = room
            chromeChanged()
            // On the next turn, not inside the layout pass asking.
            DispatchQueue.main.async { [weak self] in self?.makeTitleRoom() }
        }
    }

    /// The room asked under the title line, the one it has, and who makes it
    /// (the styler).
    private var titleRoom: CGFloat = 0
    private var titleRoomMade: CGFloat = 0
    var onTitleRoom: ((CGFloat) -> Void)?

    /// Gives the title line the room asked, and settles the body after it
    /// before the next interaction asks TextKit for line positions.
    func makeTitleRoom() {
        guard titleRoom != titleRoomMade else { return }
        titleRoomMade = titleRoom
        // Not typing: UIKit is not to go to the caret for it.
        styledAway = true
        onTitleRoom?(titleRoom)
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// The room the header and the fields take over the text.
    var roomOverText: CGFloat { headerHeight + titleRoom }

    // MARK: Folding a section (`PageFold`)

    var foldStart: PageFoldStart?
    /// Made on first use: a stored value would be left zeroed (see `turns`).
    lazy var foldMotion = FoldMotion()
    /// The lines leaving past the screen's foot while a section opens.
    var foldTail: UIView?

    /// Where the lines laid out on screen end on the page; nil once they
    /// reach the note's own end.
    var laidOutFoot: CGFloat? {
        guard let shown = textOnScreen(around: 0), shown.length > 0, NSMaxRange(shown) < textStorage.length else { return nil }
        return laidOutBottom(before: NSMaxRange(shown)).map { $0 + textContainerInset.top }
    }

    /// Where the words of the line holding `range` are, in view coordinates:
    /// their box, the middle of the letters in their first row and in their
    /// last, and where that one ends (after the chevron of a heading that
    /// folds). Past the screen TextKit reads zero or guesses: the paragraphs'
    /// own heights say where.
    func words(of range: NSRange) -> (box: CGRect, firstMidY: CGFloat, lastMidY: CGFloat, end: CGFloat)? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        let shown = textOnScreen(around: 0).map { NSLocationInRange(range.location, $0) } ?? false
        let top = shown ? nil : fill.map { $0.heights.above(range.location) + drift }
        var found: (CGRect, CGFloat, CGFloat, CGFloat)?
        manager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let origin = CGPoint(x: fragment.layoutFragmentFrame.minX + textContainerInset.left, y: (top ?? fragment.layoutFragmentFrame.minY) + textContainerInset.top)
            if let row = fragment as? MarkerFragment, let cells = row.card?.cells, let corner = row.cellsOrigin {
                // A table's row drawn in cells: their words, not its folded line.
                let boxes = cells.letterRects(of: NSRange(location: 0, length: range.length)).map { $0.offsetBy(dx: origin.x + corner.x, dy: origin.y + corner.y) }
                // A row with no words still has its room: a table can start with an empty header.
                let room = CGRect(x: origin.x + corner.x, y: origin.y + corner.y, width: 0, height: cells.height)
                let first = boxes.first ?? room, last = boxes.last ?? room
                found = (boxes.dropFirst().reduce(first) { $0.union($1) }, first.midY, last.midY, last.maxX)
                return false
            }
            let rows = fragment.ownLines
            guard let first = rows.first, let last = rows.last else { return false }
            let end = (fragment as? MarkerFragment)?.foldFrame?.maxX ?? last.typographicBounds.maxX
            let box = rows.dropFirst().reduce(first.typographicBounds) { $0.union($1.typographicBounds) }.offsetBy(dx: origin.x, dy: origin.y)
            // A first row as tall as a picture has its middle at its top.
            let head = first.typographicBounds
            let firstMidY = first.lettersDrop.map { head.midY + $0 } ?? head.minY + AgentInkMark.side / 2
            found = (box, firstMidY + origin.y, last.lettersMidY + origin.y, end + origin.x)
            return false
        }
        return found
    }

    /// Lays out the lines on screen now. Restyled, they wait for the next pass
    /// and their place reads zero until then: a mark stood over the title.
    func layOutShown() {
        textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    /// Where the laid-out line holding `range` ends, in the text container.
    private func lineBottom(_ range: NSRange) -> CGFloat? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        var bottom: CGFloat?
        manager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            // The title's line, without the room left under it.
            bottom = fragment.layoutFragmentFrame.minY + (fragment.ownLines.last.map { $0.typographicBounds.maxY } ?? fragment.layoutFragmentFrame.height)
            return false
        }
        return bottom
    }

    // MARK: Smooth caret

    /// The gliding caret (Settings, Writing): set when the note opens with
    /// Smooth caret animation on. The system caret is then masked out.
    private(set) var smoothCaret: SmoothCaretView?

    func useSmoothCaret(_ on: Bool) {
        guard on != (smoothCaret != nil) else { return }
        if on {
            let caret = SmoothCaretView()
            addSubview(caret)
            smoothCaret = caret
        } else {
            smoothCaret?.removeFromSuperview()
            smoothCaret = nil
            selectionDisplay.maskCaret(false)
        }
        updateCaret()
    }

    /// Puts the gliding caret on the selection's caret, or hides it when
    /// there is a range or no focus.
    func updateCaret() {
        guard let caret = smoothCaret else { return }
        guard isFirstResponder, selectedRange.length == 0, let position = selectedTextRange?.start else {
            caret.hide()
            return
        }
        // UIKit's caret stays when it can't be masked, rather than two show.
        guard selectionDisplay.maskCaret(true) else { caret.hide(); return }
        let rect = caretRect(for: position)
        guard rect.height > 0, rect.minX.isFinite, rect.minY.isFinite else { caret.hide(); return }
        bringSubviewToFront(caret)
        caret.move(to: CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 2), height: rect.height))
    }

    /// A touch in the room between two blocks belongs to the nearer one, a
    /// card counting from edge to edge. UIKit gives some of it (the last
    /// points under an X post's card) to the note's end or to the next card.
    override func closestPosition(to point: CGPoint) -> UITextPosition? {
        if let twice = placeTappedTwice(point) { return twice }
        // On a table row whose words wrap, the words drawn there.
        if let cell = placeInCells(at: point) { return cell }
        let position = super.closestPosition(to: point)
        if let position, let cell = placeInRow(position, at: point) { return cell }
        guard let position, let near = nearestRow(to: point.y) else { return position }
        let answer = offset(from: beginningOfDocument, to: position)
        let atEnd = answer == textStorage.length && near.distance > 0
        guard !near.underNote, atEnd || near.inCard || isInCard(answer), !NSLocationInRange(answer, near.paragraph) else { return position }
        if let there = super.closestPosition(to: CGPoint(x: point.x, y: near.y)),
           NSLocationInRange(offset(from: beginningOfDocument, to: there), near.paragraph) { return there }
        // UIKit can miss a line it is asked for right after the text rewraps.
        let text = textStorage.string as NSString, end = NSMaxRange(near.paragraph)
        let ended = end > near.paragraph.location && text.character(at: end - 1) == 10
        return self.position(from: beginningOfDocument, offset: ended ? end - 1 : end) ?? position
    }

    /// The line on screen nearest to a height: its middle, how far it (or its
    /// card) is, its paragraph, whether that is in a card, and whether the
    /// height is on the page under the note's last block.
    private struct NearestRow {
        let y, distance: CGFloat
        let paragraph: NSRange
        let inCard, underNote: Bool
    }

    private func isInCard(_ offset: Int) -> Bool {
        guard offset < textStorage.length else { return false }
        return (textStorage.attribute(.koreCard, at: offset, effectiveRange: nil) as? CardPart)?.filled == true
    }

    private func nearestRow(to y: CGFloat) -> NearestRow? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        var start = layout.textViewportLayoutController.viewportRange?.location ?? layout.documentRange.location
        // A viewport that has not followed the page yet starts below the touch.
        if let first = layout.textLayoutFragment(for: start), first.layoutFragmentFrame.minY + textContainerInset.top > y { start = layout.documentRange.location }
        let away = { (top: CGFloat, bottom: CGFloat) in max(top - y, y - bottom, 0) }
        var nearest: (fragment: NSTextLayoutFragment, row: CGFloat, distance: CGFloat, inCard: Bool)?
        // Up to the touch only. A line that lost its layout has no rows to be near.
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let top = fragment.layoutFragmentFrame.minY + textContainerInset.top
            let marker = fragment as? MarkerFragment, card = marker?.card.flatMap { $0.filled ? $0 : nil }
            let rows = (card == nil ? fragment.textLineFragments[...] : marker?.ownLines ?? []).map { $0.typographicBounds.offsetBy(dx: 0, dy: top) }
            guard let row = rows.min(by: { away($0.minY, $0.maxY) < away($1.minY, $1.maxY) }) else { return true }
            var distance = away(row.minY, row.maxY)
            if let marker, let card { distance = away(top + (card.first ? card.marginAbove : 0), top + marker.cardHeight(card)) }
            if distance < nearest?.distance ?? .infinity { nearest = (fragment, row.midY, distance, card != nil) }
            return top < y
        }
        guard let nearest else { return nil }
        let range = nearest.fragment.rangeInElement, from = content.offset(from: content.documentRange.location, to: range.location)
        return NearestRow(y: nearest.row, distance: nearest.distance,
                          paragraph: NSRange(location: from, length: content.offset(from: range.location, to: range.endLocation)),
                          inCard: nearest.inCard,
                          underNote: nearest.distance > 0 && y > nearest.row && range.endLocation.compare(layout.documentRange.endLocation) == .orderedSame)
    }

    override func firstRect(for range: UITextRange) -> CGRect { firstRectInCells(range) ?? super.firstRect(for: range) }

    /// The caret is the text's height, as WebKit draws it on Tauri: a line
    /// taller than its font (the 1.5 prose line) keeps its extra room above
    /// the glyphs, out of the caret.
    override func caretRect(for position: UITextPosition) -> CGRect {
        var rect = super.caretRect(for: position)
        let offset = self.offset(from: beginningOfDocument, to: position)
        if let inCell = caretInCells(at: offset, width: rect.width) { return inCell }
        // The empty line after the final newline: TextKit draws it with the
        // last paragraph's look (a list's indent, or a collapsed blank line's
        // height), but what is typed there is plain text (the typing attributes
        // are the body's). The caret stands where that text will: the body's
        // height at the paragraph keyline, on the line's foot.
        if offset == textStorage.length, offset > 0, (textStorage.string as NSString).character(at: offset - 1) == 10 {
            // The body face itself: the typing attributes can still hold a
            // collapsed blank line's 2 pt font until the selection settles.
            let height = Tokens.prose(Tokens.bodySize).lineHeight
            let top = (emptyLastLineBottom() ?? rect.maxY) - height
            return CGRect(x: textContainerInset.left + textContainer.lineFragmentPadding, y: top, width: rect.width, height: height)
        }
        let height = lettersFont(at: offset)?.lineHeight ?? rect.height
        if rect.height > height + 1 {
            rect.origin.y = rect.maxY - height
            rect.size.height = height
        }
        // TextKit stands a caret halfway through the kern of the character
        // before it. A collapsed marker's kern is minus its width, which put
        // the caret on the first letter: it belongs where that letter starts.
        if offset > 0, offset <= textStorage.length,
           let kern = textStorage.attribute(.kern, at: offset - 1, effectiveRange: nil) as? CGFloat, abs(kern) > 1,
           // A table's hidden pipe has the room up to the next cell.
           kern < 0 || tableLine(at: offset) != nil && (textStorage.attribute(.font, at: offset - 1, effectiveRange: nil) as? UIFont)?.pointSize ?? 99 <= 1 {
            rect.origin.x += kern / 2
        }
        return rect
    }

    /// The font of the letters a caret stands with: the next letter's, and at a
    /// line's end the tallest in that line, so a small footnote or code word
    /// there doesn't shrink it. The break only counts on a line with no letters:
    /// it keeps the body's font, which gave a heading a caret of another height
    /// after its last letter. A hidden marker's collapsed font says nothing:
    /// what is typed next then.
    private func lettersFont(at offset: Int) -> UIFont? {
        let text = textStorage.string as NSString
        let next = offset < text.length ? textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont : nil
        var tallest: UIFont?
        if offset == text.length || text.character(at: offset) == 10 {
            let start = text.lineRange(for: NSRange(location: offset, length: 0)).location
            textStorage.enumerateAttribute(.font, in: NSRange(location: start, length: offset - start)) { value, _, _ in
                guard let font = value as? UIFont, font.pointSize > 1, font.lineHeight > tallest?.lineHeight ?? 0 else { return }
                tallest = font
            }
        }
        let typed = typingAttributes[.font] as? UIFont
        return tallest ?? [next, typed].compactMap { $0 }.first { $0.pointSize > 1 } ?? typed.map { _ in Tokens.prose(Tokens.bodySize) }
    }

    /// The tint and handles of a selection start and end where the caret
    /// would stand (`SelectionDisplay.onCaretEdges`), and each line between
    /// starts at its words (`fromFirstLetters`), one tint with no seam
    /// (`seamless`). The selection itself (`selection(drawnBy:)`) moves off the
    /// letters' ink for its handles (`handleEdges`) and has its lines near the
    /// screen alone (`nearScreen`); a found word's wash or a held link's glow
    /// has all of its own. A post selected whole has none: with no rects UIKit
    /// draws neither tint nor handles, and its ring stands for them.
    override func selectionRects(for asked: UITextRange) -> [UITextSelectionRect] {
        guard !asked.isEmpty else { return super.selectionRects(for: asked) }
        let selected = selection(drawnBy: asked), range = selected ?? asked
        if selected != nil, selectedPost?() != nil { return [] }
        var (start, end) = (caretRect(for: range.start), caretRect(for: range.end))
        var near = range
        if selected != nil {
            (start, end) = handleEdges(for: range, start: start, end: end)
            near = nearScreen(range)
        }
        let rects = overCells(fromFirstLetters(SelectionDisplay.onCaretEdges(super.selectionRects(for: near), start: start, end: end), start: start), for: near)
        return withFarEnds(seamless(rects), of: range, near: near, start: start, end: end)
    }

    /// Where a finger last came down on the text itself, and when; nil once
    /// a hardware key was pressed.
    private var touch: (point: CGPoint, time: CFTimeInterval)?

    /// The first of two quick touches and the letter it came down on. A class:
    /// an optional tuple starts here as zeros, which is a tap and not nil.
    private final class FirstTap {
        let point: CGPoint
        let offset: Int
        /// The `^id` its line kept out of sight when the finger came down: the
        /// caret's own line shows it.
        let hiddenID: NSRange?
        var time: TimeInterval
        var isTwice = false

        init(point: CGPoint, offset: Int, hiddenID: NSRange?, time: TimeInterval) {
            self.point = point
            self.offset = offset
            self.hiddenID = hiddenID
            self.time = time
        }
    }

    private var firstTap: FirstTap?

    /// The first tap opens the line's Markdown, which moves its words under the
    /// finger: a second one there is still for the word the first one was on.
    private func keepPlace(of point: CGPoint, at time: TimeInterval, onText: Bool) {
        // Asked more than once for the same touch.
        if let firstTap, firstTap.time == time { return }
        if onText, let first = firstTap, time - first.time < 0.5, near(first.point, point) {
            first.time = time
            first.isTwice = true
            return
        }
        firstTap = nil
        guard onText, let place = closestPosition(to: point) else { return }
        let at = offset(from: beginningOfDocument, to: place)
        let hiddenID = NoteLine(at: at, in: textStorage.string as NSString).id.flatMap { isHidden($0) ? $0 : nil }
        firstTap = FirstTap(point: point, offset: at, hiddenID: hiddenID, time: time)
    }

    private func placeTappedTwice(_ point: CGPoint) -> UITextPosition? {
        guard let firstTap, firstTap.isTwice, near(firstTap.point, point), firstTap.offset <= textStorage.length else { return nil }
        return position(from: beginningOfDocument, offset: firstTap.offset)
    }

    private func near(_ one: CGPoint, _ other: CGPoint) -> Bool { hypot(one.x - other.x, one.y - other.y) < 24 }

    /// A finger came down on the text just now: a move of the caret is its own.
    var isTapped: Bool { touch.map { CACurrentMediaTime() - $0.time < 0.6 } ?? false }

    /// The place the tap under way puts the caret, as UIKit does: the end of
    /// the word under it (its start, on its first letter), else the closest
    /// place to it.
    private func tapPosition() -> UITextPosition? {
        guard let touch, isTapped, let found = closestPosition(to: touch.point) else { return nil }
        let closest = outOfMarker(found) ?? found
        guard let word = tokenizer.rangeEnclosingPosition(closest, with: .word, inDirection: .storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(closest, with: .word, inDirection: .storage(.backward)) else { return closest }
        return offset(from: word.start, to: closest) <= 1 ? word.start : word.end
    }

    /// The first of the line's words when `place` is in a marker out of sight
    /// before them, where no finger puts the caret, as on the Mac: a letter
    /// written before the hidden `# ` of a title makes it plain text. Nil
    /// elsewhere; the caret's own line shows its marker, text like any other.
    private func outOfMarker(_ place: UITextPosition) -> UITextPosition? {
        let at = offset(from: beginningOfDocument, to: place)
        let line = NoteLine(at: at, in: textStorage.string as NSString), start = line.range.location
        guard at < line.words, isHidden(NSRange(location: start, length: line.words - start)) else { return nil }
        return position(from: beginningOfDocument, offset: line.words)
    }

    /// The end of the line a finger came down past, when `place` is the next
    /// block's first word: UIKit goes to a word's edge, and from the marks a line
    /// ends with, out of sight (`==`, `]]`), the nearest one is there. Nil elsewhere.
    private func backToTappedLine(_ place: UITextPosition) -> UITextPosition? {
        guard let touch, isTapped, let found = closestPosition(to: touch.point) else { return nil }
        let text = textStorage.string as NSString, from = offset(from: beginningOfDocument, to: found), to = offset(from: beginningOfDocument, to: place)
        let line = NoteLine(at: from, in: text), next = NoteLine(at: to, in: text), end = NSMaxRange(line.range)
        let words = position(from: beginningOfDocument, offset: line.wordsEnd)
        // Nor does it stop in the `^id` that was out of sight past the words.
        if let hiddenID = firstTap?.hiddenID, hiddenID == line.id, to > line.wordsEnd, to <= line.end { return words }
        guard line.wordsEnd > line.words, from <= line.end, next.range.location >= end, to <= next.words,
              BlockGaps.isBlank(text, NSRange(location: end, length: next.range.location - end)),
              from == line.end || isHidden(NSRange(location: from, length: line.end - from)) else { return nil }
        return words
    }

    /// The place in the cell a finger came down on, when `place` is in none of
    /// its words: UIKit goes to a word's edge, and past a pipe out of sight is
    /// another cell's. Nil elsewhere.
    private func backToTappedCell(_ place: UITextPosition) -> UITextPosition? {
        guard let touch, isTapped, let found = closestPosition(to: touch.point) else { return nil }
        let from = offset(from: beginningOfDocument, to: found), to = offset(from: beginningOfDocument, to: place)
        guard let line = tableLine(at: from), let words = cellsOnLine(line, caret: nil)?.last(where: { $0.cell.location <= from })?.words else { return nil }
        return to >= words.location && to <= NSMaxRange(words) ? position(from: beginningOfDocument, offset: outOfMarks(to)) : found
    }

    /// The note took the focus and no finger came down since. Once focused,
    /// TextKit finds every point at the end of the note until it lays its
    /// viewport out again: a double tap whose second touch came before that
    /// selected the note's last word. The next touch lays it out, so the focus
    /// itself pays nothing (the first tap's place is held, see `holdsCaret`).
    private var focusedSinceTouch = false

    /// The caret stays where the tap that opened the note for editing put it,
    /// until the person or the app does something: a new touch, a key, the
    /// keyboard's trackpad, a change to the text, the app's own move, or the
    /// keyboard going away. Never by the clock: UIKit's late placements come
    /// as late as the keyboard is slow.
    private var holdsCaret = false

    /// The app's own moves always count.
    override var selectedRange: NSRange {
        get { super.selectedRange }
        set {
            holdsCaret = false
            arrow = nil
            super.selectedRange = newValue
        }
    }

    /// The arrow a hardware keyboard sent last, held or not: UIKit moves the
    /// caret for it later, and tells nobody why it moved.
    var arrow: Arrow?
    /// The column that up and down keep.
    var keptColumn: KeptColumn?

    /// So do a hardware keyboard's.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        keyMoves()
        arrow = Arrow(presses.first?.key, from: selectedRange)
        super.pressesBegan(presses, with: event)
    }

    private func keyMoves() {
        holdsCaret = false
        leftCaret.letGo()
        touch = nil
    }

    /// And the keyboard's trackpad, a long press on its space bar.
    override func beginFloatingCursor(at point: CGPoint) {
        holdsCaret = false
        super.beginFloatingCursor(at: point)
    }

    /// UIKit places the caret again once the keyboard's focus is taken, up
    /// to twice: where it finds the tap now that the line shows its Markdown
    /// (another word's end), or at the end of the note. The hold refuses both.
    override var selectedTextRange: UITextRange? {
        get { super.selectedTextRange }
        set {
            if let newValue, newValue.isEmpty {
                if holdsCaret { return }
                if touch != nil, let words = backToTappedCell(newValue.start) ?? backToTappedLine(newValue.start) ?? outOfMarker(newValue.start) {
                    super.selectedTextRange = textRange(from: words, to: words)
                    return
                }
            }
            super.selectedTextRange = newValue
        }
    }

    override func becomeFirstResponder() -> Bool {
        PerfBench.enter()
        // UIKit focuses the note on the tap and moves the selection to it
        // only once no second tap came: the caret drew where the note was
        // last left, then jumped under the finger. The selection goes there first.
        if !isFirstResponder, !UIAccessibility.isVoiceOverRunning, let place = tapPosition() {
            super.selectedTextRange = textRange(from: place, to: place)
            holdsCaret = true
        }
        // The page scrolls to the caret: that text has its style first.
        fill?.style(around: selectedRange)
        if let bar = takeBar?(), bar !== inputAccessoryView { inputAccessoryView = bar }
        PerfBench.leave()
        let became = super.becomeFirstResponder()
        PerfBench.enter()
        defer { PerfBench.leave() }
        if became { focusedSinceTouch = true }
        // The tap's place went in before the note had the focus, when the
        // editor does not yet step the caret over a hidden list marker.
        if became, holdsCaret {
            delegate?.textViewDidChangeSelection?(self)
            holdsCaret = true
        }
        updateCaret()
        followOutline()
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { holdsCaret = false }
        updateCaret()
        followOutline()
        return resigned
    }

    /// The final empty line's bottom in view coordinates.
    private func emptyLastLineBottom() -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        var bottom: CGFloat?
        layout.enumerateTextLayoutFragments(from: content.documentRange.endLocation, options: [.reverse, .ensuresExtraLineFragment]) { fragment in
            bottom = fragment.emptyLastLine(height: MarkdownStyler.lineHeight).map { fragment.layoutFragmentFrame.minY + $0.maxY + textContainerInset.top }
            return false
        }
        return bottom
    }

    // MARK: Going to a place

    /// Scrolls just enough that the caret's line, with a little room around
    /// it, sits in the visible page. Edits that replace the text themselves
    /// (a list carried on with Return, a removed marker) skip UIKit's own
    /// caret scrolling, which also measures before the new line is laid out.
    func revealCaret(afterResize: Bool = false) {
        ScrollProbe.log("asked_caret resize=\(afterResize) \(ScrollProbe.state) by=\(ScrollProbe.caller())")
        setNeedsLayout()
        layoutIfNeeded()
        guard let end = selectedTextRange?.end else { return }
        let at = offset(from: beginningOfDocument, to: end)
        // After a reflow, settle the short stretch above a nearby caret
        // before scrolling. For a distant one keep the work viewport-sized.
        if afterResize, at <= 2 * MarkdownStyler.slice,
           let layout = textLayoutManager, let content = layout.textContentManager,
           let to = content.location(content.documentRange.location, offsetBy: at),
           let prefix = NSTextRange(location: content.documentRange.location, end: to) {
            fill?.style(around: NSRange(location: 0, length: at))
            layout.ensureLayout(for: prefix)
        }
        _ = goNear(at)
        bring(caretRect(for: end).insetBy(dx: 0, dy: -Tokens.space2), animated: false)
    }

    /// The first paragraph on screen, and where its top sits in the page.
    struct Place { var offset: Int; let y: CGFloat }

    func place() -> Place? {
        if viewportLags { layOutShown() }
        guard let layout = textLayoutManager, let content = layout.textContentManager, let shown = textOnScreen(around: 0),
              let start = content.location(content.documentRange.location, offsetBy: shown.location) else { return nil }
        let top = contentOffset.y + adjustedContentInset.top - textContainerInset.top
        var place: Place?
        layout.enumerateTextLayoutFragments(from: start, options: []) { fragment in
            guard fragment.layoutFragmentFrame.maxY > top else { return true }
            place = Place(offset: content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location), y: fragment.layoutFragmentFrame.minY - top)
            return false
        }
        return place
    }

    /// Where a jump far down the note landed, until the reader scrolls or
    /// types. TextKit goes on guessing the height of what is above, and UIKit
    /// moves the page along only about right: the line ended up to a third of
    /// a screen away. `length` is the text's then: zero, as every stored
    /// property here starts, is no landing.
    private var landing: (place: Place, length: Int)?

    /// Keeps the paragraph at `offset` where the jump just put it. A page not
    /// yet as long as its text stops the jump short, the paragraph still below
    /// the screen: it comes near the top once the page has grown.
    private func hold(_ offset: Int) {
        guard let top = paragraphTop(offset) else { return }
        let y = top - contentOffset.y - adjustedContentInset.top
        let page = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        landing = (Place(offset: offset, y: y < page ? y : Tokens.space4), textStorage.length)
    }

    private func holdLanding() {
        guard !going, let (place, length) = landing else { return }
        // A finger down since before the jump (a swipe back) scrolls nothing.
        let scrolls = isDragging || isDecelerating || isScrollAnimating
        guard length > 0, length == textStorage.length, !scrolls, let top = paragraphTop(place.offset) else { landing = nil; return }
        let y = clamped(top - place.y - adjustedContentInset.top)
        guard abs(y - contentOffset.y) > 1 else { return }
        super.setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false)
        layOutAgainSoon()
    }

    /// TextKit lays out the screen it was just taken to after this pass, and
    /// can move its text again: the next pass looks once more.
    func layOutAgainSoon() {
        DispatchQueue.main.async { [weak self] in self?.setNeedsLayout() }
    }

    /// The app's own scrolls and UIKit's to the caret end the hold.
    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        landing = nil
        super.setContentOffset(contentOffset, animated: animated)
    }

    /// Scrolls so the paragraph at `place` sits where it did. Text far away
    /// is only guessed at until the page is there: each round lays out where
    /// it landed and corrects, and two or three are enough.
    func go(to place: Place) {
        let offset = min(place.offset, textStorage.length)
        fill?.style(around: NSRange(location: offset, length: 0))
        going = true
        defer { going = false }
        // The text just changed asks for the caret's scroll: let go of here.
        layoutIfNeeded()
        for _ in 0..<6 {
            guard let top = paragraphTop(offset) else { return }
            let y = clamped(top - place.y - adjustedContentInset.top)
            if abs(y - contentOffset.y) < 0.5 { return }
            setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false)
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    /// Where the reader was before the page showed something else or its lines
    /// changed, held while the lines above come back to their heights.
    func goBack(to place: Place) {
        go(to: place)
        landing = (place, textStorage.length)
    }

    /// Changes lines within themselves (a step in or out) while the page stays
    /// where it is read. Its top line is kept by number: the storage's string
    /// is the live one, no copy of the text before the change.
    func keepingPlace(_ change: () -> Void) {
        let shown = place()
        let line = shown.map { (textStorage.string as NSString).lineIndex(at: $0.offset) }
        going = true
        defer { going = false }
        change()
        if let shown, let line { goBack(to: Place(offset: (textStorage.string as NSString).lineStart(line), y: shown.y)) }
    }

    /// Makes the way to `offset` safe to scroll. A screen or two away, the
    /// text in between is laid out, so it holds still under a smooth scroll.
    /// Further, the page goes straight there, its paragraph `y` from the top:
    /// true then, with nothing left to animate. `straight` goes there from
    /// any distance.
    private func goNear(_ offset: Int, y: CGFloat? = nil, straight: Bool = false) -> Bool {
        fill?.style(around: NSRange(location: offset, length: 0))
        layoutIfNeeded()
        guard let shown = textOnScreen(around: 0), let top = paragraphTop(offset) else { return false }
        let visible = bounds.height - adjustedContentInset.top
        let distance = top - contentOffset.y - adjustedContentInset.top
        guard straight || distance < -visible || distance > 2 * visible else {
            let way = NSUnionRange(shown, NSRange(location: min(offset, textStorage.length), length: 0))
            if let layout = textLayoutManager, let content = layout.textContentManager,
               let start = content.location(content.documentRange.location, offsetBy: way.location),
               let end = content.location(start, offsetBy: way.length), let range = NSTextRange(location: start, end: end) {
                layout.ensureLayout(for: range)
            }
            return false
        }
        go(to: Place(offset: offset, y: y ?? visible / 3))
        return true
    }

    /// The page is on its way to a place (`go`), or stays at one while its
    /// lines change. What it passes keeps its style for now, as each change of
    /// height there moves the place too. And UIKit's scroll to the caret is
    /// dropped: far away it ends in a `revealCaret` on the next turn, which
    /// took the page from the place to the end of a long selection.
    private var going = false

    private func paragraphTop(_ offset: Int) -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: min(offset, max(0, textStorage.length - 1))) else { return nil }
        var top: CGFloat?
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            top = fragment.layoutFragmentFrame.minY + textContainerInset.top
            return false
        }
        return top
    }

    private func clamped(_ y: CGFloat) -> CGFloat {
        min(max(-adjustedContentInset.top, y), max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height))
    }

    /// Scrolls until `band` of the page is over `top` on screen, or as much of
    /// it as fits with its start in sight; nothing when it already is. A page
    /// that ends too soon for that gets room below, until `giveRaisedRoomBack`.
    func raise(_ band: ClosedRange<CGFloat>, above top: CGFloat) {
        guard window != nil else { return }
        let foot = convert(CGPoint(x: 0, y: top), from: nil).y
        let hidden = min(band.upperBound - foot, band.lowerBound - contentOffset.y - adjustedContentInset.top)
        guard hidden > 0 else { return }
        let y = contentOffset.y + hidden, short = y - clamped(y)
        if short > 0 {
            raisedRoom += short
            contentInset.bottom += short
        }
        setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func giveRaisedRoomBack() {
        guard raisedRoom > 0 else { return }
        let room = raisedRoom
        raisedRoom = 0
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : KoreTokensGen.Motion.glide.duration) { self.contentInset.bottom -= room }
    }

    /// UIKit's own works the place out before it has laid the text there
    /// out, and stopped a line or more short far down a long note.
    override func scrollRangeToVisible(_ range: NSRange) {
        ScrollProbe.log("asked_range \(range) \(ScrollProbe.state) by=\(ScrollProbe.caller())")
        let there = goNear(range.location)
        revealCell(at: range.location, isCaret: range.length == 0)
        guard let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length) else { return }
        bring(caretRect(for: start).union(caretRect(for: end)), animated: !there)
        if there { hold(range.location) }
    }

    // MARK: Outline

    /// The note's section headings, read again when nobody is typing.
    var sections: [NoteHeading]?

    /// Told the name of the section on screen at every step of a scroll and as
    /// the note takes or leaves the caret; nil for none: the note has no
    /// section, or it is being typed in.
    var onSection: ((String?) -> Void)?
    private weak var outlinePanel: OutlinePanel?

    private func followOutline() {
        guard let sections, !sections.isEmpty, !isFirstResponder else {
            picked = nil
            onSection?(nil)
            return
        }
        onSection?(currentSection().map { sections[$0].name } ?? "Outline")
    }

    /// The jump list, under the bar. It is for reading: the keyboard goes
    /// down first, and what was typed is in the list.
    func openOutline() {
        _ = resignFirstResponder()
        guard let window, let sections, !sections.isEmpty else { return }
        Haptics.selection()
        let panel = OutlinePanel(entries: sections, now: currentSection()) { [weak self] in self?.reveal($0) }
        panel.open(from: convert(CGPoint(x: bounds.midX, y: bounds.minY + adjustedContentInset.top), to: window), in: window)
        outlinePanel = panel
    }

    /// Where the last jump went: its section stays lit until the person
    /// scrolls, also when it is so short that the next one is in the top third.
    var picked: Int?

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        picked = nil
        return super.accessibilityScroll(direction)
    }

    /// The section on screen: the last heading above the top third of the
    /// page, a line that goes down to the page's foot over the last screen,
    /// so the short sections at the end light up too.
    /// Read from the line drawn there, never by placing each heading: that
    /// lays out the whole note, which TextKit then renumbers on every key.
    func currentSection() -> Int? {
        if isTracking { picked = nil }
        guard let sections else { return nil }
        if let picked { return sections.lastIndex { $0.location <= picked } }
        let page = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        let top = contentOffset.y + adjustedContentInset.top, last = max(0, contentSize.height - page)
        let end = last > 0 ? min(1, max(0, 1 - (last - top) / min(last, page))) : 0
        let line = top + page * (1 + 2 * end) / 3
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        // The lines on screen are laid out; a point lookup can land on
        // TextKit's estimate for the text above them.
        guard let viewport = layout.textViewportLayoutController.viewportRange else { return nil }
        let y = line - textContainerInset.top
        var offset: Int?
        layout.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            return fragment.layoutFragmentFrame.maxY < y && fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
        }
        guard let offset else { return nil }
        return sections.lastIndex { $0.location <= offset }
    }

    /// Told each time the note goes to a line (its headings may be over it).
    var revealed: (() -> Void)?

    /// Scrolls so the line at `location` sits near the top of the page. A note
    /// that opens on it (`arriving`) is there from the start: what loads under
    /// the text just then cut a smooth scroll short, the line still below.
    func reveal(_ location: Int, arriving: Bool = false) {
        picked = location
        let there = goNear(location, y: Tokens.space4, straight: arriving)
        // Past the marker: hidden, it stands at the foot of its line.
        let text = textStorage.mutableString
        guard location <= text.length else { return }
        let marker = text.substring(with: text.lineRange(for: NSRange(location: location, length: 0))).prefix { $0 == "#" || $0 == " " }.utf16.count
        guard let start = position(from: beginningOfDocument, offset: location + marker) else { return }
        let top = caretRect(for: start).minY
        setContentOffset(CGPoint(x: contentOffset.x, y: clamped(top - adjustedContentInset.top - Tokens.space4)), animated: !there)
        if there { hold(location) }
        revealed?()
    }

    // MARK: Ticks and folds that turn

    /// When each task just ticked and each fold just turned (keyed by where
    /// its paragraph starts) was; its `MarkerFragment` draws the box's spring,
    /// the strike's sweep and the arrow's swing from this, redrawn every frame
    /// for half a second. Optional, as every stored property here:
    /// `init(usingTextLayoutManager:)` leaves them zeroed, without running
    /// Swift's initial values.
    private var turns: [Int: CFTimeInterval]?
    private var turnLink: CADisplayLink?

    func animateTurn(at offset: Int) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        turns = (turns ?? [:]).merging([offset: CACurrentMediaTime()]) { $1 }
        guard turnLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepTurns))
        link.add(to: .main, forMode: .common)
        turnLink = link
    }

    /// Seconds since the paragraph starting at `location` was ticked or turned, while it animates.
    func turnAge(at location: NSTextLocation) -> CFTimeInterval? {
        guard let turns, let content = textLayoutManager?.textContentManager else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: location)
        return turns[offset].map { CACurrentMediaTime() - $0 }
    }

    /// Draws the lines on screen again where they are (a picture arrived in
    /// the room kept for it): nothing is styled or laid out.
    func redrawText() {
        func draw(_ view: UIView) {
            view.setNeedsDisplay()
            view.subviews.forEach(draw)
        }
        subviews.filter { !overText.contains($0) }.forEach(draw)
    }

    @objc private func stepTurns() {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return }
        let now = CACurrentMediaTime()
        for (offset, start) in turns ?? [:] {
            // The last frame draws the task at rest.
            if now - start > TaskTick.duration { turns?[offset] = nil }
            guard let from = content.location(content.documentRange.location, offsetBy: offset),
                  let to = content.location(from, offsetBy: 1) else { continue }
            layout.invalidateLayout(for: NSTextRange(location: from, end: to) ?? NSTextRange(location: from))
        }
        if turns?.isEmpty != false {
            turns = nil
            turnLink?.invalidate()
            turnLink = nil
        }
        layout.textViewportLayoutController.layoutViewport()
    }

    /// Taps on the page's own views belong to their buttons, not the text.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g !== panGestureRecognizer {
            let point = g.location(in: self)
            if !isHeaderFoot(point), pageViews.contains(where: { !$0.isHidden && $0.frame.contains(point) }) { return false }
            if postWords?.contains(point) == true || webEmbeds?.contains(point) == true { return false }
            if laidOver?.contains(where: { $0.point(inside: convert(point, to: $0), with: nil) }) == true { return false }
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// A card open over the text (the slash menu), which Esc closes.
    weak var overlay: UIView?

    // MARK: Esc

    /// Esc on a hardware keyboard; true when something (the slash menu) closed.
    var onEscape: (() -> Bool)?

    // MARK: Keyboard

    /// What a hardware shortcut asks of the editor; the coordinator does it
    /// with the same code as the format bar.
    enum Command: Equatable {
        case format(InlineFormat), link, heading(Int), bullets, numbers, checklist, toggleDone, circleTask, wikiLink, indent, outdent, moveUp, moveDown
        /// Tab, Shift-Tab and Shift-Return, which act as `NoteKeys` says.
        case key(NoteKeys.Key)
        /// The iPad keyboard's block commands (Tauri keymap.ts): Ask AI on the
        /// selection, zoom in and out, move the branch, fold the heading,
        /// turn the block into a page.
        case askAI, zoomIn, zoomOut, moveBranch, foldHeading, makePage
    }

    var onCommand: ((Command) -> Void)?

    /// The shortcuts, each titled so holding ⌘ on iPad lists them. UIKit's
    /// own ⌘B and ⌘I only exist with attributed editing, so they are here
    /// too; its Bold and Italic menu items write Markdown below. ⌘F is the
    /// find navigator.
    private static let shortcuts: [(String, UIKeyModifierFlags, String, Command)] = [
        ("b", .command, "Bold", .format(.bold)),
        ("i", .command, "Italic", .format(.italic)),
        ("x", [.command, .shift], "Strikethrough", .format(.strike)),
        ("e", .command, "Code", .format(.code)),
        ("h", [.command, .shift], "Highlight", .format(.highlight)),
        ("k", .command, "Add Link", .link),
        // Tauri's keymap (Meowdown EDITOR_KEY_BINDINGS): Mod-1…6 headings,
        // Mod-Shift-7/8/9 ordered, bulleted and checkbox lists, Alt-arrows move.
        ("1", .command, "Heading 1", .heading(1)),
        ("2", .command, "Heading 2", .heading(2)),
        ("3", .command, "Heading 3", .heading(3)),
        ("4", .command, "Heading 4", .heading(4)),
        ("5", .command, "Heading 5", .heading(5)),
        ("6", .command, "Heading 6", .heading(6)),
        ("0", .command, "Body Text", .heading(0)),
        ("7", [.command, .shift], "Numbered List", .numbers),
        ("8", [.command, .shift], "Bulleted List", .bullets),
        ("9", [.command, .shift], "Checklist", .checklist),
        ("\r", .command, "Mark as Done", .toggleDone),
        ("\r", [.command, .shift], "Circle Task", .circleTask),
        ("k", [.command, .shift], "Link to Note", .wikiLink),
        ("]", .command, "Indent", .indent),
        ("[", .command, "Outdent", .outdent),
        ("\r", .shift, "Line Break", .key(.lineBreak)),
        ("\t", [], "Indent", .key(.tab)),
        ("\t", .shift, "Outdent", .key(.backtab)),
        (UIKeyCommand.inputUpArrow, [.alternate, .shift], "Move Up", .moveUp),
        (UIKeyCommand.inputDownArrow, [.alternate, .shift], "Move Down", .moveDown),
        ("j", [.command, .shift], "Ask AI", .askAI),
        (".", [.command, .shift], "Zoom In", .zoomIn),
        (",", [.command, .shift], "Zoom Out", .zoomOut),
        ("m", [.command, .shift], "Move to Note", .moveBranch),
        ("\r", [.command, .alternate], "Fold", .foldHeading),
        ("p", [.command, .alternate], "Turn into Page", .makePage),
    ]

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        if overlay != nil || selectedRange.length > 0 {
            let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapePressed))
            escape.wantsPriorityOverSystemBehavior = true
            commands.append(escape)
        }
        // Not while a field in the page, a post's words or a property, has the keys.
        if isFirstResponder, markedTextRange == nil {
            for input in [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow] {
                let row = UIKeyCommand(input: input, modifierFlags: [], action: #selector(rowPressed(_:)))
                row.wantsPriorityOverSystemBehavior = true
                commands.append(row)
            }
            let all = UIKeyCommand(input: "a", modifierFlags: .command, action: #selector(allPressed))
            all.wantsPriorityOverSystemBehavior = true
            commands.append(all)
        }
        guard onCommand != nil else { return commands }
        for (index, shortcut) in Self.shortcuts.enumerated() {
            let command = UIKeyCommand(title: shortcut.2, action: #selector(shortcutPressed(_:)), input: shortcut.0, modifierFlags: shortcut.1, propertyList: index)
            command.wantsPriorityOverSystemBehavior = true
            commands.append(command)
        }
        return commands
    }

    /// Esc closes an open card first; with nothing open it collapses the
    /// selection to its end, as Tauri's editor does.
    @objc private func escapePressed() {
        if overlay != nil, onEscape?() == true { return }
        let selection = selectedRange
        // Off a post that ends the note, the caret goes above it.
        for edge in [NSMaxRange(selection), selection.location] where selectedRange.length > 0 {
            selectedRange = NSRange(location: edge, length: 0)
        }
    }

    @objc private func rowPressed(_ sender: UIKeyCommand) {
        keyMoves()
        (delegate as? NoteEditor.Coordinator)?.goToRow(isDown: sender.input == UIKeyCommand.inputDownArrow, in: self)
    }

    /// ⌘A: the words of the block, then the whole note. The menu's Select All takes the note at once.
    @objc private func allPressed() {
        let text = textStorage.string as NSString, words = { NoteLine($0, in: text) }
        let fences = (delegate as? NoteEditor.Coordinator)?.fences ?? BlockModel.fences(in: text)
        guard PostBlock.at(selectedRange.location, in: text) == nil,
              let block = BlockWords.around(selectedRange, in: text, fences: fences, start: { words($0).words }, end: { words($0).wordsEnd }) else { return selectAll(nil) }
        selectedRange = block
    }

    @objc private func shortcutPressed(_ sender: UIKeyCommand) {
        guard let index = sender.propertyList as? Int, Self.shortcuts.indices.contains(index) else { return }
        onCommand?(Self.shortcuts[index].3)
    }

    override func toggleBoldface(_ sender: Any?) {
        guard let onCommand else { return super.toggleBoldface(sender) }
        onCommand(.format(.bold))
    }

    override func toggleItalics(_ sender: Any?) {
        guard let onCommand else { return super.toggleItalics(sender) }
        onCommand(.format(.italic))
    }
}


/// The keyboard's frame on screen, kept from its notifications.
final class KeyboardFrame {
    private(set) var frame: CGRect?
    private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            self?.frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        })
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            self?.frame = nil
        })
    }
}




/// The find bar's search over a note, as the page shows it: UIKit's text
/// search with matches inside hidden syntax left out, highlighting and
/// replacing through the text view, and the caret put back on close.
final class NoteFinder: NSObject, UIFindInteractionDelegate, UITextSearching {
    typealias DocumentIdentifier = AnyHashable?
    private weak var view: NoteTextView?
    private var caretBeforeFind: NSRange?

    init(view: NoteTextView) { self.view = view }

    // MARK: Session

    func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        UITextSearchingFindSession(searchableObject: self)
    }

    func findInteraction(_ interaction: UIFindInteraction, didBegin session: UIFindSession) {
        caretBeforeFind = view?.selectedRange
    }

    func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        guard let view else { return }
        view.clearAllDecoratedFoundText()
        if let place = caretBeforeFind, NSMaxRange(place) <= view.textStorage.length { view.selectedRange = place }
        caretBeforeFind = nil
    }

    // MARK: Searching

    var selectedTextRange: UITextRange? { view?.selectedTextRange }

    /// Every visible match of `query`, first to last.
    func matches(_ query: String, options: UITextSearchOptions) -> [NSRange] {
        guard let view, !query.isEmpty else { return [] }
        // Whether a match is hidden is in its style.
        view.fill?.styleAll()
        let text = view.textStorage.string as NSString
        var compare = options.stringCompareOptions
        compare.remove(.backwards)
        var found: [NSRange] = []
        var from = 0
        while from < text.length {
            let hit = text.range(of: query, options: compare, range: NSRange(location: from, length: text.length - from))
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            from = NSMaxRange(hit)
            if Self.wordMatches(hit, in: text, method: options.wordMatchMethod), !view.isHidden(hit) { found.append(hit) }
        }
        return found
    }

    private func textRange(_ range: NSRange) -> UITextRange? {
        guard let view, let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length) else { return nil }
        return view.textRange(from: start, to: end)
    }

    func performTextSearch(queryString: String, options: UITextSearchOptions, resultAggregator: UITextSearchAggregator<AnyHashable?>) {
        for hit in matches(queryString, options: options) {
            if let range = textRange(hit) { resultAggregator.foundRange(range, searchString: queryString, document: nil) }
        }
        resultAggregator.finishedSearching()
    }

    func compare(_ foundRange: UITextRange, toRange: UITextRange, document: AnyHashable??) -> ComparisonResult {
        view?.compare(foundRange, toRange: toRange, document: document) ?? .orderedSame
    }

    func decorate(foundTextRange: UITextRange, document: AnyHashable??, usingStyle style: UITextSearchFoundTextStyle) {
        view?.decorate(foundTextRange: foundTextRange, document: document, usingStyle: style)
    }

    func clearAllDecoratedFoundText() { view?.clearAllDecoratedFoundText() }

    var supportsTextReplacement: Bool { view?.isEditable ?? false }

    func shouldReplace(foundTextRange: UITextRange, document: AnyHashable??, withText text: String) -> Bool {
        view?.isEditable ?? false
    }

    /// A replace is the editor's own undoable edit, saved like typing.
    func replace(foundTextRange: UITextRange, document: AnyHashable??, withText text: String) {
        guard let view else { return }
        let start = view.offset(from: view.beginningOfDocument, to: foundTextRange.start)
        let length = view.offset(from: foundTextRange.start, to: foundTextRange.end)
        view.edit(NSRange(location: start, length: length), text)
        view.delegate?.textViewDidChange?(view)
    }

    /// Replace All: every visible match, last first so the earlier ones hold, as one undo step.
    func replaceAll(queryString: String, options: UITextSearchOptions, withText text: String) {
        guard let view else { return }
        let hits = matches(queryString, options: options)
        guard !hits.isEmpty else { return }
        for hit in hits.reversed() { view.edit(hit, text) }
        view.delegate?.textViewDidChange?(view)
    }

    func willHighlight(foundTextRange: UITextRange, document: AnyHashable??) {
        view?.willHighlight(foundTextRange: foundTextRange, document: document)
    }

    func scrollRangeToVisible(_ range: UITextRange, inDocument document: AnyHashable??) {
        guard let view else { return }
        view.scrollRangeToVisible(NSRange(location: view.offset(from: view.beginningOfDocument, to: range.start), length: view.offset(from: range.start, to: range.end)))
    }

    static func wordMatches(_ found: NSRange, in text: NSString, method: UITextSearchOptions.WordMatchMethod) -> Bool {
        let isWord = { (index: Int) -> Bool in
            guard index >= 0, index < text.length, let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        switch method {
        case .startsWith: return !isWord(found.location - 1)
        case .fullWord: return !isWord(found.location - 1) && !isWord(NSMaxRange(found))
        default: return true
        }
    }

}
