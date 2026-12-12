import AppKit

/// Hands TextKit 2 a `MacMarkerFragment` for every list line whose marker is hidden.
final class MacEditorLayout: NSObject, NSTextLayoutManagerDelegate {
    weak var host: NSTextView?

    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
        if let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0,
           let marker = paragraph.attributedString.attribute(.macMarker, at: 0, effectiveRange: nil) as? MacListMarker {
            let fragment = MacMarkerFragment(textElement: textElement, range: textElement.elementRange)
            fragment.marker = marker
            fragment.padding = host?.textContainer?.lineFragmentPadding ?? 0
            fragment.host = host
            return fragment
        }
        return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
    }
}

/// A list line that draws its bullet dot or round checkbox in the gutter,
/// centred on the first line's capitals: Kore's markers, not characters.
final class MacMarkerFragment: NSTextLayoutFragment {
    var marker: MacListMarker?
    var padding: CGFloat = 0
    weak var host: NSView?
    static let box: CGFloat = 16

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(CGRect(x: -40, y: -2, width: 80, height: layoutFragmentFrame.height + 4))
    }

    /// The marker's frame in this fragment's coordinates.
    var markerFrame: CGRect? {
        guard let marker, let line = textLineFragments.first else { return nil }
        let bounds = line.typographicBounds
        let cap = MacTokens.inter(MacMarkdownStyler.bodySize).capHeight
        let centerY = bounds.minY + line.glyphOrigin.y - cap / 2
        let x = -layoutFragmentFrame.minX + padding + marker.center
        let size: CGFloat = marker.kind == .bullet ? 5 : Self.box
        return CGRect(x: x - size / 2, y: centerY - size / 2, width: size, height: size)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let marker, let frame = markerFrame?.offsetBy(dx: point.x, dy: point.y) else { return }
        var ink = NSColor.gray.cgColor, accent = ink, onAccent = ink, muted = ink
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            ink = MacTokens.ns(.textSecondary).cgColor
            accent = MacTokens.ns(.accentFill).cgColor
            onAccent = MacTokens.ns(.textOnAccent).cgColor
            muted = MacTokens.ns(.textMuted).cgColor
        }
        context.saveGState()
        switch marker.kind {
        case .bullet:
            context.setFillColor(ink)
            context.fillEllipse(in: frame)
        case .todo:
            context.setStrokeColor(muted)
            context.setLineWidth(1.5)
            context.strokeEllipse(in: frame.insetBy(dx: 0.75, dy: 0.75))
        case .done:
            context.setFillColor(accent)
            context.fillEllipse(in: frame)
            context.setStrokeColor(onAccent)
            context.setLineWidth(1.6)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            // The view is flipped: y grows down.
            context.move(to: CGPoint(x: frame.minX + frame.width * 0.28, y: frame.minY + frame.height * 0.52))
            context.addLine(to: CGPoint(x: frame.minX + frame.width * 0.44, y: frame.minY + frame.height * 0.68))
            context.addLine(to: CGPoint(x: frame.minX + frame.width * 0.73, y: frame.minY + frame.height * 0.36))
            context.strokePath()
        case .ordered:
            break
        }
        context.restoreGState()
    }
}

/// The note's text view: TextKit 2, the Kore reading column centred in the
/// page, clicks on links and checkboxes, Kore's Markdown shortcuts.
final class MacNoteTextView: NSTextView {
    var onLink: ((String) -> Void)?
    var onToggleTask: ((Int) -> Void)?
    /// The header (title, properties) drawn above the text, inside the scroll.
    var header: NSView? {
        didSet { oldValue?.removeFromSuperview(); if let header { addSubview(header) }; layoutColumn() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutColumn()
    }

    /// Centres a `readingWidth` column, with at least `space8` either side.
    func layoutColumn() {
        let side = max(MacTokens.space8, (bounds.width - MacTokens.readingWidth) / 2)
        let headerHeight = header.map { h -> CGFloat in
            let width = bounds.width - 2 * side
            h.frame = NSRect(x: side, y: MacTokens.space6, width: max(0, width), height: h.fittingSize.height)
            return h.frame.height + MacTokens.space6
        } ?? MacTokens.space6
        let inset = NSSize(width: side, height: headerHeight)
        if textContainerInset != inset { textContainerInset = inset }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let start = taskBox(at: point) { onToggleTask?(start); return }
        if let target = attribute(.macLink, at: point) as? String, !event.modifierFlags.contains(.option) { onLink?(target); return }
        if let url = attribute(.macURL, at: point) as? String, let u = URL(string: url) { NSWorkspace.shared.open(u); return }
        super.mouseDown(with: event)
    }

    /// The attribute under a point, only when the point is on its glyphs.
    private func attribute(_ key: NSAttributedString.Key, at point: NSPoint) -> Any? {
        let index = characterIndexForInsertion(at: point)
        guard let storage = textStorage, storage.length > 0 else { return nil }
        for i in [index, index - 1] where i >= 0 && i < storage.length {
            if let value = storage.attribute(key, at: i, effectiveRange: nil) {
                let rect = firstRect(forCharacterRange: NSRange(location: i, length: 1), actualRange: nil)
                let local = window.map { convert($0.convertFromScreen(rect), from: nil) } ?? .zero
                if local.insetBy(dx: -2, dy: -2).contains(point) { return value }
            }
        }
        return nil
    }

    /// The task line start when `point` is on a drawn checkbox.
    private func taskBox(at point: NSPoint) -> Int? {
        guard let layout = textLayoutManager else { return nil }
        let container = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        guard let fragment = layout.textLayoutFragment(for: container) as? MacMarkerFragment,
              let frame = fragment.markerFrame, fragment.marker?.kind == .todo || fragment.marker?.kind == .done else { return nil }
        let hit = frame.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY).insetBy(dx: -6, dy: -6)
        guard hit.contains(container), let content = layout.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
    }

