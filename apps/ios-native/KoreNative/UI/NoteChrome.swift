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
        Group {
            switch part {
            case .top: top
            case .fields:
                if model.fieldsBelowTitle, model.week == nil {
                    fields
                        .padding(.horizontal, Tokens.space4)
                        .padding(.top, Tokens.space2)
                        .padding(.bottom, Tokens.space3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        // The text sits under this view: when its height changes (a fold
        // opens, a field arrives) the text moves in the same frame, never
        // drawn over or left behind.
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _ in model.relayout() }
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

    @ViewBuilder private var fields: some View {
        if let store = model.store {
            TypedNoteHeader(model: model, folder: folder).environment(store)
        } else {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                chips
                pills
            }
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
        NoteFieldList(model: model)
    }
}

/// The editor's text view, with room for a header above the text and a
/// footer below it that scroll along with it.
final class NoteTextView: UITextView {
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

    /// The keyboard's bar, made the first time the note takes the caret:
    /// the days got ready beside this one mostly never do.
    var makeBar: (() -> UIView)?

    /// What takes touches in this view beside its text.
    private var overText: [UIView] { [header, belowTitle, footer, zoomBar, outline].compactMap { $0 } }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let found = cardMenu?(point) {
            cardMenuButton.frame = found.rect
            cardMenuButton.menu = found.menu
            return cardMenuButton
        }
        let hit = super.hitTest(point, with: event)
        // Asked without a touch (another gesture looking for its scroller).
        guard event != nil else { return hit }
        // The text itself, not a button or a view laid over it.
        let onText = hit.map { found in found.isDescendant(of: self) && !overText.contains { found.isDescendant(of: $0) } } ?? false
        caretHeld = 0
        touch = onText ? (point, CACurrentMediaTime()) : nil
        return hit
    }

    /// After the header and footer were measured and placed.
    var onChromeLaidOut: (() -> Void)?
    var header: UIView? { didSet { oldValue?.removeFromSuperview(); header.map(addSubview) } }
    /// The type, tags and fields, laid under the note's `#` title line
    /// (`titleLine`) with the text after it flowing below them.
    var belowTitle: UIView? { didSet { oldValue?.removeFromSuperview(); belowTitle.map(addSubview) } }
    var titleLine: NSRange? { didSet { chromeChanged() } }
    var footer: UIView? { didSet { oldValue?.removeFromSuperview(); footer.map(addSubview) } }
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
    /// An undo is about to replace the whole text: everything restyles.
    var onFullEdit: (() -> Void)?
    /// The live cards (diagrams, HTML, framed pages) laid over the text.
    var webEmbeds: WebEmbeds?
    /// The zoom bar: pinned at the top while the page is zoomed into a block.
    var zoomBar: UIView? { didSet { oldValue?.removeFromSuperview(); zoomBar.map(addSubview) } }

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
        var visible = bounds.height - adjustedContentInset.top
        if let keyboard = Self.keyboard.frame, window != nil {
            visible -= max(0, bounds.maxY - convert(keyboard, from: nil).minY)
        }
        var target = rect.insetBy(dx: 0, dy: -Tokens.space2)
        // UIKit asks for the caret's line down to the end of the bottom
        // inset; only the text is worth bringing into view.
        // Only a rect reaching past the text laid out so far can reach its
        // end: measuring the end lays out the whole note, too much per key.
        let laidOut = (textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0) + textContainerInset.top
        if target.maxY > laidOut - Tokens.space4,
           let end = laidOutTextEnd(top: textContainerInset.top).map({ $0 + Tokens.space4 }), target.maxY > end {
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

    private struct MeasureKey: Equatable { let edits: Int; let width: CGFloat }
    /// What the footer's place was last measured for.
    private var measuredKey: MeasureKey?
    /// Counts the text's edits and restyles, so the footer is measured again.
    private var editGeneration = 0
    private var editObserver: NSObjectProtocol?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard editObserver == nil, window != nil else { return }
        editObserver = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: textStorage, queue: .main) { [weak self] _ in
            self?.editGeneration += 1
            // Typed since the tap: the caret goes on with the words.
            if self?.textStorage.editedMask.contains(.editedCharacters) == true { self?.caretHeld = 0 }
            self?.setNeedsLayout()
        }
    }

    /// The text's laid-out height changed (a card measured, a picture
    /// arrived): the footer moves to the new end.
    /// While a note reloads from disk the page keeps its height: TextKit
    /// first estimates the new text short, and the page would jump up to
    /// that end and back (Coordinator.load lays it all out at once).
    var holdsHeight = false

    override var contentSize: CGSize {
        didSet {
            if holdsHeight, contentSize.height < oldValue.height { contentSize.height = oldValue.height }
            guard oldValue.height != contentSize.height else { return }
            ScrollProbe.log(String(format: "content_size %.0f -> %.0f offset=%.0f tracking=%d", oldValue.height, contentSize.height, contentOffset.y, isTracking || isDecelerating ? 1 : 0))
            // The chrome key holds the content height: a new layout pass
            // measures the footer again.
            if footer != nil { setNeedsLayout() }
        }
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

    /// What the header, footer and room under the title were last measured
    /// for. A frame of scrolling changes none of it: UIKit lays a scroll view
    /// out on every frame of a scroll, and measuring the SwiftUI header and
    /// footer there (and setting the exclusion again) dropped frames on a
    /// phone, so the lines below the viewport were drawn late, at TextKit's
    /// estimate, and snapped into place (bench/feedback/2026-12-09/scroll-jump).
    private struct ChromeKey: Equatable { let size: CGSize; let edits: Int; let chrome: Int; let content: CGFloat }
    private var chromeKey: ChromeKey?
    private var chromeRevision = 0

    /// Something above or below the text may have changed size (the header's
    /// fields, the backlinks, a picture, the title line): measure again on
    /// the next layout pass.
    func chromeChanged() {
        chromeRevision += 1
        setNeedsLayout()
    }

    /// "Write about your day": where the first line's caret is, wherever
    /// the header above the text has pushed it.
    var placeholderLabel: UILabel? { didSet { oldValue?.removeFromSuperview(); placeholderLabel.map(addSubview) } }

    private func placePlaceholder() {
        guard let label = placeholderLabel, !label.isHidden else { return }
        let caret = caretRect(for: beginningOfDocument)
        let size = label.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
        label.frame = CGRect(x: textContainerInset.left + textContainer.lineFragmentPadding, y: caret.midY - size.height / 2,
                             width: max(0, bounds.width - textContainerInset.left - textContainerInset.right), height: size.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placePlaceholder()
        // Scrolled up from a held page end: the held room goes as it leaves the screen.
        if footerHold > 0, contentOffset.y + bounds.height - adjustedContentInset.bottom < footerHoldBase + footerHold - 1 { chromeRevision += 1 }
        let width = bounds.width
        if footerStale, let layout = textLayoutManager, nearTextEnd(layout, top: textContainerInset.top) {
            footerStale = false
            chromeRevision += 1
        }
        let key = ChromeKey(size: bounds.size, edits: editGeneration, chrome: chromeRevision, content: contentSize.height)
        if key != chromeKey {
            chromeKey = key
            layOutChrome(width: width)
        }
        // Every frame, outside the key: the live cards follow the scroll
        // (made near the viewport, dropped past it).
        webEmbeds?.place()
        placeOutline()
        if let zoomBar {
            let size = zoomBar.sizeThatFits(CGSize(width: width - 2 * Tokens.space4, height: 44))
            zoomBar.frame = CGRect(x: Tokens.space4, y: contentOffset.y + adjustedContentInset.top + Tokens.space2, width: min(size.width, width - 2 * Tokens.space4), height: 40)
            bringSubviewToFront(zoomBar)
        }
        updateCaret()
    }

    /// The header and footer measured and placed, the text's insets made
    /// room for them, and the fields' room under the title.
    /// Room kept under the footer after it shrank, and the page's length without it.
    private var footerHold: CGFloat = 0
    private var footerHoldBase: CGFloat = 0

    private func layOutChrome(width: CGFloat) {
        let text = textContainer.size.width - 2 * textContainer.lineFragmentPadding
        if text > 0, text != textWidth {
            let resized = textWidth != nil
            textWidth = text
            onTextWidth?(text)
            if resized, caretOnScreenBeforeResize || isFirstResponder {
                caretOnScreenBeforeResize = false
                DispatchQueue.main.async { [weak self] in
                    // Every line wrapped anew: measured, not estimated, before
                    // the caret is scrolled to (a partial layout left the
                    // caret's place off by the lines still estimated). Only on
                    // a resize, which relays out the note anyway.
                    guard let self, let layout = self.textLayoutManager else { return }
                    layout.ensureLayout(for: layout.documentRange)
                    self.layoutIfNeeded()
                    self.revealCaret()
                }
            }
        }
        var insets = baseInsets
        if let header {
            let height = header.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            header.frame = CGRect(x: 0, y: baseInsets.top, width: width, height: height)
            insets.top += height
        }
        if let footer {
            let height = footer.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            // Where the text ends now, from the laid-out lines: the content
            // size lags an edit, and the footer must never sit over a new
            // last line.
            let laidOut = laidOutTextEnd(top: insets.top)
            let textEnd = max(laidOut.map { $0 + Tokens.space4 } ?? contentSize.height, insets.top + bodyMinHeight)
            footer.frame = CGRect(x: 0, y: textEnd, width: width, height: height)
            // The text can finish laying out after this pass (a card, a
            // byline measured): look again once it has, and move if it grew.
            let top = insets.top
            DispatchQueue.main.async { [weak self] in
                guard let self, let footer = self.footer else { return }
                // The header (title, properties) can also settle late, and the
                // text, and the footer with it, starts below it.
                if let header = self.header, abs(header.sizeThatFits(CGSize(width: self.bounds.width, height: .greatestFiniteMagnitude)).height - header.frame.height) > 0.5 {
                    self.chromeChanged()
                    return
                }
                guard let end = self.laidOutTextEnd(top: top) else { return }
                if abs(max(end + Tokens.space4, top + self.bodyMinHeight) - footer.frame.minY) > 0.5 { self.chromeChanged() }
            }
            // A section folding under "On this day" shortens the page: held
            // at its length while the page shows its end, so the header stays
            // under the finger instead of the page clamping down by the
            // folded rows (as Tauri's page does). Scrolling up gives it back.
            let contentEnd = textEnd + height + insets.bottom
            footerHoldBase = contentEnd
            footerHold = max(0, contentOffset.y + bounds.height - adjustedContentInset.bottom - contentEnd)
            // The page ends below the footer: the room between the last line
            // and the footer (the gap, or the body's least height on a short
            // day) counts too, or the end of "On this day" stayed under the
            // tab bar by that much.
            let gap = laidOut.map { max(0, textEnd - $0) } ?? 0
            insets.bottom += gap + height + footerHold
        }
        if textContainerInset != insets { textContainerInset = insets }
        placeBelowTitle(width: width)
        onChromeLaidOut?()
    }

    /// Places `belowTitle` under the title line and asks for that much room
    /// there (`onTitleRoom`: the title's spacing after).
    private func placeBelowTitle(width: CGFloat) {
        guard let belowTitle else { return }
        var room: CGFloat = 0
        if let titleLine, let bottom = lineBottom(titleLine) {
            let height = belowTitle.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            if height > 0 {
                // On whole pixels: a fraction off each pass would restyle the
                // title and move the note under it every time.
                let scale = max(1, traitCollection.displayScale)
                room = (height * scale).rounded() / scale
                belowTitle.frame = CGRect(x: 0, y: textContainerInset.top + bottom, width: width, height: room)
            }
        }
        belowTitle.isHidden = room == 0
        if room != titleRoom {
            titleRoom = room
            onTitleRoom?(room)
            // The text below moved: the footer's place is measured again.
            measuredKey = nil
            chromeChanged()
        }
    }

    /// The room asked under the title line, and who makes it (the styler).
    private var titleRoom: CGFloat = 0
    var onTitleRoom: ((CGFloat) -> Void)?

    /// Where the laid-out line holding `range` ends, in the text container.
    private func lineBottom(_ range: NSRange) -> CGFloat? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location) else { return nil }
        var bottom: CGFloat?
        manager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            // The title's line, without the room left under it.
            bottom = frame.minY + (fragment.ownLines.last.map { $0.typographicBounds.maxY } ?? frame.height)
            return false
        }
        return bottom
    }

    // MARK: Smooth caret

    /// The gliding caret (Settings, Writing): set when the note opens with
    /// Smooth caret animation on. The system caret is then drawn zero wide.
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
        }
        updateCaret()
    }

    /// UIKit's own caret view, masked out while the gliding one draws.
    private weak var systemCaret: UIView?

    /// Finds UIKit's caret in this view's tree (its class names it a cursor)
    /// and masks it. Nil when this iOS draws it some other way: the editor
    /// then keeps the system caret rather than showing two.
    private func maskSystemCaret() -> Bool {
        if let systemCaret, systemCaret.window != nil, systemCaret !== smoothCaret { return true }
        func find(_ view: UIView) -> UIView? {
            for sub in view.subviews where sub !== smoothCaret {
                if String(describing: type(of: sub)).contains("Cursor") { return sub }
                if let found = find(sub) { return found }
            }
            return nil
        }
        guard let found = find(self) else { return false }
        let empty = CALayer()
        found.layer.mask = empty
        systemCaret = found
        return true
    }

    /// Puts the gliding caret on the selection's caret, or hides it when
    /// there is a range or no focus.
    func updateCaret() {
        guard let caret = smoothCaret else { return }
        guard isFirstResponder, selectedRange.length == 0, let position = selectedTextRange?.start else {
            caret.hide()
            return
        }
        guard maskSystemCaret() else { caret.hide(); return }
        let rect = caretRect(for: position)
        guard rect.height > 0, rect.minX.isFinite, rect.minY.isFinite else { caret.hide(); return }
        bringSubviewToFront(caret)
        caret.move(to: CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 2), height: rect.height))
    }

    /// The caret is the text's height, as WebKit draws it on Tauri: a line
    /// taller than its font (the 1.5 prose line) keeps its extra room above
    /// the glyphs, out of the caret.
    override func caretRect(for position: UITextPosition) -> CGRect {
        var rect = super.caretRect(for: position)
        let offset = self.offset(from: beginningOfDocument, to: position)
        // The empty line after the final newline: TextKit draws it with the
        // last paragraph's look (a list's indent, or a collapsed blank line's
        // 2 pt), but what is typed there is plain text (the typing attributes
        // are the body's). The caret stands where that text will: the body's
        // height at the paragraph keyline.
        if offset == textStorage.length, offset > 0, (textStorage.string as NSString).character(at: offset - 1) == 10 {
            // The body face itself: the typing attributes can still hold a
            // collapsed blank line's 2 pt font until the selection settles.
            let body = Tokens.prose(Tokens.bodySize)
            let height = body.lineHeight
            let top = trailingLineTop() ?? (rect.height < height - 1 ? rect.minY : rect.maxY - height)
            return CGRect(x: textContainerInset.left + textContainer.lineFragmentPadding, y: top, width: rect.width, height: height)
        }
        let font: UIFont? = textStorage.length == 0 ? typingAttributes[.font] as? UIFont
            : textStorage.attribute(.font, at: min(max(0, offset - (offset == textStorage.length ? 1 : 0)), textStorage.length - 1), effectiveRange: nil) as? UIFont
        // A hidden marker's collapsed font says nothing: the body's then.
        let height = ((font.map { $0.pointSize > 1 ? $0 : nil } ?? nil) ?? (typingAttributes[.font] as? UIFont))?.lineHeight ?? rect.height
        if rect.height > height + 1 {
            rect.origin.y = rect.maxY - height
            rect.size.height = height
        }
        return rect
    }

    /// Where a finger last came down on the text itself, and when.
    private var touch: (point: CGPoint, time: CFTimeInterval)?

    /// The place the tap under way puts the caret, as UIKit does: the end of
    /// the word under it (its start, on its first letter), else the closest
    /// place to it.
    private func tapPosition() -> UITextPosition? {
        guard let touch, CACurrentMediaTime() - touch.time < 0.6, let closest = closestPosition(to: touch.point) else { return nil }
        guard let word = tokenizer.rangeEnclosingPosition(closest, with: .word, inDirection: .storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(closest, with: .word, inDirection: .storage(.backward)) else { return closest }
        return offset(from: word.start, to: closest) <= 1 ? word.start : word.end
    }

    /// Until when the caret stays where the tap that opened the note for
    /// editing put it.
    private var caretHeld: CFTimeInterval = 0

    /// The app's own moves always count.
    override var selectedRange: NSRange {
        get { super.selectedRange }
        set {
            caretHeld = 0
            super.selectedRange = newValue
        }
    }

    /// So do a hardware keyboard's.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        caretHeld = 0
        super.pressesBegan(presses, with: event)
    }

    /// UIKit places the caret again once the keyboard's focus is taken, up
    /// to twice, the second time at the end of the note whatever was tapped.
    override var selectedTextRange: UITextRange? {
        get { super.selectedTextRange }
        set {
            if newValue?.isEmpty == true, CACurrentMediaTime() < caretHeld { return }
            super.selectedTextRange = newValue
        }
    }

    override func becomeFirstResponder() -> Bool {
        // UIKit focuses the note on the tap and moves the selection to it
        // only once no second tap came: the caret drew where the note was
        // last left, then jumped under the finger. The selection goes there first.
        if !isFirstResponder, !UIAccessibility.isVoiceOverRunning, let place = tapPosition() {
            super.selectedTextRange = textRange(from: place, to: place)
            caretHeld = CACurrentMediaTime() + 0.6
        }
        if inputAccessoryView == nil { inputAccessoryView = makeBar?() }
        let became = super.becomeFirstResponder()
        updateCaret()
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        updateCaret()
        return resigned
    }

    /// The footer's place was left at TextKit's estimate after an edit.
    private var footerStale = false

    /// The viewport is within two screens of where the text ends.
    private func nearTextEnd(_ layout: NSTextLayoutManager, top: CGFloat) -> Bool {
        contentOffset.y + bounds.height * 3 > layout.usageBoundsForTextContainer.maxY + top
    }

    /// The bottom of the last line (an empty last line included), in this
    /// view's coordinates.
    /// The empty line after the final newline, when TextKit set it a whole
    /// picture's room below the note: it repeats the last paragraph's room
    /// above (an image paragraph's), which left a picture-tall gap before
    /// the footer. Where it belongs instead, in the fragment: right under
    /// the last line and the room its paragraph keeps after it (a card's
    /// padding: the line is below the card, not in it).
    static func trailingLineTop(_ fragment: NSTextLayoutFragment) -> CGFloat? {
        guard let extra = fragment.textLineFragments.last, extra.characterRange.length == 0, let last = fragment.ownLines.last, last !== extra else { return nil }
        let paragraph = (fragment.textElement as? NSTextParagraph)?.attributedString
        let after = paragraph.flatMap { $0.length > 0 ? ($0.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing : nil } ?? 0
        let above = last.typographicBounds.maxY + after
        return extra.typographicBounds.minY > above + 1 ? above : nil
    }

    /// The final empty line's top in view coordinates, when it was set too low.
    private func trailingLineTop() -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        var top: CGFloat?
        layout.enumerateTextLayoutFragments(from: content.documentRange.endLocation, options: [.reverse, .ensuresExtraLineFragment]) { fragment in
            top = Self.trailingLineTop(fragment).map { fragment.layoutFragmentFrame.minY + $0 + textContainerInset.top }
            return false
        }
        return top
    }

    private func laidOutTextEnd(top: CGFloat) -> CGFloat? {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        // TextKit only estimates the lines it has not laid out: a card's
        // tall lines read short, and the footer would land over the text.
        // Once per edit (or new width), everything above the end is laid out.
        let key = MeasureKey(edits: editGeneration, width: textContainer.size.width)
        // Far above the end (a long note just opened, or typing in it): the
        // footer is nowhere near the screen, and laying out the whole note
        // makes TextKit keep every paragraph, which it then renumbers on
        // each key (4 ms a key on a 200 KB note). It is measured once the
        // page scrolls within reach of it.
        if measuredKey != key, !nearTextEnd(layout, top: top) {
            footerStale = true
            return max(layout.usageBoundsForTextContainer.maxY + top, footer.map { $0.frame.minY - Tokens.space4 } ?? 0)
        } else if measuredKey != key {
            footerStale = false
            ScrollProbe.log(String(format: "ensure_layout edits=%d usage_before=%.0f", editGeneration, layout.usageBoundsForTextContainer.maxY))
            PerfBench.lap("ensure_layout")
            layout.ensureLayout(for: content.documentRange)
            PerfBench.lap("ensured_layout")
            measuredKey = key
        }
        var end: CGFloat?
        var moved = false
        layout.enumerateTextLayoutFragments(from: content.documentRange.endLocation, options: [.reverse, .ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            end = fragment.layoutFragmentFrame.maxY
            if let top = Self.trailingLineTop(fragment) {
                end = fragment.layoutFragmentFrame.minY + top + Tokens.prose(Tokens.bodySize).lineHeight
                moved = true
            }
            return false
        }
        // The text's own extent counts the misplaced empty line too.
        if moved, let end { return end + top }
        // The reverse walk can land on a fragment still placed by estimate;
        // the laid-out text's own extent never reads short.
        let used = layout.usageBoundsForTextContainer.maxY
        return end.map { max($0, used) + top }
    }

    /// Scrolls just enough that the caret's line, with a little room around
    /// it, sits in the visible page. Edits that replace the text themselves
    /// (a list carried on with Return, a removed marker) skip UIKit's own
    /// caret scrolling, which also measures before the new line is laid out.
    func revealCaret() {
        chromeChanged()
        layoutIfNeeded()
        guard let end = selectedTextRange?.end else { return }
        scrollRectToVisible(caretRect(for: end).insetBy(dx: 0, dy: -Tokens.space2), animated: false)
    }


    // MARK: Outline rail

    /// The headings' jump list at the right edge (three sections or more).
    var outline: OutlineRail? { didSet { oldValue?.removeFromSuperview(); outline.map(addSubview) } }

    func outlineChanged() {
        chromeChanged()
    }

    /// Pinned at the middle of the visible page as it scrolls; away while
    /// the keyboard is up, so it never sits over the line being typed.
    private func placeOutline() {
        guard let outline else { return }
        outline.isHidden = outline.entries.count < 3 || isFirstResponder
        guard !outline.isHidden else { return }
        let visible = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        let height = outline.height(within: visible * 0.6)
        outline.frame = CGRect(x: bounds.width - OutlineRail.width, y: contentOffset.y + adjustedContentInset.top + (visible - height) / 2, width: OutlineRail.width, height: height)
        bringSubviewToFront(outline)
        outline.highlight(currentSection())
    }

    /// The section on screen: the last heading above the top third of the page.
    /// Read from the line drawn there, never by placing each heading: that
    /// lays out the whole note, which TextKit then renumbers on every key.
    func currentSection() -> Int? {
        guard let outline, let layout = textLayoutManager, let content = layout.textContentManager else { return nil }
        let line = contentOffset.y + adjustedContentInset.top + (bounds.height - adjustedContentInset.top) / 3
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
        return outline.entries.lastIndex { $0.location <= offset }
    }

    /// Scrolls so the heading at `location` sits near the top of the page.
    func reveal(_ location: Int) {
        guard let start = position(from: beginningOfDocument, offset: location) else { return }
        let top = caretRect(for: start).minY - adjustedContentInset.top - Tokens.space4
        let most = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        setContentOffset(CGPoint(x: contentOffset.x, y: min(max(-adjustedContentInset.top, top), most)), animated: true)
    }

    // MARK: Task ticks

    /// When each just-ticked task's paragraph (keyed by where it starts) was
    /// ticked; its `MarkerFragment` draws the box's spring and the strike's
    /// sweep from this, redrawn every frame for half a second. Optional, as
    /// every stored property here: `init(usingTextLayoutManager:)` leaves
    /// them zeroed, without running Swift's initial values.
    private var ticks: [Int: CFTimeInterval]?
    private var tickLink: CADisplayLink?

    func animateTick(at offset: Int) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        ticks = (ticks ?? [:]).merging([offset: CACurrentMediaTime()]) { $1 }
        guard tickLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepTicks))
        link.add(to: .main, forMode: .common)
        tickLink = link
    }

    /// Seconds since the paragraph starting at `location` was ticked, while it animates.
    func tickAge(at location: NSTextLocation) -> CFTimeInterval? {
        guard let ticks, let content = textLayoutManager?.textContentManager else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: location)
        return ticks[offset].map { CACurrentMediaTime() - $0 }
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

    @objc private func stepTicks() {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return }
        let now = CACurrentMediaTime()
        for (offset, start) in ticks ?? [:] {
            // The last frame draws the task at rest.
            if now - start > 0.5 { ticks?[offset] = nil }
            guard let from = content.location(content.documentRange.location, offsetBy: offset),
                  let to = content.location(from, offsetBy: 1) else { continue }
            layout.invalidateLayout(for: NSTextRange(location: from, end: to) ?? NSTextRange(location: from))
        }
        if ticks?.isEmpty != false {
            ticks = nil
            tickLink?.invalidate()
            tickLink = nil
        }
        layout.textViewportLayoutController.layoutViewport()
    }

    /// Taps on the header and footer belong to their buttons, not the text.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g !== panGestureRecognizer {
            let point = g.location(in: self)
            if header?.frame.contains(point) == true || footer?.frame.contains(point) == true { return false }
            if webEmbeds?.contains(point) == true || zoomBar?.frame.contains(point) == true { return false }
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
        case format(InlineFormat), link, heading(Int), bullets, numbers, checklist, toggleDone, indent, outdent, moveUp, moveDown
        /// The Tab and Shift-Tab keys: a list item sinks or lifts, a code
        /// line takes a tab, a table moves cell to cell, elsewhere nothing.
        case tab, shiftTab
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
        ("]", .command, "Indent", .indent),
        ("[", .command, "Outdent", .outdent),
        ("\t", [], "Indent", .tab),
        ("\t", .shift, "Outdent", .shiftTab),
        (UIKeyCommand.inputUpArrow, .alternate, "Move Up", .moveUp),
        (UIKeyCommand.inputDownArrow, .alternate, "Move Down", .moveDown),
        ("j", [.command, .shift], "Ask AI", .askAI),
        (".", [.command, .shift], "Zoom In", .zoomIn),
        (",", [.command, .shift], "Zoom Out", .zoomOut),
        ("m", [.command, .shift], "Move to Note", .moveBranch),
        ("\r", [.command, .alternate], "Fold Heading", .foldHeading),
        ("p", [.command, .alternate], "Turn into Page", .makePage),
    ]

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        if overlay != nil || selectedRange.length > 0 {
            let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapePressed))
            escape.wantsPriorityOverSystemBehavior = true
            commands.append(escape)
        }
        guard onCommand != nil else { return commands }
        let softBreak = UIKeyCommand(title: "Line Break", action: #selector(softBreakPressed), input: "\r", modifierFlags: .shift)
        softBreak.wantsPriorityOverSystemBehavior = true
        commands.append(softBreak)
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
        guard selection.length > 0 else { return }
        selectedRange = NSRange(location: NSMaxRange(selection), length: 0)
    }

    /// Shift-Return: a line break inside the block. In a list item the new
    /// line is indented to the item's text, so it stays the same item
    /// (Tauri's Shift-Enter) instead of starting the next one.
    @objc private func softBreakPressed() {
        guard isEditable else { return }
        let text = textStorage.string as NSString
        let selection = selectedRange
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let lineText = text.substring(with: NSRange(location: line.location, length: selection.location - line.location))
        var indent = ""
        if let m = lineText.range(of: #"^[ \t]*([-*+]|\d+[.)]) (\[[ xX]\] )?"#, options: .regularExpression) {
            let lead = lineText[m].prefix { $0 == " " || $0 == "\t" }
            indent = String(lead) + String(repeating: " ", count: lineText[m].count - lead.count)
        } else if let m = lineText.range(of: #"^[ \t]+"#, options: .regularExpression) {
            indent = String(lineText[m])
        }
        let insert = "\n" + indent
        edit(selection, insert)
        selectedRange = NSRange(location: selection.location + (insert as NSString).length, length: 0)
        delegate?.textViewDidChange?(self)
        revealCaret()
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
        view.undoManager?.beginUndoGrouping()
        for hit in hits.reversed() { view.edit(hit, text) }
        view.undoManager?.endUndoGrouping()
        view.delegate?.textViewDidChange?(view)
    }

    func willHighlight(foundTextRange: UITextRange, document: AnyHashable??) {
        view?.willHighlight(foundTextRange: foundTextRange, document: document)
    }

    func scrollRangeToVisible(_ range: UITextRange, inDocument document: AnyHashable??) {
        view?.scrollRangeToVisible(range, inDocument: document)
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
