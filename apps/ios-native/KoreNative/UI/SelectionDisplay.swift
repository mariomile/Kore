import UIKit

/// Keeps UIKit's drawn selection (the tint behind the words and its two
/// handles) on the words it selects.
///
/// UIKit draws a range selection from the rects it asked for when the
/// selection changed. The page then moves its text without changing the
/// selection: the caret's old line restyles as it leaves (a blank line or an
/// empty item folds to its own height), the styler styles lines as they come
/// on screen, and TextKit 2 sets the paragraphs above the screen in place of
/// its guess as the page scrolls. The tint stayed where the words had been:
/// above them after a selection, sliding down the page while scrolling
/// (Mario's daily, 2026-12-20). After each layout pass the selection's two
/// ends are measured again, and when the words moved UIKit draws it anew.
/// UIKit's caret is left behind the same way, so it follows too, unless the
/// gliding one draws in its place.
@MainActor
final class SelectionDisplay {
    private weak var view: NoteTextView?
    /// Where the selection's two ends were when UIKit last drew it.
    private var drawnAt: (start: CGRect, end: CGRect)?
    /// The selection changed: the restyle that follows it (the caret's old
    /// and new lines) moves the words after UIKit asked where they are.
    private var changed = false
    /// The interaction that draws the selection, found once for as long as
    /// it stays on its view.
    private weak var interaction: UITextSelectionDisplayInteraction?
    private var display: UITextSelectionDisplayInteraction? { interaction?.view != nil ? interaction : find() }

    /// UI tests read what UIKit draws against where the words are.
    static let isTested = ProcessInfo.processInfo.arguments.contains("-KoreVaultPath")
    private lazy var probe: UIView = {
        let probe = UIView()
        probe.isUserInteractionEnabled = false
        probe.isAccessibilityElement = true
        probe.accessibilityIdentifier = "editor-selection"
        return probe
    }()

    init(view: NoteTextView) { self.view = view }

    /// Masks UIKit's own caret out while the gliding one draws, or shows it
    /// again. False when this iOS draws its caret some other way.
    @discardableResult
    func maskCaret(_ masked: Bool) -> Bool {
        guard let layer = display?.cursorView.layer else { return false }
        if masked != (layer.mask != nil) { layer.mask = masked ? CALayer() : nil }
        return true
    }

    /// Masks UIKit's tint and handles out while a ring stands for the
    /// selection (a post selected whole), or shows them again.
    func maskSelection(_ masked: Bool) {
        guard masked || selectionMasked, let display else { return }
        selectionMasked = masked
        for part in [display.highlightView as UIView] + display.handleViews.map({ $0 as UIView }) where masked != (part.layer.mask != nil) {
            part.layer.mask = masked ? CALayer() : nil
        }
    }

    private var selectionMasked = false

    /// After a layout pass: a selection or caret whose words moved since
    /// UIKit drew it is drawn again where they are.
    func follow() {
        guard let view, view.isFirstResponder, let range = view.selectedTextRange,
              !range.isEmpty || view.smoothCaret == nil else {
            drawnAt = nil
            if Self.isTested { probe.removeFromSuperview() }
            return
        }
        let start = view.caretRect(for: range.start)
        let now = (start, range.isEmpty ? start : view.caretRect(for: range.end))
        if changed || drawnAt.map({ !Self.same($0.start, now.0) || !Self.same($0.end, now.1) }) == true {
            redraw()
        }
        changed = false
        drawnAt = now
        guard Self.isTested else { return }
        if range.isEmpty { probe.removeFromSuperview() } else { report(range) }
    }

    /// The selection changed: drawn again after the next layout pass, once
    /// the lines it restyles have their new heights.
    func selectionChanged() {
        changed = true
        view?.setNeedsLayout()
    }

    /// The note has the keys back: UIKit may draw its selection with another
    /// interaction than before, so it is looked for again. What is selected
    /// is then brought to its place, or masked again under a ring.
    func cameBack() {
        interaction = nil
        guard let view, view.selectedRange.length > 0 else { return }
        DispatchQueue.main.async { [weak self] in
            self?.interaction = nil
            self?.selectionChanged()
        }
    }

