import Observation
import SwiftUI
import UIKit

// The note page around the text, as on Kore's note page: the cover and icon,
// where the note lives, its tags and properties above the title, the notes
// that link to it below the last line. Both scroll with the text, inside the
// editor's own scroll view.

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
    var overText: [UIView] { pageViews + (laidOver ?? []) }
    /// The agents' marks and the shade an open one brings. Optional, as every
    /// stored property here (`turns`).
    var laidOver: [UIView]?
    /// The tables wider than the page, once the note shows one.
    var wideTables: WideTables?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches, scroll.takeFreshFocus() { layOutShown() }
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
        arrow = nil
        keepPlace(of: point, at: event.timestamp, onText: onText)
        scroll.touched(at: onText ? point : nil)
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

    override var bounds: CGRect { willSet { noteCaret(beforeWidth: newValue.width) } }
    override var frame: CGRect { willSet { noteCaret(beforeWidth: newValue.width) } }

    private func noteCaret(beforeWidth width: CGFloat) {
        guard width != bounds.width, bounds.width > 0, let end = selectedTextRange?.end else { return }
        let caret = caretRect(for: end)
        scroll.widthChanges(caretInSight: caret.maxY > bounds.minY && caret.minY < bounds.maxY)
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
        switch scroll.asked(selection: selectedRange) {
        case .nothing: return
        case .tappedLine: return bring(selectedTextRange.map { caretRect(for: $0.end) } ?? rect, animated: animated)
        case .asked: break
        }
        // UIKit wants the caret in view, and it is screens away (an undo):
        // where is only a guess until the page is there.
        if abs(rect.midY - contentOffset.y) > 3 * bounds.height, let caret = selectedTextRange?.end, rect.intersects(caretRect(for: caret).insetBy(dx: -1, dy: -1)) {
            DispatchQueue.main.async { [weak self] in self?.revealCaret() }
            return
        }
        bring(rect, animated: animated)
    }

    /// Counts the text's edits and restyles, so the footer is placed again.
    private var editGeneration = 0
    private var editObserver: NSObjectProtocol?

    /// Who may move the page now.
    private(set) lazy var scroll = NoteScroll()

    @objc private func leftApp() { scroll.leftApp(selection: isFirstResponder ? selectedRange : nil) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        fill?.updateVisibility()
        NotificationCenter.default.removeObserver(self, name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(leftApp), name: UIApplication.willResignActiveNotification, object: nil)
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
            if self?.textStorage.editedMask.contains(.editedCharacters) == true { self?.scroll.letCaretGo() }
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

    var drift: CGFloat = 0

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
        if !scroll.isGoing { fill?.styleNear() }
        super.layoutSubviews()
        scroll.laidOut()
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
    var raisedRoom: CGFloat = 0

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
                if scroll.takeCaretBack() || isFirstResponder {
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
        scroll.styledAway()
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

    /// The first of two quick touches and the letter it came down on. A class:
    /// an optional tuple starts here as zeros, which is a tap and not nil.
    final class FirstTap {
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

    var firstTap: FirstTap?

    /// The app's own moves let the caret go (`NoteScroll.holdCaret`).
    override var selectedRange: NSRange {
        get { super.selectedRange }
        set {
            scroll.letCaretGo()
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
        scroll.pressed()
        arrow = Arrow(presses.first?.key, from: selectedRange)
        super.pressesBegan(presses, with: event)
    }

    /// And the keyboard's trackpad, a long press on its space bar.
    override func beginFloatingCursor(at point: CGPoint) {
        scroll.letCaretGo()
        super.beginFloatingCursor(at: point)
    }

    /// UIKit places the caret again once the keyboard's focus is taken, up
    /// to twice: where it finds the tap now that the line shows its Markdown
    /// (another word's end), or at the end of the note. The hold refuses both.
    override var selectedTextRange: UITextRange? {
        get { super.selectedTextRange }
        set {
            if let newValue, newValue.isEmpty {
                if scroll.holdsCaret { return }
                if scroll.touch != nil, let words = backToTappedCell(newValue.start) ?? backToTappedLine(newValue.start) ?? outOfMarker(newValue.start) {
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
            scroll.holdCaret()
        }
        // The page scrolls to the caret: that text has its style first.
        fill?.style(around: selectedRange)
        if let bar = takeBar?(), bar !== inputAccessoryView { inputAccessoryView = bar }
        PerfBench.leave()
        let became = super.becomeFirstResponder()
        PerfBench.enter()
        defer { PerfBench.leave() }
        if became { scroll.focused() }
        // The tap's place went in before the note had the focus, when the
        // editor does not yet step the caret over a hidden list marker.
        if became, scroll.holdsCaret {
            delegate?.textViewDidChangeSelection?(self)
            scroll.holdCaret()
        }
        updateCaret()
        followOutline()
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { scroll.letCaretGo() }
        updateCaret()
        followOutline()
        return resigned
    }

    // MARK: Going to a place

    private func holdLanding() {
        guard let landing = scroll.landing else { return }
        // A finger down since before the jump (a swipe back) scrolls nothing.
        let scrolls = isDragging || isDecelerating || isScrollAnimating
        guard landing.length == textStorage.length, !scrolls, let top = paragraphTop(landing.place.offset) else { return scroll.leavesLanding() }
        let y = clamped(top - landing.place.y - adjustedContentInset.top)
        guard abs(y - contentOffset.y) > 1 else { return }
        super.setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: false)
        layOutAgainSoon()
    }

    /// The app's own scrolls and UIKit's to the caret end the hold.
    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        scroll.leavesLanding()
        super.setContentOffset(contentOffset, animated: animated)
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
    weak var outlinePanel: OutlinePanel?

    /// Where the last jump went: its section stays lit until the person
    /// scrolls, also when it is so short that the next one is in the top third.
    var picked: Int?
    /// Told each time the note goes to a line (its headings may be over it).
    var revealed: (() -> Void)?

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        picked = nil
        return super.accessibilityScroll(direction)
    }

    // MARK: Ticks and folds that turn

    /// When each task just ticked and each fold just turned (keyed by where
    /// its paragraph starts) was; its `MarkerFragment` draws the box's spring,
    /// the strike's sweep and the arrow's swing from this, redrawn every frame
    /// for half a second. Optional, as every stored property here:
    /// `init(usingTextLayoutManager:)` leaves them zeroed, without running
    /// Swift's initial values.
    var turns: [Int: CFTimeInterval]?
    var turnLink: CADisplayLink?

    /// Draws the lines on screen again where they are (a picture arrived in
    /// the room kept for it): nothing is styled or laid out.
    func redrawText() {
        func draw(_ view: UIView) {
            view.setNeedsDisplay()
            view.subviews.forEach(draw)
        }
        subviews.filter { !overText.contains($0) }.forEach(draw)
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

    var onCommand: ((Command) -> Void)?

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

    override func toggleBoldface(_ sender: Any?) {
        guard let onCommand else { return super.toggleBoldface(sender) }
        onCommand(.format(.bold))
    }

    override func toggleItalics(_ sender: Any?) {
        guard let onCommand else { return super.toggleItalics(sender) }
        onCommand(.format(.italic))
    }
}
