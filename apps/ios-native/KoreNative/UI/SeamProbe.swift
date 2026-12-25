import UIKit

/// PROBE, never to be joined: ways to hand UIKit the selection's lines, chosen
/// with `-seamWay <n>`, and what it draws from each, written beside the vault.
extension NoteTextView {
    static let seamWay = UserDefaults.standard.integer(forKey: "seamWay")

    /// 0 as in bcde67c83; 1 the start on an empty rect of its own, the first
    /// line like the others; 2 every line 0.01 pt taller; 3 a pixel taller;
    /// 4 UIKit's own lines; 5 lines from top to top with no height of their own
    /// under a whole point (all on whole points).
    func probed(_ rects: [UITextSelectionRect]) -> [UITextSelectionRect] {
        let lines = seamless(rects)
        func taller(_ more: CGFloat) -> [UITextSelectionRect] {
            lines.map { $0.rect.height < 1 ? $0 : MovedSelectionRect($0, frame: CGRect(x: $0.rect.minX, y: $0.rect.minY, width: $0.rect.width, height: $0.rect.height + more)) }
        }
        switch Self.seamWay {
        case 1:
            guard let first = lines.first(where: { $0.containsStart }) else { return lines }
            let start = DrawnSelectionRect(CGRect(x: first.rect.minX, y: first.rect.minY, width: 0, height: first.rect.height), isFirst: true)
            return [start] + lines.map { $0.containsStart ? MovedSelectionRect($0, frame: $0.rect, isFirst: false) : $0 }
        case 2: return taller(0.01)
        case 3: return taller(1 / max(traitCollection.displayScale, 1))
        case 4: return rects
        case 5:
            return lines.map { line in
                guard line.rect.height >= 1 else { return line }
                let top = line.rect.minY.rounded(), foot = line.rect.maxY.rounded()
                return MovedSelectionRect(line, frame: CGRect(x: line.rect.minX, y: top, width: line.rect.width, height: foot - top))
            }
        default: return lines
        }
    }
}

extension SelectionDisplay {
    /// The first lines as given, and the views, layers and paths UIKit made of them.
    static func dump(_ highlight: UIView, rects: [UITextSelectionRect], view: NoteTextView) {
        guard let vault = UserDefaults.standard.string(forKey: "KoreVaultPath") else { return }
        func text(_ rect: CGRect) -> String { String(format: "x %.4f y %.4f w %.4f h %.4f foot %.4f", rect.minX, rect.minY, rect.width, rect.height, rect.maxY) }
        let scale = view.traitCollection.displayScale
        var out = ["way \(NoteTextView.seamWay), scale \(scale), offset \(view.contentOffset.y), text inset \(view.textContainerInset.top), \(rects.count) rects"]
        for rect in rects.prefix(8) {
            out.append("given \(text(rect.rect)) start \(rect.containsStart) end \(rect.containsEnd) \(type(of: rect)); on screen \(text(highlight.convert(rect.rect, to: nil)))")
        }
        func walk(_ layer: CALayer, _ depth: Int) {
            guard out.count < 80 else { return }
            var line = String(repeating: "  ", count: depth) + "\(type(of: layer)) of \(layer.delegate.map { String(describing: type(of: $0)) } ?? "none"): \(text(layer.frame)) bounds \(text(layer.bounds)) scale \(layer.contentsScale) mask \(layer.mask != nil) radius \(layer.cornerRadius) on screen \(text(layer.convert(layer.bounds, to: nil)))"
            if let shape = layer as? CAShapeLayer, let path = shape.path {
                var points: [String] = []
                path.applyWithBlock { element in
                    guard points.count < 60 else { return }
                    let kind = element.pointee.type
                    let count = kind == .closeSubpath ? 0 : kind == .addCurveToPoint ? 3 : kind == .addQuadCurveToPoint ? 2 : 1
                    points.append("\(kind.rawValue):" + (0..<count).map { String(format: "%.3f,%.3f", element.pointee.points[$0].x, element.pointee.points[$0].y) }.joined(separator: " "))
                }
                line += " path " + points.joined(separator: " | ")
            }
            out.append(line)
            layer.sublayers?.prefix(12).forEach { walk($0, depth + 1) }
        }
        out.append("drawn:")
        walk(highlight.layer, 0)
        try? out.joined(separator: "\n").write(toFile: vault + ".seam-\(NoteTextView.seamWay).txt", atomically: true, encoding: .utf8)
    }
}