    /// Every selection display under the note and what it draws, for a test
    /// that fails to say which one was left out.
    var state: String {
        guard let view else { return "no view" }
        func all(_ node: UIView) -> [UITextSelectionDisplayInteraction] {
            node.interactions.compactMap { $0 as? UITextSelectionDisplayInteraction } + node.subviews.flatMap(all)
        }
        let shown = all(view).map { one in
            "\(one === interaction ? "ours" : "other") on \(one.view.map { "\(type(of: $0))" } ?? "none") active \(one.isActivated) masked \(([one.highlightView as UIView] + one.handleViews.map { $0 as UIView }).map { $0.layer.mask != nil })"
        }
        return "cached on \(interaction?.view.map { "\(type(of: $0))" } ?? "none"), masked \(selectionMasked), focused \(view.isFirstResponder), ring \(view.wearsPostRing); \(shown.joined(separator: "; "))"
    }

    private func redraw() {
        guard let display else { return }
        display.setNeedsSelectionUpdate()
        // Its views move in the next layout pass; this one is under way.
        display.layoutManagedSubviews()
    }

    /// UITextView keeps its selection display among its own interactions
    /// or those of the view that lays out its text.
    private func find() -> UITextSelectionDisplayInteraction? {
        guard let view else { return nil }
        func search(_ node: UIView, depth: Int) -> UITextSelectionDisplayInteraction? {
            if let found = node.interactions.lazy.compactMap({ $0 as? UITextSelectionDisplayInteraction }).first { return found }
            guard depth < 3 else { return nil }
            for sub in node.subviews { if let found = search(sub, depth: depth + 1) { return found } }
            return nil
        }
        interaction = search(view, depth: 0)
        return interaction
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.height - b.height) < 0.5
    }

    /// `drawn` is the top-left of the tint UIKit shows, `words` the top-left
    /// of the selected words' first line, `caret` where the caret stands at
    /// the selection's start, all in the text view's coordinates; the
    /// probe's frame is the words' first line on screen.
    private func report(_ range: UITextRange) {
        guard let view else { return }
        let words = view.selectionRects(for: range).map(\.rect).filter { $0.width > 1 }.first ?? view.caretRect(for: range.start)
        var drawn = "none"
        if let highlight = display?.highlightView,
           let first = highlight.selectionRects.map(\.rect).filter({ $0.width > 1 }).first {
            let rect = highlight.convert(first, to: view)
            drawn = String(format: "%.1f,%.1f", rect.minX, rect.minY)
        }
        if probe.superview !== view { view.addSubview(probe) }
        probe.frame = words
        let caret = view.caretRect(for: range.start)
        probe.accessibilityValue = "drawn=\(drawn) words=" + String(format: "%.1f,%.1f caret=%.1f,%.1f", words.minX, words.minY, caret.minX, caret.minY)
    }
}

extension SelectionDisplay {
    /// The selection's first and last edges stand where the caret stands at
    /// those places. TextKit sets a range's edge halfway through the kern of
    /// the character before it, and a hidden marker (a list's `- `, a `**`)
    /// collapses by kerning: the tint began a few points into the first
    /// letter and its handle stood over it. `caretRect` already puts the
    /// caret back where the letter starts; the tint and handles follow it.
    static func onCaretEdges(_ rects: [UITextSelectionRect], start: CGRect, end: CGRect) -> [UITextSelectionRect] {
        rects.map { rect in
            var frame = rect.rect
            if rect.containsStart, Self.sameLine(frame, start), abs(frame.minX - start.minX) < 12 {
                frame = CGRect(x: start.minX, y: frame.minY, width: frame.maxX - start.minX, height: frame.height)
            }
            if rect.containsEnd, Self.sameLine(frame, end), abs(frame.maxX - end.minX) < 12 {
                frame.size.width = end.minX - frame.minX
            }
            return frame == rect.rect || frame.width <= 0 ? rect : MovedSelectionRect(rect, frame: frame)
        }
    }

    private static func sameLine(_ rect: CGRect, _ caret: CGRect) -> Bool {
        caret.midY >= rect.minY && caret.midY <= rect.maxY
    }
}
