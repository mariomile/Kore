import AppKit

/// What folds in a note, one rule for all of it and the iPhone's: a section's
/// lines stay in the file, out of sight, and show while the caret is in them,
/// so nobody types where nothing is drawn. Headings and bullets are here;
/// callouts, which say in the file how they start, in MacCalloutFolds.
extension MacMarkdownStyler {
    /// Every line after `start` whose first word starts with `sign`, code
    /// skipped. It looks for the sign, not at every line: this runs on each
    /// key in a note with folds.
    private static func heads(_ sign: String, in text: NSString, fences: [NSRange], from start: Int) -> [(line: NSRange, raw: String)] {
        var heads: [(line: NSRange, raw: String)] = []
        var from = start
        while from < text.length {
            let found = text.range(of: sign, options: .literal, range: NSRange(location: from, length: text.length - from))
            guard found.location != NSNotFound else { break }
            let line = text.paragraphRange(for: found)
            from = NSMaxRange(line)
            let lead = text.substring(with: NSRange(location: line.location, length: found.location - line.location))
            guard lead.allSatisfy({ $0 == " " || $0 == "\t" }), !fences.contains(where: { NSIntersectionRange($0, line).length > 0 }) else { continue }
            heads.append((line, text.substring(with: trimmingNewline(line, text))))
        }
        return heads
    }

    /// Each heading's section: the lines after it up to the next heading of
    /// its level or higher. One in `folded` (by its line as typed) starts folded.
    static func headingFolds(in text: NSString, fences: [NSRange], folded: Set<String>, from start: Int = 0) -> [FoldSection] {
        let heads = Self.heads("#", in: text, fences: fences, from: start).compactMap { head -> (line: NSRange, raw: String, level: Int)? in
            let raw = head.raw.trimmingCharacters(in: .whitespaces)
            return headingLevel(raw).map { (head.line, raw, $0) }
        }
        return heads.enumerated().map { index, head in
            let start = NSMaxRange(head.line)
            let end = heads[(index + 1)...].first { $0.level <= head.level }?.line.location ?? text.length
            return FoldSection(line: head.line, body: NSRange(location: start, length: end - start), key: head.raw, startsFolded: folded.contains(head.raw))
        }
    }

    /// Each bullet folded shut (written `+ `, as Meowdown's flat lists save a
    /// collapsed one) with the lines nested under it, if any yet.
    static func bulletFolds(in text: NSString, fences: [NSRange], from start: Int = 0) -> [FoldSection] {
        heads("+ ", in: text, fences: fences, from: start).filter { ListItem.parse($0.raw)?.kind == .bullet }.map { line, _ in
            let block = BlockModel.block(at: line, in: text, fences: fences)
            return FoldSection(line: line, body: NSRange(location: NSMaxRange(line), length: max(0, NSMaxRange(block) - NSMaxRange(line))),
                               key: "list:", startsFolded: true)
        }
    }

    /// The note's headings with their sections. The title has none: folding
    /// it would hide the note (Mario 2026-12-15).
    private func headings(in text: NSString) -> [FoldSection] {
        let title = titleFromFirstHeading ? Self.titleLine(text, after: frontmatter)?.location : nil
        return Self.headingFolds(in: text, fences: fences, folded: foldedHeadings, from: frontmatter.map(NSMaxRange) ?? 0)
            .filter { $0.line.location != title }
    }

    /// The headings and bullets folded now, worked out from the text.
    func workOutFolds(in text: NSString) -> [FoldSection] {
        (foldedHeadings.isEmpty ? [] : headings(in: text).filter(\.startsFolded))
            + Self.bulletFolds(in: text, fences: fences, from: frontmatter.map(NSMaxRange) ?? 0)
    }

    /// The heading whose section `location` is in, or on.
    func heading(over location: Int, in text: NSString) -> FoldSection? {
        headings(in: text).last { $0.line.location <= location }
    }

    // MARK: Out of sight

    /// It has lines to fold, and is not the page a zoom shows.
    func canFold(_ fold: FoldSection, in text: NSString) -> Bool {
        fold.body.length > 0 && !isZoomRoot(fold.body, in: text)
    }

    /// Out of sight now: folded, without the caret in its body.
    func isShut(_ fold: FoldSection, in text: NSString) -> Bool {
        fold.isFolded(toggledCallouts) && canFold(fold, in: text) && !(caret.map { fold.body.holds(caret: $0, in: text) } ?? false)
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
            return fold.isFolded(toggledCallouts) && holds(old) != holds(new)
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
    /// Folds or opens what stands at `location`: its bullet with lines under
    /// it, else the callout it is in, else the heading over it (⌥⌘[ and ⌥⌘]).
    func fold(at location: Int, open: Bool?) {
        guard let view = textView else { return }
        let text = view.string as NSString
        let line = text.paragraphRange(for: NSRange(location: min(location, text.length), length: 0))
        if foldBullet(line: line, open: open) || foldCallout(at: location, open: open) { return }
        foldHeading(over: location, open: open)
    }

    /// What is hidden changed, not the text: what lies over it and Find follow.
    func foldsChanged() {
        MainActor.assumeIsolated { find?.noteChanged() }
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
            if left { foldsChanged() }
            return left
        }
        let selection = view.selectedRange()
        guard replace(edit.range, with: edit.marker) else { return false }
        view.setSelectedRange(selection)
        foldsChanged()
        return true
    }

    /// Opens every folded bullet over `location`: what was just nested under
    /// one stays in sight (Tauri's withVisibleSelection).
    func openBullets(over location: Int) {
        guard let view = textView else { return }
        let text = view.string as NSString
        for fold in styler.folds where fold.body.holds(caret: location, in: text) {
            guard let edit = MacMarkdownStyler.bulletFoldEdit(fold.line, text, open: true) else { continue }
            replace(edit.range, with: edit.marker)
        }
    }

    private func foldHeading(over location: Int, open: Bool?) {
        guard let view = textView, let storage = view.textStorage else { return }
        let text = storage.string as NSString
        guard let fold = styler.heading(over: location, in: text) else { return }
        if open ?? styler.isShut(under: fold.line, in: text) {
            styler.foldedHeadings.remove(fold.key)
        } else {
            leave(fold.body, under: fold.line)
            styler.foldedHeadings.insert(fold.key)
        }
        storage.beginEditing(); styler.restyleAll(storage); storage.endEditing()
        foldsChanged()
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
