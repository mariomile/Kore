import UIKit

/// Saved X posts as closed blocks (`PostBlock`): where a touch on one goes,
/// what the keyboard does beside one or on a selected one, and Edit text.
extension NoteEditor.Coordinator {
    // MARK: Where the posts are

    /// The post whose drawn card holds `point`; nil in the room around it and
    /// on the person's own words under it.
    func post(at point: CGPoint, in view: UITextView) -> PostBlock.Post? {
        guard let hit = fragment(at: point, in: view), let card = hit.fragment.card, card.filled,
              hit.point.y >= (card.first ? card.marginAbove : 0), hit.point.y <= hit.fragment.cardHeight(card),
              let content = view.textLayoutManager?.textContentManager else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: hit.fragment.rangeInElement.location)
        return PostBlock.at(offset, in: view.textStorage.string as NSString)
    }

    /// The upper of two posts in a row when `point` is in the room between
    /// them, a few points into each card included: the finger is wider than it.
    func postAboveGap(at point: CGPoint, in view: UITextView) -> PostBlock.Post? {
        let reach = Tokens.space3 + Tokens.space1
        guard let above = post(at: CGPoint(x: point.x, y: point.y - reach), in: view),
              let under = post(at: CGPoint(x: point.x, y: point.y + reach), in: view), above != under else { return nil }
        let between = NSRange(location: NSMaxRange(above.item), length: max(0, under.range.location - NSMaxRange(above.item)))
        // More blank lines than the block break: an empty line is there already.
        return between.length <= 1 ? above : nil
    }

    /// The post `point` asks for an empty line under: the upper of two in a
    /// row, or the note's last block when the touch is on the page under it.
    func postToWriteUnder(at point: CGPoint, in view: UITextView) -> PostBlock.Post? {
        if let above = postAboveGap(at: point, in: view) { return above }
        let text = view.textStorage.string as NSString
        let end = text.length > 0 && text.character(at: text.length - 1) == 10 ? text.length - 1 : text.length
        guard let last = PostBlock.at(end, in: text), let card = blockSelector?.postCard(last), point.y > card.maxY else { return nil }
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

    /// The card under the finger dips. A link or a photo on it has its own answer.
    func pressPost(at point: CGPoint, in view: NoteTextView) {
        guard blockSelector?.active != true, view.postWords == nil, let post = post(at: point, in: view),
              image(at: point, in: view) == nil, link(at: point, in: view, key: .koreURL) == nil,
              let card = blockSelector?.postCard(post) else { return }
        postPress.begin(card, in: view)
    }

    // MARK: The keyboard

    /// Keeps the caret and the selection's edges out of the posts; true when
    /// it moved them.
    func keepOutOfPosts(_ view: UITextView) -> Bool {
        guard !placesFreely, view.markedTextRange == nil else { return false }
        let proposed = view.selectedRange
        let snapped = PostBlock.snap(proposed, previous: lastSelection ?? proposed, in: view.textStorage.string as NSString)
        guard snapped != proposed else { return false }
        view.selectedRange = snapped
        return true
    }

    /// A key, a paste or a deletion that meets a post; true when it is done here.
    func changeAtPost(_ range: NSRange, _ typed: String, in view: UITextView) -> Bool {
        let text = view.textStorage.string as NSString
        if let post = PostBlock.selected(range, in: text) {
            if typed.isEmpty { delete(post, in: view) } else { writeUnder(post, typed == "\n" ? "" : typed, in: view) }
            return true
        }
        if range.length == 0 {
            guard !typed.isEmpty, let post = PostBlock.at(range.location, in: text) else { return false }
            writeUnder(post, typed == "\n" ? "" : typed, in: view)
            return true
        }
        if typed.isEmpty, range.length == 1, view.selectedRange.length == 0 {
            if view.selectedRange.location == range.location {
                guard let post = PostBlock.forwardDelete(at: range.location, in: text) else { return false }
                view.selectedRange = post
                return true
            }
            guard let back = PostBlock.backspace(at: NSMaxRange(range), in: text) else { return false }
            if let line = back.remove { view.edit(line, "") }
            view.selectedRange = back.select
            if back.remove != nil { textViewDidChange(view) }
            return true
        }
        // A word or a line deleted into a post selects it instead.
        if let cut = PostBlock.cut(by: range, in: text) {
            view.selectedRange = cut.range
            return true
        }
        let spared = PostBlock.sparing(range, writing: typed, in: text)
        guard spared != range else { return false }
        view.edit(spared, typed)
        view.selectedRange = NSRange(location: spared.location + (typed as NSString).length, length: 0)
        textViewDidChange(view)
        return true
    }

    /// `typed` on a line of its own under the post, the caret after it.
    func writeUnder(_ post: PostBlock.Post, _ typed: String = "", in view: UITextView) {
        let edit = PostBlock.lineUnder(post, in: view.textStorage.string as NSString)
        if !view.isFirstResponder { view.becomeFirstResponder() }
        if !(edit.text + typed).isEmpty { view.edit(edit.range, edit.text + typed) }
        view.selectedRange = NSRange(location: edit.caret + (typed as NSString).length, length: 0)
        textViewDidChange(view)
        (view as? NoteTextView)?.revealCaret()
    }

    private func delete(_ post: PostBlock.Post, in view: UITextView) {
        let edit = PostBlock.deletion(of: post, in: view.textStorage.string as NSString)
        view.edit(edit.range, edit.text)
        view.selectedRange = NSRange(location: edit.caret, length: 0)
        styler.needsFullRestyle = true
        textViewDidChange(view)
        (view as? NoteTextView)?.revealCaret()
        Haptics.impact(.light)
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
        case .tab, .indent: return applyToPost(.indent, in: view)
        case .shiftTab, .outdent: return applyToPost(.outdent, in: view)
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
            var selection = view.selectedRange
            if selection.location >= NSMaxRange(edit.range) { selection.location += (edit.text as NSString).length - edit.range.length }
            view.edit(edit.range, edit.text)
            view.selectedRange = selection
            self.blocksEdited()
        }
    }
}
