import AppKit

/// Saved X posts as closed blocks in the Mac editor (`PostBlock`, the rules
/// the iPhone shares): where a click on one goes, what the keyboard does
/// beside one or on a selected one, and the ring a selected one wears.
extension MacNoteTextView {
    // MARK: Where the posts are

    /// The post whose drawn card holds `point`; nil in the room around it and
    /// on the person's own words under it.
    func post(at point: NSPoint) -> PostBlock.Post? {
        drawnPost(at: point)?.fragment.paragraphStart.flatMap { PostBlock.at($0, in: string as NSString) }
    }

    /// The post whose card is drawn at `point`, the person's words under it included.
    private func postCard(at point: NSPoint) -> PostBlock.Post? {
        drawnPost(at: point)?.fragment.paragraphStart.flatMap { PostBlock.card(at: $0, in: string as NSString) }
    }

    private func drawnPost(at point: NSPoint) -> (fragment: NSTextLayoutFragment, block: MacBlock)? {
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let fragment = fragment(at: local),
              let string = (fragment.textElement as? NSTextParagraph)?.attributedString, string.length > 0,
              let block = string.attribute(.macBlock, at: 0, effectiveRange: nil) as? MacBlock, block.kind == MacBlock.post else { return nil }
        let frame = fragment.drawnFrame, column = textContainer?.size.width ?? frame.maxX
        let top = frame.minY + (block.first ? MacBlock.outer : 0), bottom = frame.maxY - (block.last ? MacBlock.outer : 0)
        guard local.x >= block.inset, local.x <= column, local.y >= top, local.y <= bottom else { return nil }
        return (fragment, block)
    }

    /// The upper of two posts in a row, for a click in the room between them:
    /// it reaches `MacBlock.outer` into each card.
    private func postAboveGap(at point: NSPoint) -> PostBlock.Post? {
        let reach = 3 * MacBlock.outer
        return PostBlock.gap(from: postCard(at: NSPoint(x: point.x, y: point.y - reach)),
                             to: postCard(at: NSPoint(x: point.x, y: point.y + reach)))
    }

    /// The note's last block when it is a post and `point` is on the page under it.
    private func lastPost(above point: NSPoint) -> PostBlock.Post? {
        guard let last = PostBlock.last(in: string as NSString), let card = postCard(last), point.y > card.maxY else { return nil }
        return last
    }

    /// The card `post` draws, in view coordinates.
    func postCard(_ post: PostBlock.Post) -> NSRect? {
        guard let storage = textStorage, NSMaxRange(post.item) <= storage.length,
              let block = storage.attribute(.macBlock, at: post.range.location, effectiveRange: nil) as? MacBlock else { return nil }
        let text = storage.string as NSString
        guard let first = firstRectForLine(text.lineRange(for: NSRange(location: post.item.location, length: 0))),
              let last = firstRectForLine(text.lineRange(for: NSRange(location: NSMaxRange(post.item) - 1, length: 0))) else { return nil }
        let top = first.minY + MacBlock.outer
        return NSRect(x: textContainerOrigin.x + block.inset, y: top,
                      width: (textContainer?.size.width ?? bounds.width) - block.inset, height: last.maxY - MacBlock.outer - top)
    }

    /// The post whose X logo `point` is on.
    func postLogo(at point: NSPoint) -> PostBlock.Post? {
        guard let post = post(at: point), post.range.location != styler?.openWords?.post, let card = postCard(post),
              MacXByline.logoButton(in: MacXByline.frame(in: card)).contains(point) else { return nil }
        return post
    }

    // MARK: The pointer

    /// What a press on a post opens when it ends as a click.
    struct PostPress {
        enum Target { case post(URL), web(URL), note(String), picture(String) }
        let target: Target?
        /// Where it began, in the window.
        let origin: NSPoint
        /// The grip stands by this post: moving drags it.
        let drags: Bool
    }

    /// A press while a post's words are open closes them; true when it landed
    /// on that post, and does nothing more.
    func closePostWords(pressedAt point: NSPoint) -> Bool {
        guard let words = postWords else { return false }
        let start = styler?.openWords?.post, ends = start != nil && post(at: point)?.range.location == start
        words.finish()
        return ends
    }

    /// The system's menu key (⌃Return) on a selected post opens its verbs,
    /// Copy text and Edit text among them.
    override func showContextMenuForSelection(_ sender: Any?) {
        guard let post = selectedPost, let card = postCard(post),
              let menu = session?.blockMenu(at: post.range.location)?.menu else { return super.showContextMenuForSelection(sender) }
        menu.popUp(positioning: nil, at: NSPoint(x: card.minX, y: card.minY + MacTokens.space8), in: self)
    }

