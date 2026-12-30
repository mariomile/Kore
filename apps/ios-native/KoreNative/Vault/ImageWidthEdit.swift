import Foundation

/// How wide a picture draws, as its embed says it (`![[photo.png|300]]`,
/// `![alt|300](a.png)`), and where its edge comes to rest while it is pulled.
enum ImageWidthEdit {
    /// `embed` with `width` as its size, or with none (nil): its own width.
    /// The words before the size stay; a size with a height (`40x30`) becomes
    /// the width alone, so the picture keeps its shape.
    static func written(_ embed: String, width: Int?) -> String {
        if embed.hasPrefix("![["), embed.hasSuffix("]]") {
            let parts = embed.dropFirst(3).dropLast(2).split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let label = parts.count > 1 && !parts[1].isEmpty ? sized(parts[1], width) : width.map(String.init) ?? ""
            return "![[" + parts[0] + (label.isEmpty ? "" : "|" + label) + "]]"
        }
        guard embed.hasPrefix("!["), let open = embed.range(of: "](") else { return embed }
        return "![" + sized(embed[embed.index(embed.startIndex, offsetBy: 2)..<open.lowerBound], width) + embed[open.lowerBound...]
    }

    /// The label with `width` as its last `|` part, in place of the size it had.
    private static func sized(_ label: Substring, _ width: Int?) -> String {
        var parts = label.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        if let last = parts.last, ImageEmbed.isSize(last) { parts.removeLast() }
        if let width { parts.append(String(width)) }
        return parts.joined(separator: "|")
    }

    /// A picture's edge never comes closer to its start than this.
    static let narrowest: CGFloat = 40
    /// How close to a stop the edge is drawn to it.
    static let pull: CGFloat = 8

    /// The widths a picture stops at: a third of the column, half of it, and
    /// `widest`, the column or what a tall picture's height allows.
    static func stops(column: CGFloat, widest: CGFloat) -> [CGFloat] {
        [column / 3, column / 2].map { $0.rounded() }.filter { $0 + pull < widest } + [widest]
    }

    /// Where the edge rests when it is pulled to `width`, and whether that is a stop.
    static func settled(_ width: CGFloat, column: CGFloat, widest: CGFloat) -> (width: CGFloat, isStop: Bool) {
        if width >= widest { return (widest, true) }
        if let stop = stops(column: column, widest: widest).first(where: { abs($0 - width) <= pull }) { return (stop, true) }
        return (max(min(narrowest, widest), width.rounded()), false)
    }

    /// The next stop wider (or narrower) than `width`; nil past the last one.
    static func stepped(_ width: CGFloat, wider: Bool, column: CGFloat, widest: CGFloat) -> CGFloat? {
        let stops = stops(column: column, widest: widest)
        return wider ? stops.first { $0 > width + 0.5 } : stops.last { $0 < width - 0.5 }
    }
}
