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
        (textView as? NoteTextView)?.updateCaret()
        (textView as? NoteTextView)?.selectionDisplay.selectionChanged()
        if FocusMode.shared.active { FocusMode.light(textView, active: true) }
        let selected = textView.selectedRange
        bar?.showFormats(selected.length > 0)
        if selected.length > 0 {
            let text = textView.textStorage.string as NSString
            let tools: [(InlineFormat, FormatBar.Action)] = [(.bold, .bold), (.italic, .italic), (.strike, .strike), (.code, .code), (.highlight, .highlight)]
            bar?.setActive(Set(tools.filter { $0.0.isApplied(in: text, selection: selected) }.map(\.1)))
        }
        guard textView.isFirstResponder else { return }
        CaretMemory.remember(textView.selectedRange, for: path)
        // The caret never rests inside a hidden list marker.
        let selection = textView.selectedRange
        defer { lastSelection = textView.selectedRange }
        // Nor does a selection's moving edge: Shift-arrows step over it,
        // forward to the item's text, back to the line start.
        if selection.length > 0, let last = lastSelection {
            let end = NSMaxRange(selection)
            let movedEnd = selection.location == last.location
            let edge = movedEnd ? end : selection.location
            let previous = movedEnd ? NSMaxRange(last) : last.location
            if let marker = listMarker(around: edge, in: textView, listsOnly: true), edge > marker.location, edge < NSMaxRange(marker) {
                let snapped = edge >= previous ? NSMaxRange(marker) : marker.location
                let next = movedEnd
                    ? NSRange(location: selection.location, length: snapped - selection.location)
                    : NSRange(location: snapped, length: end - snapped)
                // A selection wholly inside the marker has no edge to move.
                if next.length > 0, NSMaxRange(next) <= textView.textStorage.length {
                    textView.selectedRange = next
                    return
                }
            }
        }
        if selection.length == 0, let marker = listMarker(around: selection.location, in: textView, listsOnly: true),
           selection.location < NSMaxRange(marker), selection.location >= marker.location {
            textView.selectedRange = NSRange(location: NSMaxRange(marker), length: 0)
            return
        }
        // Nor inside a numbered item's indent, which draws as the
        // paragraph's indent and is collapsed text under it.
        if selection.length == 0, selection.location < textView.textStorage.length {
            let text = textView.textStorage.string as NSString
            let line = caretLine(text, selection.location)
            let lineText = text.substring(with: line)
            if let m = lineText.range(of: #"^[ \t]+(?=\d+\. )"#, options: .regularExpression) {
                let end = line.location + (String(lineText[m]) as NSString).length
                if selection.location < end {
                    textView.selectedRange = NSRange(location: end, length: 0)
                    return
                }
            }
        }
        moveCaret(to: textView.selectedRange.location, in: textView)
        updateSuggestions(in: textView)
        updateCapabilities(in: textView)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        PerfBench.enter()
        defer { PerfBench.leave() }
        moveCaret(to: textView.selectedRange.location, in: textView)
    }

    /// The outline rail's headings, read again when nobody is typing
    /// (the rail is away while the keyboard is up).
    func refreshOutline() {
        guard let view = textView as? NoteTextView, let rail = view.outline else { return }
        rail.show(OutlineRail.headings(in: view.textStorage.string))
        view.outlineChanged()
        let has = rail.entries.count >= 2
        if chrome.hasOutline != has { chrome.hasOutline = has }
    }

    /// `[[#Heading]]`: scrolls to that section of this note.
    func jumpToHeading(_ target: String, in view: NoteTextView) -> Bool {
        guard target.hasPrefix("#") else { return false }
        let name = target.dropFirst().trimmingCharacters(in: .whitespaces)
        let found = name.hasPrefix("^")
            ? Self.blockLocation(String(name.dropFirst()), in: view.textStorage.string)
            : OutlineRail.headings(in: view.textStorage.string).first { $0.text.caseInsensitiveCompare(name) == .orderedSame }?.location
        guard let found else {
            Haptics.notify(.warning)
            return true
        }
        Haptics.selection()
        view.reveal(found)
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
        styler.restyleLines(view.textStorage, at: [old, offset].compactMap { $0 })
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
        // While blocks are selected every tap adds or drops one.
        if blockSelector?.active == true { return true }
        let point = g.location(in: view)
        if let hit = fragment(at: point, in: view), hit.fragment.foldKey(at: hit.point) != nil { return true }
        return checkbox(at: point, in: view) != nil || link(at: point, in: view) != nil || image(at: point, in: view) != nil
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

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        (other is UITapGestureRecognizer && other.view === textView) || (g is UILongPressGestureRecognizer && other is UILongPressGestureRecognizer && other.view === textView)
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

    /// The line start of the bullet or numbered item whose marker `point` is on.
    private func bulletMarker(at point: CGPoint, in view: UITextView) -> Int? {
        guard let position = view.closestPosition(to: point) else { return nil }
        let text = view.textStorage.string as NSString
        guard text.length > 0 else { return nil }
        let offset = view.offset(from: view.beginningOfDocument, to: position)
        let line = text.lineRange(for: NSRange(location: min(offset, text.length - 1), length: 0))
        let lineText = text.substring(with: line)
        guard let m = lineText.range(of: #"^[ \t]*([-*+]|\d+\.) (?!"# + NoteMarks.box + #" )"#, options: .regularExpression) else { return nil }
        let indent = lineText.prefix { $0 == " " || $0 == "\t" }.count
        let textStart = line.location + (String(lineText[m]) as NSString).length
        guard let a = view.position(from: view.beginningOfDocument, offset: line.location + indent),
              let b = view.position(from: view.beginningOfDocument, offset: textStart) else { return nil }
        let left = view.caretRect(for: a)
        let right = view.caretRect(for: b)
        guard abs(point.y - left.midY) < max(left.height, 20) / 2 + 6 else { return nil }
        return point.x >= left.minX - 10 && point.x < max(right.minX, left.minX + 26) + 2 ? line.location : nil
    }

    @objc func tapped(_ g: UITapGestureRecognizer) {
        guard let view = textView else { return }
        let point = g.location(in: view)
        if let selector = blockSelector, selector.active {
            selector.toggle(at: point)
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
        guard let box = checkbox(at: point, in: view) else { return }
        let checked = setDone(box, in: view)
        (view as? NoteTextView)?.animateTick(at: (view.textStorage.string as NSString).lineRange(for: box).location)
        if checked {
            Haptics.impact(.light)
        } else {
            Haptics.notify(.success)
        }
        scheduleSave()
    }

    /// Ticks the box at `box`, or clears it (an open state, in progress or
    /// deferred, is done). Returns whether it was closed before.
    func setDone(_ box: NSRange, in view: UITextView) -> Bool {
        let state = taskState(box, in: view)
        setTask(box, to: state.toggled, in: view)
        return state.isClosed
    }

    /// The state the mark at `box` writes.
    func taskState(_ box: NSRange, in view: UITextView) -> NoteMarks.TaskState {
        NoteMarks.TaskState(mark: (view.textStorage.string as NSString).substring(with: box)) ?? .todo
    }

    /// Writes `state`'s mark into the box; done leaves a `@repeat` task's
    /// next occurrence, as a tick does.
    func setTask(_ box: NSRange, to state: NoteMarks.TaskState, in view: UITextView) {
        let before = view.textStorage.string
        view.edit(box, state.mark)
        if state == .done { addOccurrences(since: before, in: view) }
    }

    /// A hold on a box: its states, the current one ticked.
    func showTaskMenu(_ box: NSRange, at point: CGPoint, in view: UITextView) {
        Haptics.impact(.medium)
        taskMenu?.show(current: taskState(box, in: view), at: point) { [weak self, weak view] state in
            guard let self, let view else { return }
            self.setTask(box, to: state, in: view)
            self.scheduleSave()
        }
    }

    /// A tap on a footnote's number: its words in the preview card; a tap
    /// on the card goes to them, in the list at the note's foot.
    func showFootnote(_ id: String, at point: CGPoint, in view: UITextView) {
        let text = view.textStorage.string
        let words = NoteMarks.definitions(in: text)[id] ?? "No words for this footnote yet."
        guard let window = view.window, let hit = view.closestPosition(to: point) else { return }
        Haptics.selection()
        let anchor = view.convert(view.caretRect(for: hit), to: window)
        WikiLinkPreview.show(title: "Footnote \(id)", markdown: words, near: anchor, in: window) { [weak view] in
            guard let view, let line = Self.definitionLine(id, in: text as NSString) else { return }
            if !view.isFirstResponder { _ = view.becomeFirstResponder() }
            view.selectedRange = NSRange(location: NSMaxRange(line), length: 0)
            view.scrollRangeToVisible(line)
        }
    }

    /// Where `[^id]:` is defined, without its newline.
    static func definitionLine(_ id: String, in text: NSString) -> NSRange? {
        var found: NSRange?
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, stop in
            if let line, NoteMarks.definition(line)?.id == id { found = range; stop.pointee = true }
        }
        return found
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
        guard let created = try? vault.createLinkedNote(titled: converted.title) else {
            Haptics.notify(.error)
            return
        }
        // The tag lives in the new note's Type field, never as a body line.
        if let source = try? vault.read(created) {
            let tagged = NoteText.settingProperty(source, key: "tags", value: .list([tag]))
            try? tagged.write(to: vault.url(for: created), atomically: true, encoding: .utf8)
            Vault.wrote(vault.url(for: created))
        }
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: created)
        // A name already taken got a numbered file: the link names the file.
        let stem = ((created as NSString).lastPathComponent as NSString).deletingPathExtension
        let free = stem == Vault.slug(converted.title) || stem == Vault.titleStem(converted.title)
        let target = free ? converted.title : stem
        let replacement = free ? converted.replacement : converted.replacement.replacingOccurrences(of: "[[\(converted.title)]]", with: "[[\(stem)|\(converted.title)]]")
        view.edit(line, replacement)
        Haptics.notify(.success)
        flush()
        onOpenLink(target)
    }
}
