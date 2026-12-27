import AppKit

/// On the line of a heading with something under it: its arrow.
final class MacFoldMark: NSObject {
    /// Its lines are out of sight.
    let isShut: Bool
    /// The face of the words the arrow is level with.
    let font: NSFont
    init(isShut: Bool, font: NSFont) { self.isShut = isShut; self.font = font }
}

/// The arrow after a title's last word, as on the iPhone: a heading with a
/// section, a bullet whose words are a heading, a callout with a fold sign.
extension MacMarkerFragment {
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

    /// Whether what its arrow folds is out of sight; nil without an arrow.
    var isShut: Bool? { folding?.isShut }

    /// What VoiceOver calls the arrow, named as in Tauri.
    var arrowLabel: String? {
        folding.map { folding in
            let name = if case .callout = folding { "callout" } else { "section" }
            return "\(folding.isShut ? "Expand" : "Collapse") \(name)"
        }
    }

    /// The arrow's place, just after the title's last word (24 pt, as on the
    /// iPhone), in this fragment's coordinates.
    var arrowFrame: CGRect? {
        guard let folding, let line = ownLines.last else { return nil }
        let middle = if case .heading(let mark) = folding { capMiddle(of: line, in: mark.font) } else { capMiddle(of: line) }
        let size = MacBlock.iconWidth, end = lastWordEnd(of: line)
        let x = isRightToLeft ? end - MacTokens.space2 - size : end + MacTokens.space2
        return CGRect(x: x, y: middle - size / 2, width: size, height: size)
    }

    func drawArrow(at point: CGPoint, in context: CGContext) {
        guard let isShut, let frame = arrowFrame else { return }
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
    /// The start of the line whose arrow is under `point`.
    func foldArrow(at point: NSPoint) -> Int? {
        guard let (fragment, local) = markerFragment(at: point), fragment.arrowFrame?.contains(local) == true else { return nil }
        return fragment.paragraphStart
    }

    /// Each arrow on screen, a button for VoiceOver and UI tests.
    func drawnFoldArrows() -> [NSAccessibilityElement] {
        drawnControls(arrowElements) { fragment, start in
            guard let label = fragment.arrowLabel, let frame = fragment.arrowFrame else { return nil }
            return DrawnControl(frame: frame, role: .button, label: label) { [weak self] in
                self?.onToggleFold?(start)
            }
        }
    }
}
