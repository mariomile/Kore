import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The selected-block cards' geometry, the iPhone's and the Mac's alike
/// (Mario 2026-12-21: the same card on both): one card per block, and two
/// that meet keep a seam between them instead of overlapping.
enum BlockCards {
    /// `cards` top to bottom, each pair that would come closer than `gap`
    /// split at their middle with `gap` between them.
    static func seamed(_ cards: [CGRect], gap: CGFloat) -> [CGRect] {
        var frames = cards
        for i in frames.indices.dropFirst() {
            let above = frames[i - 1], below = frames[i]
            guard above.maxY + gap > below.minY else { continue }
            let seam = (above.maxY + below.minY) / 2
            frames[i - 1].size.height = seam - gap / 2 - above.minY
            frames[i].origin.y = seam + gap / 2
            frames[i].size.height = below.maxY - frames[i].minY
        }
        return frames
    }
}
