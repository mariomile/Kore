import AppKit

/// What folds in a note, one rule for all of it and the iPhone's: a section's
/// lines stay in the file, out of sight, and show while the caret is in them,
/// so nobody types where nothing is drawn. Headings and bullets are here;
/// callouts, which say in the file how they start, in MacCalloutFolds;
/// pages, which start closed, in MacPages.
extension MacMarkdownStyler {
    /// Every line after `start` that has `sign` in it, code skipped. It looks
    /// for the sign, not at every line: this runs on each key in a note with folds.
    static func lines(with sign: String, in text: NSString, fences: [NSRange], from start: Int = 0) -> [NSRange] {
        var lines: [NSRange] = []
        var from = start
        while from < text.length {
            let found = text.range(of: sign, options: .literal, range: NSRange(location: from, length: text.length - from))
            guard found.location != NSNotFound else { break }
            let line = text.paragraphRange(for: found)
            if !fences.contains(where: { NSIntersectionRange($0, line).length > 0 }) { lines.append(line) }
            from = NSMaxRange(line)
        }
        return lines
    }

    /// Each heading's section: the lines after it up to the next heading of
    /// its level or higher. One in `folded` (by its line as typed) starts folded.
    static func headingFolds(in text: NSString, fences: [NSRange], folded: Set<String>, from start: Int = 0) -> [FoldSection] {
        let before = start > 0 ? NSRange(location: 0, length: start) : nil
        let heads = NoteHeading.lines(in: text, skipping: (before, fences)).filter(\.isTitle)
        return heads.enumerated().map { index, head in
            let start = NSMaxRange(head.range), key = text.substring(with: trimmingNewline(head.range, text)).trimmingCharacters(in: .whitespaces)
            let end = BlockModel.sectionEnd(of: head, before: heads[(index + 1)...], in: text, fences: fences)
            return FoldSection(line: head.range, body: NSRange(location: start, length: end - start), key: key, startsFolded: folded.contains(key))
        }
    }

    /// Each bullet folded shut (written `+ `, as Meowdown's flat lists save a
    /// collapsed one) with the lines nested under it, if any yet.
    static func bulletFolds(in text: NSString, fences: [NSRange], from start: Int = 0) -> [FoldSection] {
        lines(with: "+ ", in: text, fences: fences, from: start).compactMap { line in
            let raw = text.substring(with: trimmingNewline(line, text))
            guard BlockModel.isFoldedBullet(raw), NoteLine.onPage(raw).item?.kind == .bullet else { return nil }
            let block = BlockModel.block(at: line, in: text, fences: fences)
            return FoldSection(line: line, body: NSRange(location: NSMaxRange(line), length: max(0, NSMaxRange(block) - NSMaxRange(line))),
                               key: "list:", startsFolded: true)
        }
    }

    /// The note's headings with their sections. The title has none: folding
    /// it would hide the note (Mario 2026-12-15).
    private func headings(in text: NSString) -> [FoldSection] {
        let title = noteTitle(in: text)?.location
        return Self.headingFolds(in: text, fences: fences, folded: foldedHeadings, from: frontmatter.map(NSMaxRange) ?? 0)
            .filter { $0.line.location != title }
    }

    /// The heading that is the note's title, or nil.
    func noteTitle(in text: NSString) -> NSRange? { titleFromFirstHeading ? Self.titleLine(text, after: frontmatter) : nil }

    /// The lines out of sight under each folded heading and bullet.
    func hiddenSections(in text: NSString) -> [NSRange] { folds.filter { isShut($0, in: text) }.map(\.body) }

    /// The headings' sections folded shut, each from its heading on.
    func shut(in text: NSString) -> [NSRange] {
        foldedHeadings.isEmpty ? [] : headings(in: text).filter(\.startsFolded).map(\.whole)
    }

    /// The headings and bullets folded now, worked out from the text.
    func workOutFolds(in text: NSString) -> [FoldSection] {
        (foldedHeadings.isEmpty ? [] : headings(in: text).filter(\.startsFolded))
            + Self.bulletFolds(in: text, fences: fences, from: frontmatter.map(NSMaxRange) ?? 0)
    }

    /// Whether the heading on `line` has anything under it.
    func hasSection(_ line: NSRange, in text: NSString) -> Bool {
        let start = NSMaxRange(line)
        guard start < text.length else { return false }
        let next = NoteLine(at: start, in: text)
        return BlockModel.sectionEnd(of: NoteLine(line, in: text), before: next.isTitle ? [next] : [], in: text, fences: fences) > start
    }

