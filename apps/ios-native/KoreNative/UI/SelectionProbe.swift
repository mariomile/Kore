import UIKit

/// A probe, never to be joined: what UIKit asks for as a long selection
/// scrolls, what it is given and what it keeps.
@MainActor
enum SelectionProbe {
    private static let file: FileHandle? = {
        guard let vault = UserDefaults.standard.string(forKey: "KoreVaultPath") else { return nil }
        FileManager.default.createFile(atPath: vault + ".selection.txt", contents: nil)
        return FileHandle(forWritingAtPath: vault + ".selection.txt")
    }()

    static func log(_ line: String) { file?.write(Data((line + "\n").utf8)) }

    static func text(_ rects: [UITextSelectionRect]) -> String {
        let lines = rects.map(\.rect).filter { $0.width > 1 }
        func ends(_ marked: [UITextSelectionRect]) -> String { marked.map { "\(Int($0.rect.minY))" }.joined(separator: ",") }
        return "\(rects.count) from \(Int(lines.map(\.minY).min() ?? -1)) to \(Int(lines.map(\.maxY).max() ?? -1)), start at \(ends(rects.filter(\.containsStart))), end at \(ends(rects.filter(\.containsEnd)))"
    }
}