    // MARK: Markdown keys

    /// Return continues a list (an empty item ends it), as Kore's editor.
    override func insertNewline(_ sender: Any?) {
        guard let storage = textStorage else { return super.insertNewline(sender) }
        let text = storage.string as NSString
        let sel = selectedRange()
        let line = text.paragraphRange(for: NSRange(location: sel.location, length: 0))
        let content = MacMarkdownStyler.trimmingNewline(line, text)
        let raw = text.substring(with: content)
        guard let item = ListItem.parse(raw) else { return super.insertNewline(sender) }
        let marker = (raw as NSString).substring(to: item.markerLength)
        if content.length == item.markerLength {
            // An empty item: Return ends the list.
            if shouldChangeText(in: content, replacementString: "") {
                storage.replaceCharacters(in: content, with: "")
                didChangeText()
            }
            return
        }
        var next = marker.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]")
        if item.kind == .ordered, let n = Int(marker.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) {
            let lead = marker.prefix { $0 == " " || $0 == "\t" }
            let punct = marker.trimmingCharacters(in: .whitespaces).contains(")") ? ")" : "."
            next = "\(lead)\(n + 1)\(punct) "
        }
        insertText("\n" + next, replacementRange: sel)
    }

    /// Tab and Shift-Tab nest a list item.
    override func insertTab(_ sender: Any?) {
        if !indentListLine(by: 1) { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if !indentListLine(by: -1) { super.insertBacktab(sender) }
    }

    private func indentListLine(by step: Int) -> Bool {
        guard let storage = textStorage else { return false }
        let text = storage.string as NSString
        let sel = selectedRange()
        let line = text.paragraphRange(for: NSRange(location: sel.location, length: 0))
        guard ListItem.parse(text.substring(with: line)) != nil else { return false }
        if step > 0 {
            let at = NSRange(location: line.location, length: 0)
            guard shouldChangeText(in: at, replacementString: "\t") else { return true }
            storage.replaceCharacters(in: at, with: "\t")
            didChangeText()
            setSelectedRange(NSRange(location: sel.location + 1, length: sel.length))
        } else {
            let first = line.length > 0 ? text.character(at: line.location) : 0
            let remove = first == 9 ? 1 : (text.substring(with: line).hasPrefix("  ") ? 2 : 0)
            guard remove > 0 else { return true }
            let r = NSRange(location: line.location, length: remove)
            guard shouldChangeText(in: r, replacementString: "") else { return true }
            storage.replaceCharacters(in: r, with: "")
            didChangeText()
            setSelectedRange(NSRange(location: max(line.location, sel.location - remove), length: sel.length))
        }
        return true
    }

    /// Wraps the selection in a Markdown mark (⌘B, ⌘I, ⌘⇧X, ⌘E, ⌘⇧H).
    func wrap(_ mark: String) {
        let sel = selectedRange()
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        let inner = text.substring(with: sel)
        let m = mark.count
        // Already wrapped: unwrap.
        if sel.location >= m, NSMaxRange(sel) + m <= text.length,
           text.substring(with: NSRange(location: sel.location - m, length: m)) == mark,
           text.substring(with: NSRange(location: NSMaxRange(sel), length: m)) == mark {
            let outer = NSRange(location: sel.location - m, length: sel.length + 2 * m)
            insertText(inner, replacementRange: outer)
            setSelectedRange(NSRange(location: outer.location, length: sel.length))
            return
        }
        insertText(mark + inner + mark, replacementRange: sel)
        setSelectedRange(NSRange(location: sel.location + m, length: sel.length))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch key {
            case "b": wrap("**"); return true
            case "i": wrap("*"); return true
            case "e": wrap("`"); return true
            case "\r": toggleTaskAtCaret(); return true
            default: break
            }
        } else if flags == [.command, .shift] {
            switch key {
            case "x": wrap("~~"); return true
            case "h": wrap("=="); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// ⌘↩ ticks the task on the caret's line, or makes the line a task.
    func toggleTaskAtCaret() {
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: selectedRange().location, length: 0))
        let raw = text.substring(with: MacMarkdownStyler.trimmingNewline(line, text))
        if let item = ListItem.parse(raw), item.kind == .todo || item.kind == .done {
            onToggleTask?(line.location)
            return
        }
        let lead = raw.prefix { $0 == " " || $0 == "\t" }
        let rest = raw.dropFirst(lead.count)
        let body = ListItem.parse(raw).map { String(raw.dropFirst($0.markerLength)) } ?? String(rest)
        let replaced = "\(lead)- [ ] \(body)"
        let r = MacMarkdownStyler.trimmingNewline(line, text)
        insertText(replaced, replacementRange: r)
    }
}
