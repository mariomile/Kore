import AppKit

/// On the line of a heading with something under it: its arrow.
final class MacFoldMark: NSObject {
    /// Its lines are out of sight.
    let isShut: Bool
    /// The face of the words the arrow is level with.
    let font: NSFont
    init(isShut: Bool, font: NSFont) { self.isShut = isShut; self.font = font }
}

/// A line with an arrow after its title's last word, as on the iPhone, that
/// folds what is under it.
protocol MacFoldingLine: NSTextLayoutFragment {
    /// Whether what its arrow folds is out of sight; nil without an arrow.
    var isShut: Bool? { get }
    /// What the arrow folds, as VoiceOver says it.
    var foldName: String { get }
    /// The arrow's place, just after the title's last word (24 pt, as on the
    /// iPhone), in this fragment's coordinates.
    var arrowFrame: CGRect? { get }
    var arrowInk: MacTokens.Ink { get }
}

/// What a line draws and was just pressed, on its way to rest as on the iPhone
/// (a fold's arrow, a task's box): drawn again on each frame until it is there.
@MainActor final class MacLineTurn: NSObject {
    /// Where its line starts.
    let line: Int
    private let began = CACurrentMediaTime()
    private weak var view: MacNoteTextView?
    private var link: CADisplayLink?

    private let duration: CFTimeInterval
    private let redraw: (MacNoteTextView, Int) -> Void

    /// `duration`: Tauri's `--duration-base`, unless it says otherwise.
    init(line: Int, in view: MacNoteTextView, duration: CFTimeInterval = 0.15, redraw: @escaping (MacNoteTextView, Int) -> Void) {
        self.line = line
        self.view = view
        self.duration = duration
        self.redraw = redraw
        super.init()
        link = view.displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    /// What is left of the way, from 1 to 0, slowing down.
    var left: CGFloat {
        let rest = 1 - min(1, age / duration)
        return rest * rest
    }

    /// Seconds since it began.
    var age: CFTimeInterval { CACurrentMediaTime() - began }

    func stop() { link?.invalidate(); link = nil }

    @objc private func step() {
        // The last frame draws it at rest.
        if left == 0 || view == nil { stop() }
        if let view { redraw(view, line) }
    }
}

extension MacFoldingLine {
    /// `host`: the view it is drawn in.
    func drawArrow(at point: CGPoint, in context: CGContext, host: NSView?) {
        guard let isShut, let frame = arrowFrame else { return }
        var ink = NSColor.gray
        (host?.effectiveAppearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance { ink = MacTokens.ns(arrowInk).usingColorSpace(.sRGB) ?? ink }
        let size = MacBlock.iconSize, start = paragraphStart, turn = (host as? MacNoteTextView)?.arrowTurn
        // Drawn on the main thread, as all of the page.
        let left = MainActor.assumeIsolated { turn.map { $0.line == start ? $0.left : 0 } ?? 0 }
        context.saveGState()
        context.translateBy(x: point.x + frame.midX, y: point.y + frame.midY)
        context.rotate(by: (isShut ? 1 : -1) * left * .pi / 2)
        drawIcon(KoreIcon.asset(isShut ? "ChevronRight" : "ChevronDown", size: size),
                 in: CGRect(x: -size / 2, y: -size / 2, width: size, height: size), ink: ink, context: context)
        context.restoreGState()
    }
}

/// A heading with a section, a bullet whose words are a heading, a callout
/// with a fold sign.
extension MacMarkerFragment: MacFoldingLine {
    private enum Folding {
        case callout(isShut: Bool), heading(MacFoldMark)

        var isShut: Bool {
            switch self {
            case .callout(let isShut): isShut
            case .heading(let mark): mark.isShut
            }
        }
    }

    private var folding: Folding? {
        guard let string = (textElement as? NSTextParagraph)?.attributedString, string.length > 0 else { return nil }
        if let mark = string.attribute(.macFold, at: 0, effectiveRange: nil) as? MacFoldMark { return .heading(mark) }
        return (string.attribute(.macBlock, at: 0, effectiveRange: nil) as? MacBlock)?.isShut.map { .callout(isShut: $0) }
    }

    var isShut: Bool? { folding?.isShut }

    var foldName: String { if case .callout = folding { "callout" } else { "section" } }

    var arrowInk: MacTokens.Ink { .textMuted }

    var arrowFrame: CGRect? {
        guard let folding, let line = ownLines.last else { return nil }
        let middle = if case .heading(let mark) = folding { capMiddle(of: line, in: mark.font) } else { capMiddle(of: line) }
        let size = MacBlock.iconWidth, end = line.lastWordEnd
        let x = isRightToLeft ? end - MacTokens.space2 - size : end + MacTokens.space2
        return CGRect(x: x, y: middle - size / 2, width: size, height: size)
    }
}

extension MacNoteTextView {
    /// The start of the line whose arrow is under `point`.
    func foldArrow(at point: NSPoint) -> Int? {
        guard let (fragment, local) = drawnFragment(at: point), let line = fragment as? any MacFoldingLine, line.isShut != nil,
              line.arrowFrame?.insetBy(dx: -MacTokens.space1, dy: -MacTokens.space1).contains(local) == true else { return nil }
        return line.paragraphStart
    }

    /// Swings the arrow of the line at `start` to where it now points.
    func turnArrow(at start: Int) {
        arrowTurn?.stop()
        arrowTurn = MacTokens.reduceMotion ? nil : MacLineTurn(line: start, in: self) { $0.redrawArrow(at: $1) }
    }

    fileprivate func redrawArrow(at start: Int) {
        guard let manager = textLayoutManager, let place = manager.location(manager.documentRange.location, offsetBy: start),
              let fragment = manager.textLayoutFragment(for: place), let frame = (fragment as? any MacFoldingLine)?.arrowFrame else { return }
        let page = fragment.layoutFragmentFrame.origin
        setNeedsDisplay(frame.offsetBy(dx: page.x + textContainerOrigin.x, dy: page.y + textContainerOrigin.y).insetBy(dx: -1, dy: -1))
    }

    /// Each arrow on screen, a button for VoiceOver and UI tests, named as in Tauri.
    func drawnFoldArrows() -> [NSAccessibilityElement] {
        drawnControls(arrowElements) { fragment, start in
            guard let line = fragment as? any MacFoldingLine, let isShut = line.isShut, let frame = line.arrowFrame else { return nil }
            return DrawnControl(frame: frame, role: .button, label: "\(isShut ? "Expand" : "Collapse") \(line.foldName)") { [weak self] in
                self?.onToggleFold?(start)
            }
        }
    }
}
