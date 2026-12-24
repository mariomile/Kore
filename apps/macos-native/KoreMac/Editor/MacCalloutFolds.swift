import AppKit

/// A callout with a fold sign (`FoldSection`: `> [!note]-` starts shut,
/// `> [!note]+` open) folds under its title, as on the iPhone and in Tauri:
/// a chevron after the title's last word opens and closes it, and the caret
/// in its body shows it. The file never changes.
extension MacMarkdownStyler {
    /// Every callout of the note with a fold sign, code skipped.
    static func calloutFolds(in text: NSString, fences: [NSRange]) -> [FoldSection] {
        var heads: [NSRange] = []
        var from = 0
        while from < text.length {
            let sign = text.range(of: "[!", options: .literal, range: NSRange(location: from, length: text.length - from))
            guard sign.location != NSNotFound else { break }
            let line = text.paragraphRange(for: sign)
            if !fences.contains(where: { NSIntersectionRange($0, line).length > 0 }) { heads.append(line) }
            from = NSMaxRange(line)
        }
        return FoldSection.callouts(in: text, heads: heads)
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

extension MacMarkerFragment {
    /// On the title of a callout with a fold sign: whether it is shut.
    var isShut: Bool? {
        guard let string = (textElement as? NSTextParagraph)?.attributedString, string.length > 0 else { return nil }
        return (string.attribute(.macBlock, at: 0, effectiveRange: nil) as? MacBlock)?.isShut
    }

    /// The chevron's place, just after the title's last word (24 pt, as on
    /// the iPhone), in this fragment's coordinates.
    var chevronFrame: CGRect? {
        guard isShut != nil, let line = ownLines.last else { return nil }
        let size = MacBlock.iconWidth
        let x = lastWordEnd(of: line) + MacTokens.space2
        return CGRect(x: x, y: capMiddle(of: line) - size / 2, width: size, height: size)
    }

    func drawChevron(at point: CGPoint, in context: CGContext) {
        guard let isShut, let frame = chevronFrame else { return }
        var ink = NSColor.gray
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            ink = MacTokens.ns(.textMuted).usingColorSpace(.sRGB) ?? ink
        }
        let size = MacBlock.iconSize
        drawIcon(KoreIcon.asset(isShut ? "ChevronRight" : "ChevronDown", size: size),
                 in: CGRect(x: point.x + frame.midX - size / 2, y: point.y + frame.midY - size / 2, width: size, height: size),
                 ink: ink, context: context)
    }
}

extension MacNoteTextView {
    /// The start of the callout whose chevron is under `point`.
    func calloutChevron(at point: NSPoint) -> Int? {
        guard let (fragment, local) = markerFragment(at: point), fragment.chevronFrame?.contains(local) == true else { return nil }
        return fragment.paragraphStart
    }

    /// Each callout's chevron on screen, a button for VoiceOver and UI tests,
    /// named as in Tauri.
    func drawnCalloutChevrons() -> [NSAccessibilityElement] {
        drawnControls(chevronElements) { fragment, start in
            guard let isShut = fragment.isShut, let frame = fragment.chevronFrame else { return nil }
            return DrawnControl(frame: frame, role: .button, label: isShut ? "Expand callout" : "Collapse callout") { [weak self] in
                self?.onToggleCallout?(start)
            }
        }
    }
}
