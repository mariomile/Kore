import CryptoKit
import Foundation

/// The room a block's board, calendar or timeline asked for when it was last
/// drawn on this Mac. Known only once drawn, it is remembered across launches,
/// so a note opens with its block at its own height and the text under it stays put.
@MainActor enum BlockFit {
    private static let key = "kore.blockFits"
    /// Blocks remembered at most; past it the store starts over.
    private static let most = 500
    private static var fits = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]

    static func last(of fence: CollectionFence, as layout: SavedView.Layout) -> CGFloat? {
        fits[slot(fence, layout)].map { CGFloat($0) }
    }

    static func keep(_ fit: CGFloat, of fence: CollectionFence, as layout: SavedView.Layout) {
        let slot = slot(fence, layout)
        guard fits[slot] != Double(fit) else { return }
        if fits.count >= most { fits = [:] }
        fits[slot] = Double(fit)
        UserDefaults.standard.set(fits, forKey: key)
    }

    /// The fence's lines can hold a filter's words: only their hash leaves the note.
    private static func slot(_ fence: CollectionFence, _ layout: SavedView.Layout) -> String {
        SHA256.hash(data: Data((layout.rawValue + "\n" + fence.block).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