    /// The line above `lines` that isn't empty, when it is a heading or a
    /// bullet: whether it folds hangs on what comes first under it.
    static func head(over lines: NSRange, in text: NSString) -> NSRange? {
        var from = lines.location
        while from > 0 {
            let line = text.paragraphRange(for: NSRange(location: from - 1, length: 0))
            from = line.location
            if BlockModel.isBlank(text.substring(with: line)) { continue }
            let head = NoteLine(line, in: text)
            return head.heading != nil || head.listItem?.kind == .bullet ? line : nil
        }
        return nil
    }

    /// Whether `line` is drawn as one that folds: its arrow, or its dot.
    static func drawsFold(_ line: NSRange, in storage: NSTextStorage) -> Bool {
        var draws = false
        storage.enumerateAttributes(in: line) { drawn, _, stop in
            guard drawn[.macFold] != nil || (drawn[.macMarker] as? MacListMarker)?.foldable == true else { return }
            draws = true
            stop.pointee = true
        }
        return draws
    }

    /// The heading whose section `location` is in, or on.
    func heading(over location: Int, in text: NSString) -> FoldSection? {
        headings(in: text).last { $0.whole.holds(caret: location, in: text) }
    }

    // MARK: Out of sight

    /// It has lines to fold, and neither is the block a zoom shows nor holds it.
    func canFold(_ fold: FoldSection, in text: NSString) -> Bool {
        fold.body.length > 0 && !(zoom.map { NSLocationInRange($0.location, fold.whole) } ?? false)
    }

    /// Out of sight now: folded, without the caret in its body.
    func isShut(_ fold: FoldSection, in text: NSString) -> Bool {
        fold.isFolded(toggledFolds) && canFold(fold, in: text) && !(caret.map { fold.body.holds(caret: $0, in: text) } ?? false)
    }

    /// Whether the heading or bullet on `line` has its lines out of sight.
    func isShut(under line: NSRange, in text: NSString) -> Bool {
        folds.contains { $0.line.location == line.location && isShut($0, in: text) }
    }

    /// The outermost section that hides `location`, or a caret there. Zoomed
    /// into a folded bullet, what is under it shows: the zoom is that
    /// bullet's page (block-zoom.css).
    func fold(hiding location: Int, in text: NSString) -> NSRange? {
        func hides(_ fold: FoldSection) -> Bool { fold.body.holds(caret: location, in: text) && isShut(fold, in: text) }
        return (folds.first(where: hides) ?? calloutFolds.first(where: hides))?.body
    }

    /// The folded sections the caret goes into or leaves: each shows or hides whole.
    func folds(turnedByCaretFrom old: Int?, to new: Int?, in text: NSString) -> [FoldSection] {
        (folds + calloutFolds).filter { fold in
            func holds(_ caret: Int?) -> Bool { caret.map { fold.body.holds(caret: $0, in: text) } ?? false }
            return fold.isFolded(toggledFolds) && holds(old) != holds(new)
        }
    }

    // MARK: After an edit

    /// The folds worked out again after an edit in `lines` (its neighbours
    /// included); the lines of every section that came, went, grew or shrank,
    /// or nil.
    func refoldedLines(in lines: NSRange, of text: NSString) -> NSRange? {
        let changed = refoldedSections(in: lines, of: text) + refoldedCallouts(in: lines, of: text)
        guard let first = changed.first else { return nil }
        let whole = changed.dropFirst().reduce(first.whole) { NSUnionRange($0, $1.whole) }
        return text.paragraphRange(for: NSIntersectionRange(whole, NSRange(location: 0, length: text.length)))
    }

    private func refoldedSections(in lines: NSRange, of text: NSString) -> [FoldSection] {
        guard !folds.isEmpty || !foldedHeadings.isEmpty || text.range(of: "+ ", options: .literal, range: lines).location != NSNotFound else { return [] }
        let old = folds
        keepFoldedHeadings(from: old, in: text)
        folds = workOutFolds(in: text)
        func isIn(_ sections: [FoldSection], _ fold: FoldSection) -> Bool { sections.contains { $0.line == fold.line && $0.body == fold.body } }
        return old.filter { !isIn(folds, $0) } + folds.filter { !isIn(old, $0) }
    }

    /// A folded heading whose words were edited stays folded under its new
    /// ones, unless another heading has them: that one was not folded.
    private func keepFoldedHeadings(from old: [FoldSection], in text: NSString) {
        guard !foldedHeadings.isEmpty else { return }
        let now = headings(in: text)
        for fold in old where foldedHeadings.contains(fold.key) && fold.line.length > 0 {
            guard let key = now.first(where: { $0.line.location == fold.line.location })?.key, key != fold.key else { continue }
            if now.filter({ $0.key == key }).count == 1 { foldedHeadings.insert(key) }
            if !now.contains(where: { $0.key == fold.key }) { foldedHeadings.remove(fold.key) }
        }
    }
}

