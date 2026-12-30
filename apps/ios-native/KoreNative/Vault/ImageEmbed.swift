import Foundation

/// The syntax of an embedded picture.
enum ImageEmbed {
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "avif"]

    static func isWeb(_ source: String) -> Bool {
        let source = source.lowercased()
        return source.hasPrefix("https://") || source.hasPrefix("http://")
    }

    /// `40` or `40x30`, as an embed's last `|` part.
    static func isSize(_ part: String) -> Bool {
        part.range(of: #"^\d+(x\d+)?$"#, options: .regularExpression) != nil
    }

    /// The picture an embed names and the size Obsidian's syntax asks for:
    /// `![[photo.png|300]]`, `![alt|40](face.jpg)`, `![|40x30](<a b.png> "t")`.
    /// Nil for a note embed (`![[Note]]`).
    static func read(_ embed: String) -> (source: String, width: CGFloat?, height: CGFloat?)? {
        var source: String, label: String
        if embed.hasPrefix("![[") {
            let parts = embed.dropFirst(3).dropLast(2).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            source = (parts.first?.split(separator: "#", maxSplits: 1).first).map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            label = parts.count > 1 ? String(parts[1]) : ""
            guard extensions.contains((source as NSString).pathExtension.lowercased()) else { return nil }
        } else {
            guard let open = embed.range(of: "](") else { return nil }
            label = String(embed[embed.index(embed.startIndex, offsetBy: 2)..<open.lowerBound])
            source = String(embed[open.upperBound...].dropLast()).trimmingCharacters(in: .whitespaces)
            if source.hasPrefix("<"), let close = source.firstIndex(of: ">") {
                source = String(source[source.index(after: source.startIndex)..<close])
            } else if let space = source.firstIndex(of: " ") {
                source = String(source[..<space])
            }
        }
        guard !source.isEmpty else { return nil }
        // The size is the label's last `|` part: `40` or `40x30`.
        let size = label.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard isSize(size) else { return (source, nil, nil) }
        let numbers = size.split(separator: "x").compactMap { Double($0) }.map { CGFloat($0) }
        return (source, numbers.first, numbers.count > 1 ? numbers[1] : nil)
    }
}
