import AppKit

/// A callout with a fold sign (`FoldSection`: `> [!note]-` starts shut,
/// `> [!note]+` open) folds under its title, as on the iPhone and in Tauri:
/// a chevron after the title's last word opens and closes it, and the caret
/// in its body shows it. The file never changes.
extension MacMarkdownStyler {
    /// Every callout of the note with a fold sign, code skipped.
    static func calloutFolds(in text: NSString, fences: [NSRange]) -> [FoldSection] {
        FoldSection.callouts(in: text, heads: lines(with: "[!", in: text, fences: fences))
    }

    /// The callout that can fold at `location`, on its title or in its body.
    func calloutFold(at location: Int, in text: NSString) -> FoldSection? {
        calloutFolds.first { (NSLocationInRange(location, $0.whole) || $0.body.holds(caret: location, in: text)) && canFold($0, in: text) }
    }

    /// The callouts worked out again after an edit in `lines`: every one that
    /// came, went or was renamed.
    func refoldedCallouts(in lines: NSRange, of text: NSString) -> [FoldSection] {
        guard !calloutFolds.isEmpty || text.range(of: "[!", options: .literal, range: lines).location != NSNotFound else { return [] }
        let old = calloutFolds
        calloutFolds = Self.calloutFolds(in: text, fences: fences)
        guard old != calloutFolds else { return [] }
        keepToggles(from: old)
        return old.filter { !calloutFolds.contains($0) } + calloutFolds.filter { !old.contains($0) }
    }

    /// A callout whose title was edited, or that has fewer equal ones above
    /// it, stays as it was left under its new key. One whose title line went
    /// whole (deleted, moved) has nothing left at its place to match.
    private func keepToggles(from old: [FoldSection]) {
        guard !toggledCallouts.isEmpty else { return }
        let now = Dictionary(calloutFolds.map { ($0.line.location, $0.key) }, uniquingKeysWith: { first, _ in first })
        let kept = old.filter { $0.line.length > 0 }.compactMap { fold in now[fold.line.location].map { (was: fold.key, key: $0) } }
        toggledCallouts = toggledCallouts.subtracting(kept.flatMap { [$0.was, $0.key] })
            .union(kept.filter { toggledCallouts.contains($0.was) }.map(\.key))
    }
}

extension EditorSession {
    /// Folds or opens the callout at `location` (its title or its body);
    /// `open` nil toggles what shows. False when there is none with a fold
    /// sign there, or it already stands that way. The caret leaves the lines
    /// it hides.
    @discardableResult
    func foldCallout(at location: Int, open: Bool?) -> Bool {
        guard let view = textView, let storage = view.textStorage else { return false }
        let text = storage.string as NSString
        guard let fold = styler.calloutFold(at: location, in: text) else { return false }
        let isShut = styler.isShut(fold, in: text), shutting = open.map { !$0 } ?? !isShut
        guard shutting != isShut else { return false }
        if fold.isFolded(styler.toggledCallouts) != shutting { styler.toggledCallouts.formSymmetricDifference([fold.key]) }
        if shutting { leave(fold.body, under: fold.line) }
        styler.restyle(fold.whole, in: storage)
        foldsChanged()
        return true
    }
}
