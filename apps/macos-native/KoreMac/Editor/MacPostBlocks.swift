import AppKit

/// Saved X posts as closed blocks in the Mac editor (`PostBlock`, the rules
/// the iPhone shares): where a click on one goes, what the keyboard does
/// beside one or on a selected one, and the ring a selected one wears.
extension MacNoteTextView {
    // MARK: Where the posts are

    /// The post whose drawn card holds `point`; nil in the room around it and
    /// on the person's own words under it.
    func post(at point: NSPoint) -> PostBlock.Post? {
        guard let hit = drawnPost(at: point), let start = hit.fragment.paragraphStart else { return nil }
        return PostBlock.at(start, in: string as NSString)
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

    /// The post a click at `point` asks for an empty line under: the upper of
    /// two in a row for one in the room between them (a few points into each
    /// card included), or the note's last block for one on the page under it.
    private func postToWriteUnder(at point: NSPoint) -> PostBlock.Post? {
        let reach = 3 * MacBlock.outer, text = string as NSString
        if let above = post(at: NSPoint(x: point.x, y: point.y - reach)),
           let under = post(at: NSPoint(x: point.x, y: point.y + reach)), above != under {
            // More blank lines than the block break: an empty line is there already.
            return under.range.location - NSMaxRange(above.item) <= 1 ? above : nil
        }
        let end = text.length > 0 && text.character(at: text.length - 1) == 10 ? text.length - 1 : text.length
        guard let last = PostBlock.at(end, in: text), let card = postCard(last), point.y > card.maxY else { return nil }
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

    /// A press on a post, or in the room it keeps; true when it was one.
    func pressPost(_ event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        if let post = post(at: point) {
            placeGrip(at: point)
            let drags = isEditable && !grip.isHidden && grip.line.location == post.range.location
            pressedPost = PostPress(target: target(on: post, at: point), origin: event.locationInWindow, drags: drags)
            if drags { grip.mouseDown(with: event) }
            return true
        }
        guard isEditable, let above = postToWriteUnder(at: point) else { return false }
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

    /// The post under the pointer says a click opens it.
    func hoverPost(at point: NSPoint?) {
        let now = point.flatMap(post(at:))?.range.location
        guard now != hoveredPost else { return }
        let old = hoveredPost
        hoveredPost = now
        for start in [old, now].compactMap({ $0 }) where start < (string as NSString).length { redrawLine(of: NSRange(location: start, length: 1)) }
    }

    func address(of post: PostBlock.Post) -> URL? {
        PostBlock.address(of: post, in: string as NSString).flatMap(URL.init(string:))
    }

    // MARK: The selected post

    /// The caret never stands in a post and a selection takes it whole, but
    /// while a word is composed, Find shows a match, or a block verb runs.
    var closesPosts: Bool { !hasMarkedText() && session?.caretRulesOff != true && !isFinding }

    /// The post the selection is.
    var selectedPost: PostBlock.Post? { PostBlock.selected(selectedRange(), in: string as NSString) }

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
        guard closesPosts, isEditable else { return false }
        let text = string as NSString
        if let post = PostBlock.selected(range, in: text) {
            if typed.isEmpty {
                let edit = PostBlock.deletion(of: post, in: text)
                type(edit.text, in: edit.range, caret: edit.caret)
            } else {
                writeUnder(post, typed == "\n" ? "" : typed)
            }
            return true
        }
        guard range.length > 0 else {
            guard !typed.isEmpty, let post = PostBlock.at(range.location, in: text) else { return false }
            writeUnder(post, typed == "\n" ? "" : typed)
            return true
        }
        if let cut = PostBlock.cut(by: range, in: text) {
            setSelectedRange(cut.range)
            return true
        }
        let spared = PostBlock.sparing(range, writing: typed, in: text)
        guard spared != range else { return false }
        type(typed, in: spared, caret: spared.location + (typed as NSString).length)
        return true
    }

    /// Backspace right under a post, Delete right above one: the post is
    /// selected first. True when it was.
    func selectPostBeside(forward: Bool) -> Bool {
        let caret = selectedRange(), text = string as NSString
        guard closesPosts, isEditable, caret.length == 0 else { return false }
        let back = forward ? nil : PostBlock.backspace(at: caret.location, in: text)
        guard let post = forward ? PostBlock.forwardDelete(at: caret.location, in: text) : back?.select,
              session?.editStaysInZoom(post) != false else { return false }
        if let line = back?.remove { type("", in: line, caret: line.location) }
        setSelectedRange(post)
        return true
    }

    /// Whether a post stands right above or right under the caret's line.
    var isBesidePost: Bool {
        let text = string as NSString
        let line = BlockModel.line(at: selectedRange().location, in: text)
        return line.location > 0 && PostBlock.at(line.location - 1, in: text) != nil || PostBlock.at(NSMaxRange(line), in: text) != nil
    }

    /// `typed` on a line of its own under the post, the caret after it.
    func writeUnder(_ post: PostBlock.Post, _ typed: String = "") {
        let edit = PostBlock.lineUnder(post, in: string as NSString)
        let written = edit.text + typed
        if written.isEmpty { setSelectedRange(NSRange(location: edit.caret, length: 0)) } else {
            type(written, in: edit.range, caret: edit.caret + (typed as NSString).length)
        }
        scrollRangeToVisible(selectedRange())
    }

    /// Tab and ⇧Tab on a selected post nest it as a block.
    func nestPost(by step: Int) -> Bool {
        guard let post = selectedPost else { return false }
        let text = string as NSString, line = BlockModel.line(at: post.range.location, in: text)
        let isNested = text.character(at: line.location) == 32 || text.character(at: line.location) == 9
        guard let session, step > 0 ? BlockModel.canIndent(line, in: text) : isNested else { NSSound.beep(); return true }
        session.indent(post.item, by: step)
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
        RichText.copy(PostBlock.words(of: post, in: text).map(\.text).joined(separator: "\n\n"))
    }

    /// Edit text: the post's words as fields on its card.
    func editWords(ofPostAt start: Int) {
        postWords?.finish()
        guard isEditable, let styler, let post = PostBlock.at(start, in: string as NSString) else { return }
        hideGrip()
        postWords = MacPostWords(post: post, in: self, styler: styler) { [weak self] edit in
            guard let self else { return }
            postWords = nil
            guard let edit else { return }
            // The caret a click just placed stays where it was put.
            var selection = selectedRange()
            if selection.location >= NSMaxRange(edit.range) { selection.location += (edit.text as NSString).length - edit.range.length }
            type(edit.text, in: edit.range, caret: selection.location)
            setSelectedRange(selection)
        }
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
