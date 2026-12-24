import UIKit

/// Saved X posts as closed blocks (`PostBlock`): where a touch on one goes,
/// what the keyboard does beside one or on a selected one, and Edit text.
extension NoteEditor.Coordinator {
    // MARK: Where the posts are

    /// The post whose drawn card holds `point`; nil in the room around it and
    /// on the person's own words under it.
    func post(at point: CGPoint, in view: UITextView) -> PostBlock.Post? { touched(at: point, in: view, PostBlock.at) }

    /// The post whose card is drawn at `point`, the person's words under it included.
    private func postCard(at point: CGPoint, in view: UITextView) -> PostBlock.Post? { touched(at: point, in: view, PostBlock.card) }

    private func touched(at point: CGPoint, in view: UITextView, _ find: (Int, NSString, LazyWalks?) -> PostBlock.Post?) -> PostBlock.Post? {
        guard let hit = fragment(at: point, in: view), let card = hit.fragment.card, card.filled,
              hit.point.y >= (card.first ? card.marginAbove : 0), hit.point.y <= hit.fragment.cardHeight(card),
              let content = view.textLayoutManager?.textContentManager else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: hit.fragment.rangeInElement.location)
        return find(offset, view.textStorage.string as NSString, nil)
    }

    /// Where the X logo under the finger (44 pt across) draws its button. A
    /// tap there opens the post as one anywhere on the card does.
    func postLogo(at point: CGPoint, in view: UITextView) -> CGRect? {
        guard let hit = fragment(at: point, in: view), let button = hit.fragment.logoButton,
              button.insetBy(dx: (button.width - 44) / 2, dy: (button.height - 44) / 2).contains(hit.point) else { return nil }
        return button.offsetBy(dx: point.x - hit.point.x, dy: point.y - hit.point.y)
    }

    /// The post `point` asks for an empty line under: the upper of two in a
    /// row for a touch between them (a few points into each card included: the
    /// finger is wider than the room), or the note's last block for one on the
    /// page under it.
    func postToWriteUnder(at point: CGPoint, in view: UITextView) -> PostBlock.Post? {
        let reach = Tokens.space3 + Tokens.space1
        if let above = PostBlock.gap(from: postCard(at: CGPoint(x: point.x, y: point.y - reach), in: view),
                                     to: postCard(at: CGPoint(x: point.x, y: point.y + reach), in: view)) { return above }
        guard let last = PostBlock.last(in: view.textStorage.string as NSString),
              let card = blockSelector?.postCard(last), point.y > card.maxY else { return nil }
        return last
    }

    /// The post the selection is.
    func selectedPost(in view: UITextView) -> PostBlock.Post? {
        PostBlock.selected(view.selectedRange, in: view.textStorage.string as NSString)
    }

    func open(_ post: PostBlock.Post, in view: UITextView) {
        guard let address = PostBlock.address(of: post, in: view.textStorage.string as NSString) else { return }
        openExternally(address)
    }

    /// "Open on X" for each post on the screen: its logo is drawn, so VoiceOver
    /// finds it among the note's actions.
    func openPostActions(in view: NoteTextView) -> [UIAccessibilityCustomAction] {
        guard blockSelector?.active != true, let shown = view.textOnScreen(around: 0) else { return [] }
        var actions: [UIAccessibilityCustomAction] = []
        view.textStorage.enumerateAttribute(.koreByline, in: shown) { value, range, _ in
            guard let byline = value as? XByline, let post = PostBlock.at(range.location, in: view.textStorage.string as NSString) else { return }
            actions.append(UIAccessibilityCustomAction(name: "Open \(byline.name)'s post on X") { [weak self, weak view] _ in
                guard let self, let view else { return false }
                open(post, in: view)
                return true
            })
        }
        return actions
    }

    /// The logo or the card under the finger dips, never both. A link or a
    /// photo on it has its own answer.
    func pressPost(at point: CGPoint, in view: NoteTextView) {
        guard blockSelector?.active != true, view.postWords == nil else { return }
        if let logo = postLogo(at: point, in: view) { return postPress.begin(logo, .logo, in: view) }
        guard let post = post(at: point, in: view),
              image(at: point, in: view) == nil, link(at: point, in: view, key: .koreURL) == nil,
              let card = blockSelector?.postCard(post) else { return }
        postPress.begin(card, .card, in: view)
    }

    // MARK: The keyboard

    /// Keeps the caret and the selection's edges out of the posts; true when
    /// it moved them.
    func keepOutOfPosts(_ view: UITextView) -> Bool {
        guard !placesFreely, view.markedTextRange == nil else { return false }
        let proposed = view.selectedRange
        let snapped = PostBlock.snap(proposed, previous: lastSelection ?? proposed, in: view.textStorage.string as NSString, zoom: styler.zoom)
        guard snapped != proposed else { return false }
        view.selectedRange = snapped
        return true
    }

    /// A key, a paste or a deletion that meets a post; true when it is done here.
    func changeAtPost(_ range: NSRange, _ typed: String, in view: UITextView) -> Bool {
        switch PostBlock.change(range, typing: typed, caret: view.selectedRange, opened: openedLine, in: view.textStorage.string as NSString) {
        case nil:
            return false
        case .select(let post, let line):
            if let line { view.edit(line, "") }
            view.selectedRange = post
            if line != nil { textViewDidChange(view) }
        case .edit(let edit):
            let post = selectedPost(in: view).flatMap { $0.range == range ? $0 : nil }
            if let post, !typed.isEmpty { writeUnder(post, typed, in: view); return true }
            write(edit, in: view)
            if post != nil { Haptics.impact(.light) }
        }
        return true
    }

    /// `typed` on a line of its own under the post, the caret after it.
    func writeUnder(_ post: PostBlock.Post, _ typed: String = "", in view: UITextView) {
        if !view.isFirstResponder { view.becomeFirstResponder() }
        let text = view.textStorage.string as NSString, edit = PostBlock.writing(typed, under: post, in: text)
        let opened = PostBlock.Opened(edit, under: post, in: text)
        write(edit, in: view)
        openedLine = opened
    }

    private func write(_ edit: PostBlock.Edit, in view: UITextView) {
        // Read by the edit itself. Set after it, the next key paid for the whole
        // page (50 ms): a line that only comes in is styled with its neighbours.
        if edit.range.length > 0 { styler.needsFullRestyle = true }
        apply(edit, in: view)
        textViewDidChange(view)
        (view as? NoteTextView)?.revealCaret()
    }

    /// A format bar tool with a post selected: a step moves it, a tool that
    /// writes goes on a line under it, the rest have nothing to act on. True
    /// when it is done here.
    func applyToPost(_ action: FormatBar.Action, in view: UITextView) -> Bool {
        guard let post = selectedPost(in: view) else { return false }
        switch action {
        case .slash, .list, .task, .link, .tag, .image: writeUnder(post, in: view); return false
        case .dismiss: return false
        case .outdent: step(post, in: view) { self.shiftIndent(by: -1, in: view); self.renumber(around: view.selectedRange.location, in: view) }
        case .indent: step(post, in: view) { self.shiftIndent(by: 1, in: view); self.renumber(around: view.selectedRange.location, in: view) }
        case .moveUp: step(post, in: view) { self.moveBlock(up: true, in: view) }
        case .moveDown: step(post, in: view) { self.moveBlock(up: false, in: view) }
        case .bold, .italic, .strike, .code, .highlight, .webLink: Haptics.notify(.warning)
        }
        return true
    }

    /// The same for a hardware shortcut. ⌘Return opens the post on X.
    func runOnPost(_ command: NoteTextView.Command, in view: UITextView) -> Bool {
        guard let post = selectedPost(in: view) else { return false }
        switch command {
        case .toggleDone: open(post, in: view); return true
        case .key(.tab), .indent: return applyToPost(.indent, in: view)
        case .key(.backtab), .outdent: return applyToPost(.outdent, in: view)
        case .key: return changeAtPost(view.selectedRange, "\n", in: view)
        case .moveUp: return applyToPost(.moveUp, in: view)
        case .moveDown: return applyToPost(.moveDown, in: view)
        case .bullets, .numbers, .checklist, .wikiLink: writeUnder(post, in: view); return false
        case .askAI, .zoomIn, .zoomOut, .moveBranch: return false
        case .format, .link, .heading, .circleTask, .foldHeading, .makePage: Haptics.notify(.warning); return true
        }
    }

    /// Moves the post as a block; it stays selected where it lands.
    private func step(_ post: PostBlock.Post, in view: UITextView, _ move: () -> Void) {
        let line = NSRange(location: post.range.location, length: 0), text = view.textStorage.string
        freely {
            view.selectedRange = line
            move()
            if view.textStorage.string != text {
                textViewDidChange(view)
                Haptics.selection()
            }
            let landed = PostBlock.at(view.selectedRange.location, in: view.textStorage.string as NSString)
            view.selectedRange = landed?.range ?? post.range
        }
        updateCapabilities(in: view)
        (view as? NoteTextView)?.updatePostRing()
    }

    /// Runs `work` with the caret free to stand on a post's line: code that
    /// moves a block reads which one from the caret.
    func freely<Result>(_ work: () -> Result) -> Result {
        let before = placesFreely
        placesFreely = true
        defer { placesFreely = before }
        return work()
    }

    // MARK: Edit text

    /// Writes the words open for editing into the note.
    func closePostWords() { (textView as? NoteTextView)?.postWords?.finish() }

    /// Opens the words of the post at `start` for editing, in the card.
    func editWords(at start: Int) {
        guard let view = textView as? NoteTextView else { return }
        view.postWords?.finish()
        guard let post = PostBlock.at(start, in: view.textStorage.string as NSString) else { return }
        view.postWords = PostWords(post: post, in: view, styler: styler) { [weak self, weak view] edit in
            guard let view else { return }
            view.postWords = nil
            guard let self, let edit else { return }
            // The caret a tap just placed under the post stays where it was put.
            let selection = edit.moved(view.selectedRange)
            view.edit(edit.range, edit.text)
            view.selectedRange = selection
            self.blocksEdited()
        }
    }
}
