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
@MainActor
final class SelectionDisplay {
    private weak var view: UITextView?
    /// Where the selection's two ends were when UIKit last drew it.
    private var drawnAt: (start: CGRect, end: CGRect)?
    /// The selection changed: the restyle that follows it (the caret's old
    /// and new lines) moves the words after UIKit asked where they are.
    private var changed = false
    /// The interaction that draws the selection, found once.
    private weak var interaction: UITextSelectionDisplayInteraction?

    /// UI tests read what UIKit draws against where the words are.
    static let isTested = ProcessInfo.processInfo.arguments.contains("-KoreVaultPath")
    private lazy var probe: UIView = {
        let probe = UIView()
        probe.isUserInteractionEnabled = false
        probe.isAccessibilityElement = true
        probe.accessibilityIdentifier = "editor-selection"
        return probe
    }()

    init(view: UITextView) { self.view = view }

    /// After a layout pass: a range selection whose words moved since UIKit
    /// drew it is drawn again where they are.
    func follow() {
        guard let view, view.isFirstResponder, let range = view.selectedTextRange, !range.isEmpty else {
            drawnAt = nil
            if Self.isTested { probe.removeFromSuperview() }
            return
        }
        let now = (view.caretRect(for: range.start), view.caretRect(for: range.end))
        if changed || drawnAt.map({ !Self.same($0.start, now.0) || !Self.same($0.end, now.1) }) == true {
            redraw()
        }
        changed = false
        drawnAt = now
        if Self.isTested { report(range) }
    }

    /// The selection changed: drawn again after the next layout pass, once
    /// the lines it restyles have their new heights.
    func selectionChanged() {
        changed = true
        view?.setNeedsLayout()
    }

    private func redraw() {
        guard let interaction = interaction ?? find() else { return }
        interaction.setNeedsSelectionUpdate()
        // Its views move in the next layout pass; this one is under way.
        interaction.layoutManagedSubviews()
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
        if let highlight = (interaction ?? find())?.highlightView,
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
            return frame == rect.rect || frame.width <= 0 ? rect : EdgeRect(rect, frame: frame)
        }
    }

    private static func sameLine(_ rect: CGRect, _ caret: CGRect) -> Bool {
        caret.midY >= rect.minY && caret.midY <= rect.maxY
    }

    /// A rect of UIKit's selection with its frame moved, the rest kept.
    private final class EdgeRect: UITextSelectionRect {
        private let base: UITextSelectionRect
        private let frame: CGRect
        init(_ base: UITextSelectionRect, frame: CGRect) {
            self.base = base
            self.frame = frame
        }
        override var rect: CGRect { frame }
        override var writingDirection: NSWritingDirection { base.writingDirection }
        override var containsStart: Bool { base.containsStart }
        override var containsEnd: Bool { base.containsEnd }
        override var isVertical: Bool { base.isVertical }
    }
}