    /// A press on a post, or in the room it keeps; true when it was one.
    func pressPost(_ event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        let gap = isEditable ? postAboveGap(at: point) : nil
        if gap == nil, let post = post(at: point) {
            placeGrip(at: point)
            let drags = isEditable && !grip.isHidden && grip.line.location == post.range.location
            pressedPost = PostPress(target: target(on: post, at: point), origin: event.locationInWindow, drags: drags)
            if drags { grip.mouseDown(with: event) }
            return true
        }
        guard isEditable, let above = gap ?? lastPost(above: point) else { return false }
        window?.makeFirstResponder(self)
        writeUnder(above)
        return true
    }

    private func target(on post: PostBlock.Post, at point: NSPoint) -> PostPress.Target? {
        if let source = photo(at: point) { return .picture(source) }
        if let note = attribute(.macLink, at: point) as? String { return .note(note) }
        if let link = (attribute(.macURL, at: point) as? String).flatMap(URL.init(string:)) { return .web(link) }
        return address(of: post).map(PostPress.Target.post)
    }

    /// The name, as written, of a post's picture under `point`.
    private func photo(at point: NSPoint) -> String? {
        guard let image = drawnPost(at: point)?.fragment as? MacImageFragment, let embed = image.embed, let box = image.boxes.first else { return nil }
        let origin = image.layoutFragmentFrame.origin
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        return box.offsetBy(dx: origin.x, dy: origin.y).contains(local) ? embed.pictures.first?.source : nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press = pressedPost else { return super.mouseDragged(with: event) }
        if press.drags { grip.mouseDragged(with: event) }
    }

    /// The end of a press on a post: a drag lands, a click opens.
    func releasePost(_ press: PostPress, _ event: NSEvent) {
        if grip.dragging { return grip.mouseUp(with: event) }
        let (from, to) = (press.origin, event.locationInWindow)
        guard !forceTaken, hypot(to.x - from.x, to.y - from.y) <= BlockGrip.clickRoom else { return }
        let flip = event.modifierFlags.contains(.option)
        switch press.target {
        case .post(let url), .web(let url): openAddress(url, flip: flip)
        case .note(let name): onLink?(name)
        case .picture(let source): onOpenPicture?(source)
        case nil: break
        }
    }

    /// X's logo under the pointer lights up and says what it does.
    func hoverLogo(at point: NSPoint?) {
        let now = point.flatMap(postLogo(at:))?.range.location
        guard now != hoveredLogo else { return }
        let old = hoveredLogo
        hoveredLogo = now
        toolTip = now == nil ? nil : "Open on X"
        for start in [old, now].compactMap({ $0 }) where start < (string as NSString).length { redrawLine(of: NSRange(location: start, length: 1)) }
    }

    func address(of post: PostBlock.Post) -> URL? {
        PostBlock.address(of: post, in: string as NSString).flatMap(URL.init(string:))
    }

    // MARK: The selected post

    /// The caret never stands in a post and a selection takes it whole, but
    /// while a word is composed or a block verb runs.
    var closesPosts: Bool { postWords == nil && !hasMarkedText() && session?.caretRulesOff != true }

    /// The post the selection is.
    var selectedPost: PostBlock.Post? {
        let selection = selectedRange()
        guard selection.length > 0, let text = textStorage?.mutableString else { return nil }
        return PostBlock.selected(selection, in: text)
    }

    /// Selects the post at `location` whole; false when there is none.
    @discardableResult
    func selectPost(at location: Int) -> Bool {
        guard let post = PostBlock.at(location, in: string as NSString) else { return false }
        window?.makeFirstResponder(self)
        setSelectedRange(post.range)
        return true
    }

    /// Esc on a selected post: the caret under it, or above the note's last.
    func deselectPost() -> Bool {
        guard let post = selectedPost else { return false }
        for edge in [NSMaxRange(post.range), post.range.location] where selectedRange().length > 0 {
            setSelectedRange(NSRange(location: edge, length: 0))
        }
        return true
    }

    /// The accent ring around the selected post, where its card is now.
    func placePostRing() {
        guard let post = selectedPost, let card = postCard(post) else { return postRing.removeFromSuperview() }
        if postRing.superview == nil { addSubview(postRing) }
        let frame = card.insetBy(dx: -PostRing.width, dy: -PostRing.width)
        if postRing.frame != frame { postRing.frame = frame }
    }

    // MARK: The keyboard