extension EditorSession {
    /// The fold keys, a bullet's dot and the arrows of `text` turn this note's folds.
    func takeFolds(from text: MacNoteTextView) {
        text.onFold = { [weak self, weak text] open in
            guard let self, let text else { return }
            fold(at: text.selectedRange().location, open: open)
        }
        text.onToggleBullet = { [weak self, weak text] start in
            guard let self, let text else { return false }
            let string = text.string as NSString
            return foldBullet(line: string.paragraphRange(for: NSRange(location: min(start, string.length), length: 0)), open: nil)
        }
        text.onToggleFold = { [weak self] start in self?.fold(at: start, open: nil) }
    }

    /// Folds or opens what stands at `location` (⌥⌘[ and ⌥⌘]): the page or the
    /// bullet with lines under it on its line, else the callout it is in,
    /// else the closer of the heading over it and the page it is in.
    func fold(at location: Int, open: Bool?) {
        guard let view = textView else { return }
        let text = view.string as NSString
        let line = text.paragraphRange(for: NSRange(location: min(location, text.length), length: 0))
        if PageBlocks.isTitle(line, in: text) { return foldPage(at: location, open: open) }
        if foldBullet(line: line, open: open) || foldCallout(at: location, open: open) { return }
        // The keys that closed a page left the caret under its card.
        if open == true, !styler.isShut(under: line, in: text),
           let page = PageBlocks.beside(location, forward: false, among: styler.pages, in: text) ?? PageBlocks.beside(location, forward: true, among: styler.pages, in: text), !page.isOpen {
            return foldPage(at: page.line.location, open: true)
        }
        let heading = styler.heading(over: location, in: text)
        if let page = styler.openPage(around: location, in: text), heading.map({ $0.line.location < page.line.location }) ?? true {
            return foldPage(at: page.line.location, open: open)
        }
        if let heading { fold(heading, open: open) }
    }

    /// What is hidden under `line` changed, not the text: its arrow, what lies
    /// over the page and Find follow.
    func foldChanged(under line: NSRange) {
        MainActor.assumeIsolated { find?.noteChanged() }
        textView?.turnArrow(at: line.location)
        textView?.placeEmbedsSoon()
        textView?.layoutColumnSoon()
    }

    /// Folds the bullet on `line` (its marker becomes `+`, as Tauri saves a
    /// collapsed bullet) or opens it; `open` nil toggles what shows. False
    /// when the line is no bullet with lines under it, or already stands that
    /// way. One undo step.
    @discardableResult
    func foldBullet(line: NSRange, open: Bool?) -> Bool {
        guard let view = textView else { return false }
        let text = view.string as NSString
        guard MacMarkdownStyler.bulletFoldEdit(line, text, open: nil) != nil else { return false }
        let opening = open ?? styler.isShut(under: line, in: text)
        let block = BlockModel.block(at: line, in: text, fences: styler.fences)
        let left = !opening && leave(NSRange(location: NSMaxRange(line), length: NSMaxRange(block) - NSMaxRange(line)), under: line)
        guard let edit = MacMarkdownStyler.bulletFoldEdit(line, text, open: opening) else {
            // Folded already, it showed for the caret alone.
            if left { foldChanged(under: line) }
            return left
        }
        let selection = view.selectedRange()
        guard replace(edit.range, with: edit.marker) else { return false }
        view.setSelectedRange(selection)
        foldChanged(under: line)
        return true
    }

    private func fold(_ fold: FoldSection, open: Bool?) {
        guard let view = textView, let storage = view.textStorage else { return }
        let text = storage.string as NSString
        if open ?? styler.isShut(under: fold.line, in: text) {
            styler.foldedHeadings.remove(fold.key)
        } else {
            leave(fold.body, under: fold.line)
            styler.foldedHeadings.insert(fold.key)
        }
        storage.beginEditing(); styler.restyleAll(storage); storage.endEditing()
        foldChanged(under: fold.line)
    }

    /// The caret goes from `body`, about to fold, to the end of its title on
    /// `line`; false when it was not there.
    @discardableResult
    func leave(_ body: NSRange, under line: NSRange) -> Bool {
        guard let view = textView, body.holds(caret: view.selectedRange().location, in: view.string as NSString) else { return false }
        view.setSelectedRange(NSRange(location: MacMarkdownStyler.trimmingNewline(line, view.string as NSString).upperBound, length: 0))
        return true
    }
}
