import UIKit

/// The caret, the scroll and the finger: what a tap or a hold lands on, checkboxes, and a tag's menu.
extension NoteEditor.Coordinator {
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        (scrollView as? NoteTextView)?.picked = nil
        return true
    }

    /// The card stays by its slash while the page scrolls.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if ScrollProbe.on, let tlm = (scrollView as? UITextView)?.textLayoutManager {
            let vp = tlm.textViewportLayoutController.viewportBounds
            ScrollProbe.log(String(format: "tick offset=%.0f size=%.0f usage=%.0f viewport=%.0f..%.0f tracking=%d gap=%.0f", scrollView.contentOffset.y, scrollView.contentSize.height, tlm.usageBoundsForTextContainer.maxY, vp.minY, vp.maxY, scrollView.isTracking || scrollView.isDecelerating ? 1 : 0, ScrollProbe.blankGap(in: scrollView as! UITextView)))
        }
        if scrollView.isTracking || scrollView.isDecelerating { MotionWatch.shared.watch("scroll") }
        scrollView.reportToTabBar()
        player?.follow()
        // The title (under the header) slides into the bar as it leaves the page.
        let collapse = Self.titleCollapse(scrolled: scrollView.contentOffset.y + scrollView.adjustedContentInset.top,
                                          titleTop: textView?.textContainerInset.top ?? 0)
        if chrome.titleCollapse != collapse { chrome.titleCollapse = collapse }
        let past = collapse >= 0.5
        if chrome.pastTitle != past { chrome.pastTitle = past }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top > 1
        if chrome.scrolled != scrolled { chrome.scrolled = scrolled }
        guard let menu = slashMenu, let view = textView else { return }
        place(menu, in: view)
    }

    /// The title's way into the bar: 0 until its top reaches the bar, 1 once
    /// its line has passed under it, in tenths so a scroll redraws the bar
    /// at most ten times on the way.
    static func titleCollapse(scrolled: CGFloat, titleTop: CGFloat) -> CGFloat {
        let span: CGFloat = 44
        let raw = (scrolled - (titleTop - Tokens.space1)) / span
        return (min(1, max(0, raw)) * 10).rounded() / 10
    }

    /// The web link under `point` for "Show link as", and where it draws
    /// in the text view: a card's frame, a mention's or address's words.
    func linkSpot(at point: CGPoint, in view: UITextView) -> (spot: LinkSpot, rect: CGRect)? {
        let text = view.textStorage.string as NSString
        if let hit = fragment(at: point, in: view), let frame = hit.fragment.linkCardFrame, frame.contains(hit.point),
           let element = hit.fragment.textElement?.elementRange, let content = view.textLayoutManager?.textContentManager {
            let offset = content.offset(from: content.documentRange.location, to: element.location)
            guard let spot = LinkLooks.spot(in: text, at: offset) else { return nil }
            let origin = hit.fragment.layoutFragmentFrame.origin
            return (spot, frame.offsetBy(dx: origin.x + view.textContainerInset.left, dy: origin.y + view.textContainerInset.top))
        }
        guard link(at: point, in: view, key: .koreURL) != nil, let position = view.closestPosition(to: point) else { return nil }
        let offset = view.offset(from: view.beginningOfDocument, to: position)
        guard let spot = LinkLooks.spot(in: text, at: offset),
              let start = view.position(from: view.beginningOfDocument, offset: spot.range.location),
              let end = view.position(from: start, offset: spot.range.length),
              let range = view.textRange(from: start, to: end) else { return nil }
        // The drawn words (hidden syntax has no width): the pill's room around them.
        let rects = view.selectionRects(for: range).map(\.rect).filter { $0.width > 1 }
        guard let first = rects.first else { return nil }
        let union = rects.dropFirst().reduce(first) { $0.union($1) }
        let pad: CGFloat = spot.look == .mention ? 8 : 4
        return (spot, union.insetBy(dx: -pad, dy: -4))
    }

    /// The caret's line shows its Markdown; when the caret changes line,
    /// the old line goes clean and the new one opens up.
    func textViewDidChangeSelection(_ textView: UITextView) {
        PerfBench.enter()
        defer { PerfBench.leave() }
        if styler.composing, textView.markedTextRange == nil { styler.finishComposing(textView.textStorage) }
        // An empty last line takes its look from the typing attributes,
        // which keep the line above's (a list's indent): plain text there.
        let length = textView.textStorage.length
        if textView.selectedRange == NSRange(location: length, length: 0),
           length == 0 || (textView.textStorage.string as NSString).character(at: length - 1) == 10 {
            textView.typingAttributes = styler.baseAttributes
        }
        if let substitution, textView.selectedRange != NSRange(location: NSMaxRange(substitution.range), length: 0) { self.substitution = nil }
        if let openedLine, caretLine(textView.textStorage.string as NSString, textView.selectedRange.location).location != openedLine.line { self.openedLine = nil }
        (textView as? NoteTextView)?.updateCaret()
        (textView as? NoteTextView)?.selectionDisplay.selectionChanged()
        if FocusMode.shared.active { FocusMode.light(textView, active: true) }
        let selected = textView.selectedRange
        // Without the keyboard the selection is gone: a scroll that ends over
        // it closes it only under a caret.
        let dismissMode: UIScrollView.KeyboardDismissMode = selected.length > 0 ? .none : .interactive
        if textView.keyboardDismissMode != dismissMode { textView.keyboardDismissMode = dismissMode }
        // A caret is never a post, and asking walks up its list: not at each key.
        let isPost = selected.length > 0 && selectedPost(in: textView) != nil
        // Nor do a divider and a picture have words to mark.
        let isThing = selected.length > 0 && DrawnLine.before(NSMaxRange(selected), in: textView.textStorage.string as NSString) == selected
        bar?.turn(to: isPost || isThing ? .caret : FormatBar.Target(selected, in: textView.textStorage.string as NSString))
        if selected.length > 0 {
            let text = textView.textStorage.string as NSString
            bar?.setActive(InlineFormat.applied(in: text, selection: selected, open: styler.openPages))
        }
        guard textView.isFirstResponder else { return }
        if keepOutOfProperties(textView) || goOn(in: textView) || keepOutOfPosts(textView) { return }
        CaretMemory.remember(textView.selectedRange, for: path)
        // The caret never rests in what a line of a list starts with, out of sight.
        let selection = textView.selectedRange
        defer { lastSelection = textView.selectedRange }
        // Nor does a selection's moving edge: Shift-arrows step over it,
        // forward to the item's text, back to the line start.
        if selection.length > 0, let last = lastSelection {
            let end = NSMaxRange(selection)
            let movedEnd = selection.location == last.location
            let edge = movedEnd ? end : selection.location
            let previous = movedEnd ? NSMaxRange(last) : last.location
            // The same over the mark a page's line ends with.
            let isHiding = { (run: NSRange) in edge > run.location && edge < NSMaxRange(run) }
            if let run = hiddenLead(around: edge, in: textView).flatMap({ isHiding($0) ? $0 : nil }) ?? pageMark(around: edge, in: textView)
                ?? (textView as? NoteTextView)?.gapBetweenCells(around: edge), isHiding(run) {
                let snapped = edge >= previous ? NSMaxRange(run) : run.location
                let next = movedEnd
                    ? NSRange(location: selection.location, length: snapped - selection.location)
                    : NSRange(location: snapped, length: end - snapped)
                // A selection wholly inside it has no edge to move.
                if next.length > 0, NSMaxRange(next) <= textView.textStorage.length {
                    textView.selectedRange = next
                    return
                }
            }
        }
        if selection.length == 0, let lead = hiddenLead(around: selection.location, in: textView), NSLocationInRange(selection.location, lead) {
            let words = NSMaxRange(lead), above = lead.location - 1
            // Left from the first letter goes on to the line above, as from any other line's.
            let isLeft = lastSelection == NSRange(location: words, length: 0) && selection.location == words - 1 && (textView as? NoteTextView)?.scroll.isTapped != true
            // Above the first line are the properties, no place for a caret.
            let first = max(styler.zoom?.location ?? 0, styler.textStart ?? 0)
            textView.selectedRange = NSRange(location: isLeft && above >= first ? above : words, length: 0)
            return
        }
        if selection.length == 0, let mark = pageMark(around: selection.location, in: textView), selection.location > mark.location {
            let text = textView.textStorage.string as NSString, isTapped = (textView as? NoteTextView)?.scroll.isTapped == true
            let place = BlockIds.step(over: mark, from: isTapped ? nil : lastSelection, to: selection.location,
                                      within: styler.zoom ?? NSRange(location: 0, length: text.length), in: text)
            textView.selectedRange = NSRange(location: place, length: 0)
            return
        }
        if selection.length == 0, textView.markedTextRange == nil,
           let place = TableKeys.pastDashes(selection.location, from: lastSelection?.location, in: textView.textStorage.string as NSString), place != selection.location {
            textView.selectedRange = NSRange(location: place, length: 0)
            return
        }
        moveCaret(to: textView.selectedRange.location, in: textView)
        // In an empty cell the caret has only what is out of sight beside it.
        if (textView.typingAttributes[.font] as? UIFont)?.pointSize ?? 99 <= 1, let note = textView as? NoteTextView,
           note.tableLine(at: selection.location) != nil, note.rowInCells(at: selection.location) == nil {
            textView.typingAttributes = styler.baseAttributes
        }
        // A table wider than the page follows the caret, or the end that moved.
        let edge = selection.movedEnd(since: lastSelection)
        (textView as? NoteTextView)?.revealCell(at: edge, isCaret: selection.length == 0)
        updateSuggestions(in: textView)
        updateCapabilities(in: textView)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        PerfBench.enter()
        defer { PerfBench.leave() }
        if keepOutOfProperties(textView) { return }
        moveCaret(to: textView.selectedRange.location, in: textView)
    }

    /// The caret and a selection's edges stay in the text: the properties
    /// above it are not drawn there. True when it moved them. Not while Undo
    /// or Redo runs: UIKit puts text back at the selection it sets.
    private func keepOutOfProperties(_ view: UITextView) -> Bool {
        let proposed = view.selectedRange
        guard view.markedTextRange == nil, let start = styler.textStart, proposed.location < start else { return false }
        if let undo = view.undoManager, undo.isUndoing || undo.isRedoing { return false }
        view.selectedRange = NSRange(location: start, length: max(NSMaxRange(proposed), start) - start)
        return true
    }

    /// The note's sections, read again when nobody is typing (the bar names
    /// none while the keyboard is up).
    func refreshOutline() {
        guard let view = textView as? NoteTextView else { return }
        let sections = NoteHeading.sections(in: view.textStorage.string)
        view.sections = sections
        view.chromeChanged()
        let has = !sections.isEmpty
        if chrome.hasOutline != has { chrome.hasOutline = has }
    }

    /// `[[#Heading]]`: scrolls to that section of this note, which may just
    /// be opening on it (`arriving`).
    func jumpToHeading(_ target: String, in view: NoteTextView, arriving: Bool = false) -> Bool {
        guard target.hasPrefix("#") else { return false }
        let name = target.dropFirst().trimmingCharacters(in: .whitespaces)
        let found = name.hasPrefix("^")
            ? Self.blockLocation(String(name.dropFirst()), in: view.textStorage.string)
            : NoteHeading.named(name, in: view.textStorage.string)?.location
        guard let found else {
            Haptics.notify(.warning)
            return true
        }
        Haptics.selection()
        view.reveal(found, arriving: arriving)
        return true
    }

    /// The start of the line a `^id` block marker ends (Obsidian block ids).
    static func blockLocation(_ id: String, in text: String) -> Int? {
        guard !id.isEmpty else { return nil }
        let ns = text as NSString
        var found: Int?
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byLines) { line, range, _, stop in
            guard let line = line?.trimmingCharacters(in: .whitespaces) else { return }
            if line == "^" + id || line.hasSuffix(" ^" + id) { found = range.location; stop.pointee = true }
        }
        return found
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        // The keyboard went down: what was typed is saved now.
        if pendingSave != nil { flush() }
        refreshOutline()
        hideSlash()
        guard let old = styler.caret else { return }
        styler.caret = nil
        styler.restyleLines(textView.textStorage, at: [old])
        inkMarks?.shownChanged()
    }

    func moveCaret(to offset: Int, in view: UITextView) {
        let text = view.textStorage.string as NSString
        // A word still being composed (Japanese, Chinese, dictation):
        // restyling under the keyboard's marked text breaks it.
        guard view.markedTextRange == nil else { return }
        let old = styler.caret
        styler.caret = offset
        guard text.length > 0 else { return }
        // The empty line after a final newline is a line of its own:
        // clamping it into the line above skipped the restyle when the
        // caret moved between them (an empty heading's `# ` stayed
        // collapsed under the caret, a blank line kept its 2 pt height).
        if let old, caretLine(text, old) == caretLine(text, offset) { return }
        styler.restyleLines(view.textStorage, at: [old, offset].compactMap { $0 }, apart: true)
        // A page or a formula shows its source under the caret, its card without it.
        web?.textChanged()
        inkMarks?.shownChanged()
    }

    /// A double tap on a wiki link: its word is selected, as on any text
    /// (Tauri opens a link on a single click only), and it does not open.
    @objc func linkDoubleTapped(_ g: UITapGestureRecognizer) {
        guard let view = textView, view.isEditable else { return }
        let point = g.location(in: view)
        guard let position = view.closestPosition(to: point) else { return }
        if !view.isFirstResponder { _ = view.becomeFirstResponder() }
        let word = view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
            ?? view.tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward))
        if let word { view.selectedTextRange = word }
    }

    /// On a link the single tap waits for the double tap to fail, judged
    /// by UIKit on the touches' own times (a timer of ours lost that race
    /// when the main thread was busy). Elsewhere a tap acts at once.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard g === linkTap, other === linkDoubleTap, let view = textView else { return false }
        return blockSelector?.active != true && link(at: g.location(in: view), in: view) != nil
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let view = textView else { return false }
        if g === linkDoubleTap { return blockSelector?.active != true && link(at: g.location(in: view), in: view) != nil }
        // While blocks are selected every tap adds or drops one, and no hold
        // of ours may keep a finger resting on a ring from sliding (RingSlide).
        if blockSelector?.active == true { return g is UITapGestureRecognizer }
        let point = g.location(in: view)
        // While a post's words are open, a tap on the post closes them; one
        // anywhere else places the caret there, which closes them too.
        if (view as? NoteTextView)?.postWords != nil { return post(at: point, in: view) != nil }
        if post(at: point, in: view) != nil || postToWriteUnder(at: point, in: view) != nil { return true }
        if let hit = fragment(at: point, in: view), hit.fragment.foldKey(at: hit.point) != nil { return true }
        return checkbox(at: point, in: view) != nil || bulletMarker(at: point, in: view) != nil
            || link(at: point, in: view) != nil || image(at: point, in: view) != nil
            || blockTap(at: point, in: view) != nil
            || linkCard(at: point, in: view) != nil || link(at: point, in: view, key: .koreURL) != nil
            || link(at: point, in: view, key: .koreTag) != nil
            || link(at: point, in: view, key: .koreFootnote) != nil
    }

    /// The `[[link]]` target (or, by `key`, the web address) under `point`.
    /// On the line being edited a tap places the caret instead, so the
    /// link stays editable.
    func link(at point: CGPoint, in view: UITextView, key: NSAttributedString.Key = .koreLink) -> String? {
        guard let position = view.closestPosition(to: point) else { return nil }
        let offset = view.offset(from: view.beginningOfDocument, to: position)
        let storage = view.textStorage
        for candidate in [offset, offset - 1] where candidate >= 0 && candidate < storage.length {
            var range = NSRange()
            guard let target = storage.attribute(key, at: candidate, effectiveRange: &range) as? String,
                  let start = view.position(from: view.beginningOfDocument, offset: range.location),
                  let end = view.position(from: start, offset: range.length),
                  let textRange = view.textRange(from: start, to: end) else { continue }
            // Editing this line (caret anywhere on it): the tap places the caret.
            if view.isFirstResponder, let caret = styler.caret {
                let text = storage.string as NSString
                let line = text.paragraphRange(for: NSRange(location: range.location, length: 0))
                if NSLocationInRange(caret, line) || caret == NSMaxRange(line) && caret == text.length { return nil }
            }
            let hit = view.selectionRects(for: textRange).contains { $0.rect.insetBy(dx: -4, dy: -6).contains(point) }
            return hit ? target : nil
        }
        return nil
    }

    /// The text view's own taps wait for ours. Ours never wait for each other
    /// here: `shouldRequireFailureOf` already orders them, and a second rule
    /// the other way round closes a circle, in which UIKit sometimes fails
    /// the double tap before its second touch and the link opens.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        if other === linkTap || other === linkDoubleTap { return false }
        // The block's press goes first (BlockDrag's own rule), and leaves the links to us.
        if other.delegate is BlockDrag { return false }
        return (other is UITapGestureRecognizer && other.view === textView) || (g is UILongPressGestureRecognizer && other is UILongPressGestureRecognizer && other.view === textView)
    }

    /// The `[ ]` box of the task line under `point`, if the point is in its gutter.
    func checkbox(at point: CGPoint, in view: UITextView) -> NSRange? {
        guard let position = view.closestPosition(to: point) else { return nil }
        let offset = view.offset(from: view.beginningOfDocument, to: position)
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
        let lineText = text.substring(with: line)
        guard let m = lineText.range(of: #"^\s*[-*+] "# + NoteMarks.box + #" "#, options: .regularExpression) else { return nil }
        let markerEnd = line.location + (String(lineText[m]) as NSString).length
        guard let textStart = view.position(from: view.beginningOfDocument, offset: markerEnd) else { return nil }
        guard point.x < view.caretRect(for: textStart).minX + 2 else { return nil }
        return NSRange(location: markerEnd - 3, length: 1)
    }

    /// The line start of the bullet or numbered item whose marker `point` is
    /// on: a finger's width left of its first line's words, which keep every
    /// tap of their own. Nil for an item with no words, for the one the page is
    /// zoomed into and for a line that is no list item on the page (in code, in
    /// a post, out of sight).
    private func bulletMarker(at point: CGPoint, in view: UITextView) -> Int? {
        guard let position = view.closestPosition(to: point) else { return nil }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let offset = view.offset(from: view.beginningOfDocument, to: position)
        let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
        let lineText = text.substring(with: line)
        guard line.location != styler.zoom?.location,
              let marker = lineText.range(of: #"^[ \t]*([-*+]|\d+\.) (?!"# + NoteMarks.box + #" )(?=.*\S)"#, options: .regularExpression),
              let start = view.position(from: view.beginningOfDocument, offset: line.location + lineText[marker].utf16.count) else { return nil }
        let words = view.caretRect(for: start)
        let finger: CGFloat = 44
        guard point.x >= words.minX - finger, point.x < words.minX else { return nil }
        // A bullet drawn as a link's card has its dot beside the card's top.
        let hit = fragment(at: point, in: view)
        let middle = hit.flatMap { hit in hit.fragment.cardMarkerY.map { point.y - hit.point.y + $0 } } ?? words.midY
        guard abs(point.y - middle) < MarkdownStyler.lineHeight / 2 + 6,
              wholeBlock(at: line.location) == nil, !styler.unseen(text).holds(line.location) else { return nil }
        return line.location
    }

    @objc func tapped(_ g: UITapGestureRecognizer) {
        guard let view = textView else { return }
        let point = g.location(in: view)
        if let selector = blockSelector, selector.active {
            selector.toggle(at: point)
            return
        }
        if let words = (view as? NoteTextView)?.postWords {
            words.finish()
            return
        }
        if let post = postToWriteUnder(at: point, in: view) {
            Haptics.selection()
            writeUnder(post, in: view)
            return
        }
        if let hit = fragment(at: point, in: view), let key = hit.fragment.foldKey(at: hit.point) {
            toggleFold(key, in: view)
            return
        }
        if let source = image(at: point, in: view) {
            openLightbox(source, from: view)
            return
        }
        if let hit = blockTap(at: point, in: view) {
            openBlock(hit.tap, at: hit.offset, in: view)
            return
        }
        if let target = link(at: point, in: view) {
            if let page = view as? NoteTextView, jumpToHeading(target, in: page) { return }
            flush()
            onOpenLink(target)
            return
        }
        if let hit = fragment(at: point, in: view), let card = hit.fragment.linkCard, let frame = hit.fragment.linkCardFrame,
           frame.contains(hit.point), card.preview.kind == .video, card.layout == .large, let id = LinkIDs.youtube(card.url) {
            let local = CGPoint(x: hit.point.x - frame.minX, y: hit.point.y - frame.minY)
            switch card.chips.first(where: { $0.rect.insetBy(dx: -4, dy: -6).contains(local) })?.chip {
            case .moment(let seconds)?: play(id, from: seconds, in: view)
            case .save?: saveMoment(id, in: view)
            case nil where player?.id != id: play(id, from: 0, in: view)
            case nil: break
            }
            return
        }
        if let address = link(at: point, in: view, key: .koreURL), let moment = LinkLooks.moment(address),
           previewLine(of: moment.id, in: view.textStorage.string as NSString) != nil {
            // A saved moment plays in the note's own video.
            play(moment.id, from: moment.seconds, in: view)
            return
        }
        if let button = cardButton(at: point, in: view), !button.appearance {
            openExternally(button.url)
            return
        }
        // As Tauri's card: a press on a card with an Open button puts the
        // caret on its link, to edit or delete it.
        if let hit = fragment(at: point, in: view), let card = hit.fragment.linkCard, card.buttons != nil,
           let frame = hit.fragment.linkCardFrame, frame.contains(hit.point),
           let element = hit.fragment.textElement?.elementRange, let content = view.textLayoutManager?.textContentManager {
            let start = content.offset(from: content.documentRange.location, to: element.location)
            let end = content.offset(from: content.documentRange.location, to: element.endLocation)
            let text = view.textStorage.string as NSString
            let lineEnd = max(start, end > start && end <= text.length && text.character(at: end - 1) == 10 ? end - 1 : end)
            if !view.isFirstResponder { view.becomeFirstResponder() }
            view.selectedRange = NSRange(location: min(lineEnd, text.length), length: 0)
            return
        }
        if let address = linkCard(at: point, in: view) ?? link(at: point, in: view, key: .koreURL) {
            openExternally(address)
            return
        }
        // Anywhere else on a saved post: the post on X.
        if link(at: point, in: view, key: .koreTag) == nil, let post = post(at: point, in: view) {
            open(post, in: view)
            return
        }
        if let id = link(at: point, in: view, key: .koreFootnote) {
            showFootnote(id, at: point, in: view)
            return
        }
        if let tag = link(at: point, in: view, key: .koreTag) {
            // A daily note asks first (Tauri's tag actions menu); any
            // other note goes straight to the tag.
            if vault.naming.daily.date(of: path) != nil {
                Haptics.selection()
                let line = tagLine(at: point, in: view)
                tagMenu?.show(tag: tag, canConvert: line != nil, at: point)
                taggedLine = line
                return
            }
            openTag(tag)
            return
        }
        if let start = bulletMarker(at: point, in: view) {
            // A tap on a bullet or number zooms into the item (Tauri's
            // tap-to-zoom; a to-do's box keeps ticking).
            Haptics.impact(.light)
            zoomBlock(at: start)
            return
        }
        guard view.isEditable, let box = checkbox(at: point, in: view) else { return }
        guard let checked = setDone(box, in: view) else { return }
        (view as? NoteTextView)?.animateTurn(at: (view.textStorage.string as NSString).lineRange(for: box).location)
        if checked {
            Haptics.impact(.light)
        } else {
            Haptics.notify(.success)
        }
        scheduleSave()
    }


    /// A `@repeat` task just ticked leaves its next occurrence at the end
    /// of the note; one Undo takes back both.
    func addOccurrences(since before: String, in view: UITextView) {
        guard let added = TaskRepeats.occurrences(from: before, to: view.textStorage.string) else { return }
        let selection = view.selectedRange
        view.edit(added.range, added.text)
        view.selectedRange = NSRange(location: min(selection.location, added.range.location), length: 0)
        blocksEdited()
    }

    func openTagFromMenu(_ tag: String) { openTag(tag) }

    func convertTaggedLineFromMenu(_ tag: String) { convertTaggedLine(tag) }

    private func openTag(_ tag: String) {
        flush()
        Haptics.selection()
        IntentInbox.shared.tag = tag
    }

    private func tagLine(at point: CGPoint, in view: UITextView) -> NSRange? {
        guard let position = view.closestPosition(to: point) else { return nil }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let offset = min(view.offset(from: view.beginningOfDocument, to: position), text.length - 1)
        var line = text.lineRange(for: NSRange(location: offset, length: 0))
        while line.length > 0, text.character(at: NSMaxRange(line) - 1) == 10 { line.length -= 1 }
        return line
    }

    /// "Turn this line into a #tag note": the line's words name a new
    /// note that carries the tag; the line becomes a link to it and keeps
    /// the tag, so the day stays in the collection. Then the note opens.
    private func convertTaggedLine(_ tag: String) {
        guard let view = textView, let line = taggedLine, NSMaxRange(line) <= view.textStorage.length else { return }
        let text = view.textStorage.string as NSString
        let converted = TagLineConversion.convert(line: text.substring(with: line), tag: tag)
        guard let created = try? tools.createLinkedNote(titled: converted.title) else {
            Haptics.notify(.error)
            return
        }
        // The tag lives in the new note's Type field, never as a body line.
        _ = try? tools.edit(created) { NoteText.settingProperty($0, key: "tags", value: .list([tag])) }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: created)
        let linked = converted.link(to: created)
        view.edit(line, linked.line)
        Haptics.notify(.success)
        flush()
        onOpenLink(linked.target)
    }

    /// The mark a page's line ends with, out of sight. Not while a word is
    /// composed or Undo runs: the caret is then where the text system needs it.
    private func pageMark(around offset: Int, in view: UITextView) -> NSRange? {
        guard view.markedTextRange == nil, view.undoManager.map({ $0.isUndoing || $0.isRedoing }) != true else { return nil }
        return styler.hiddenPageMark(around: offset, in: view.textStorage.string as NSString)
    }

    /// What the line at `offset` starts with that is out of sight: a dot's or
    /// a box's mark, the spaces that only nest it in a list.
    private func hiddenLead(around offset: Int, in view: UITextView) -> NSRange? {
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let line = text.lineRange(for: NSRange(location: min(max(0, offset), text.length - 1), length: 0))
        let marker = text.range(of: #"^\s*[-*+] ("# + NoteMarks.box + #" )?"#, options: .regularExpression, range: line)
        let words = max(marker.location == NSNotFound ? 0 : NSMaxRange(marker), line.location + styler.hiddenLead(of: line, in: text))
        return words > line.location ? NSRange(location: line.location, length: words - line.location) : nil
    }
}