    /// A key, a paste or a deletion over `range` that meets a post; true when
    /// it is done here.
    func changeAtPost(_ range: NSRange, _ typed: String) -> Bool {
        guard closesPosts, isEditable,
              let change = PostBlock.change(range, typing: typed, caret: selectedRange(), opened: openedLine, in: string as NSString) else { return false }
        switch change {
        case .edit(let edit):
            if !typed.isEmpty, let post = selectedPost, post.range == range { writeUnder(post, typed) } else { apply(edit) }
        case .select(let post, let line):
            guard session?.editStaysInZoom(post) != false else { return false }
            if let line { type("", in: line, caret: line.location) }
            setSelectedRange(post)
        }
        return true
    }

    /// Backspace right under a post, Delete right above one: the post is
    /// selected first. True when it was.
    func selectPostBeside(forward: Bool) -> Bool {
        let caret = selectedRange()
        guard caret.length == 0, forward ? caret.location < (string as NSString).length : caret.location > 0 else { return false }
        return changeAtPost(NSRange(location: forward ? caret.location : caret.location - 1, length: 1), "")
    }

    /// Whether a post stands right above or right under the caret's line.
    var isBesidePost: Bool {
        let text = string as NSString
        let line = BlockModel.line(at: selectedRange().location, in: text)
        return line.location > 0 && PostBlock.at(line.location - 1, in: text) != nil || PostBlock.at(NSMaxRange(line), in: text) != nil
    }

    /// `typed` on a line of its own under the post, the caret after it.
    func writeUnder(_ post: PostBlock.Post, _ typed: String = "") {
        let text = string as NSString, edit = PostBlock.writing(typed, under: post, in: text)
        let opened = PostBlock.Opened(edit, under: post, in: text)
        apply(edit)
        openedLine = opened
        scrollRangeToVisible(selectedRange())
    }

    /// Tab and ⇧Tab on a selected post nest it as a block.
    func nestPost(by step: Int) -> Bool {
        guard let post = selectedPost else { return false }
        let text = string as NSString, line = BlockModel.line(at: post.range.location, in: text)
        let isNested = text.character(at: line.location) == 32 || text.character(at: line.location) == 9
        guard let session, step > 0 ? BlockModel.canIndent(line, in: text) : isNested else { NSSound.beep(); return true }
        session.nest([post.item], by: step)
        return true
    }

    /// A shortcut on a selected post: ⌘Return opens it on X, a list goes on a
    /// line under it, and what styles words has none here. True when done.
    func runOnPost(_ event: NSEvent) -> Bool {
        guard let post = selectedPost else { return false }
        if let key = BlockKey(event) {
            switch key {
            case .nest(let step): return nestPost(by: step)
            case .heading: NSSound.beep(); return true
            case .numbers, .bullets, .checklist: writeUnder(post); return false
            }
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch (flags, event.charactersIgnoringModifiers?.lowercased() ?? "") {
        case (.command, "\r"):
            if let address = address(of: post) { openAddress(address, flip: false) }
            return true
        case (.command, "b"), (.command, "i"), (.command, "e"), (.command, "k"),
             ([.command, .shift], "x"), ([.command, .shift], "h"), ([.command, .option], "p"):
            NSSound.beep()
            return true
        case ([.command, .shift], "k"):
            writeUnder(post)
            return false
        default:
            return false
        }
    }

    // MARK: Its words

    /// Copy text: the post's words alone, no byline and no pictures.
    func copyWords(ofPostAt start: Int) {
        let text = string as NSString
        guard let post = PostBlock.at(start, in: text) else { return }
        RichText.copy(PostBlock.plainText(of: post, in: text), to: clipboard)
    }

    /// Edit text: the post's words as fields on its card. Meanwhile the note
    /// has nothing selected: without the keyboard AppKit paints a selection in
    /// its own grey, which the card's fill lets through.
    func editWords(ofPostAt start: Int) {
        postWords?.finish()
        guard isEditable, let styler, let post = PostBlock.at(start, in: string as NSString) else { return }
        hideGrip()
        let before = selectedRange(), parked = NSRange(location: post.range.location, length: 0)
        postWords = MacPostWords(post: post, in: self, styler: styler) { [weak self] edit in
            guard let self else { return }
            postWords = nil
            // The caret a click just placed stays where it was put.
            var selection = selectedRange() == parked ? before : selectedRange()
            if let edit {
                selection = edit.moved(selection)
                type(edit.text, in: edit.range, caret: selection.location)
            }
            setSelectedRange(selection)
        }
        if postWords != nil { setSelectedRange(parked) }
    }
}

/// The accent ring a selected post wears, as a selected picture's.
final class PostRing: NSView {
    static let width: CGFloat = 2

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = Self.width
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.borderColor = MacTokens.ns(.accent).cgColor
        layer?.cornerRadius = MacTokens.radiusXl + Self.width
    }

    /// It never takes a click from the card.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
