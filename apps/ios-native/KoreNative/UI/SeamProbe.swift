import UIKit

/// PROBE, never to be joined: what UIKit asks for, what it is given and what it keeps.
extension NoteTextView {
    static var asked: [String] = []
}

extension SelectionDisplay {
    static func dump(_ highlight: UIView, rects: [UITextSelectionRect], view: NoteTextView) {
        guard let vault = UserDefaults.standard.string(forKey: "KoreVaultPath") else { return }
        var out = ["highlight on screen \(highlight.convert(highlight.bounds, to: nil)), text view \(view.convert(view.bounds, to: nil)), offset \(view.contentOffset.y), text inset \(view.textContainerInset.top), \(rects.count) rects kept"]
        for rect in rects.prefix(5) {
            let shown = highlight.convert(rect.rect, to: nil)
            out.append(String(format: "kept x %.4f y %.4f w %.4f h %.4f; on screen %.4f to %.4f", rect.rect.minX, rect.rect.minY, rect.rect.width, rect.rect.height, shown.minY, shown.maxY))
        }
        out += NoteTextView.asked
        try? out.joined(separator: "\n").write(toFile: vault + ".seam.txt", atomically: true, encoding: .utf8)
    }
}
