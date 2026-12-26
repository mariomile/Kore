import UIKit

/// The page's lines on their way to the places a new text width gives them:
/// blocks get selected and their rings take room, or the selection ends.
///
/// As in a fold (`PageFold`), the page lands in its new layout at once and
/// only layers move after it. Every paragraph slides from where it stood, its
/// words already wrapped anew. One that grew shows down to where the next one
/// is, so no line is ever drawn over another.
@MainActor
struct RewrapMotion {
    /// A paragraph on screen: its edges, down from the screen's top.
    private struct Band {
        let offset: Int
        var top: CGFloat
        var bottom: CGFloat
    }

    /// A paragraph where it is on the page now, and how far from there its
    /// two edges stood.
    private struct Move {
        let top: CGFloat
        let bottom: CGFloat
        let above: CGFloat
        let below: CGFloat
    }

    /// Something drawn on the page: how far away it stood, and how much taller
    /// it got.
    private struct Piece {
        let layer: CALayer
        let from: CGFloat
        var growth: CGFloat = 0
    }

    private let view: NoteTextView
    private let before: [Int: Band]
    /// The page as it stood: the lines pushed off the screen are no longer
    /// laid out, and leave as they were drawn.
    private let picture: UIView?

    /// Taken on a laid out page, before its width changes. `keepsLeaving`: the
    /// lines pushed past the screen's foot are seen out, unless the page is
    /// growing there (the keyboard goes) and brings new ones.
    init(_ view: NoteTextView, keepsLeaving: Bool) {
        self.view = view
        before = Dictionary(Self.shown(on: view).map { ($0.offset, $0) }, uniquingKeysWith: { first, _ in first })
        picture = keepsLeaving ? view.snapshotView(afterScreenUpdates: false) : nil
    }

    /// Sets the page moving once it is laid out. `still` stays where it is.
    func run(still: [UIView]) {
        let moves = moves()
        guard let last = moves.last else { return }
        view.foldTail?.removeFromSuperview()
        let tail = view.leavingLines(-last.below, in: picture)
        view.foldTail = tail
        let resting = (still + [view.zoomBar, tail].compactMap { $0 }).map(\.layer)
        let pieces = Self.layers(of: view.layer, on: view, bands: moves.map { ($0.top, $0.bottom) }, but: resting).map { layer in
            // The last run's springs are in `before` already.
            layer.stopSettling()
            if layer.mask?.name == Self.maskName { layer.mask = nil }
            return piece(of: layer, moves: moves)
        }
        let masked = pieces.filter { $0.growth > 0.5 && $0.layer.mask == nil }.map { (piece: $0, mask: mask(for: $0.layer)) }
        let spring = KoreTokensGen.Motion.smooth
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak view] in
            MainActor.assumeIsolated {
                for (piece, mask) in masked where piece.layer.mask === mask { piece.layer.mask = nil }
                tail?.removeFromSuperview()
                if view?.foldTail === tail { view?.foldTail = nil }
            }
        }
        for piece in pieces { piece.layer.settle("position.y", from: piece.from, spring) }
        for (piece, mask) in masked { mask.settle("position.y", from: -piece.growth, spring) }
        tail?.layer.settle("position.y", from: last.below, spring)
        CATransaction.commit()
    }

    /// How far a piece may reach over its paragraph's edges: the ink of a
    /// line, a selected block's card.
    private static let overhang = Tokens.space3

    private func piece(of layer: CALayer, moves: [Move]) -> Piece {
        let frame = layer.convert(layer.bounds, to: view.layer)
        let start = Self.shifts(at: min(frame.midY, frame.minY + Self.overhang), in: moves).above
        let end = Self.shifts(at: max(frame.midY, frame.maxY - Self.overhang), in: moves).below
        // A ring stands at its block's middle.
        if layer.delegate is BlockMark { return Piece(layer: layer, from: (start + end) / 2) }
        return Piece(layer: layer, from: start, growth: start - end)
    }

    static let maskName = "kore.rewrap"

    /// Shows a layer whole; moved up, only down to where the next one is.
    private func mask(for layer: CALayer) -> CALayer {
        let mask = CALayer(), bounds = layer.bounds, side = CGFloat(KoreTokensGen.Space.s8)
        mask.name = Self.maskName
        mask.backgroundColor = CGColor(gray: 0, alpha: 1)
        mask.frame = CGRect(x: bounds.minX - side, y: bounds.minY - side, width: bounds.width + 2 * side, height: bounds.height + side)
        layer.mask = mask
        return mask
    }

    // MARK: Where the paragraphs were

    /// The paragraphs as the layout has them.
    private static func bands(on view: NoteTextView) -> [Band] {
        guard let layout = view.textLayoutManager, let content = layout.textContentManager, let shown = view.textOnScreen(around: 0),
              let start = content.location(content.documentRange.location, offsetBy: shown.location) else { return [] }
        let up = view.contentOffset.y - view.textContainerInset.top
        var bands: [Band] = []
        layout.enumerateTextLayoutFragments(from: start, options: []) { fragment in
            let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            guard offset < NSMaxRange(shown) else { return false }
            let frame = fragment.layoutFragmentFrame
            bands.append(Band(offset: offset, top: frame.minY - up, bottom: frame.maxY - up))
            return true
        }
        return bands
    }

    /// The paragraphs as the screen shows them: with a run still going, on
    /// their way, each down to where the next one is.
    private static func shown(on view: NoteTextView) -> [Band] {
        var bands = bands(on: view)
        let down = view.contentOffset.y
        let moving = layers(of: view.layer, on: view, bands: bands.map { ($0.top + down, $0.bottom + down) }, but: []).filter(\.isSettling)
        guard !moving.isEmpty else { return bands }
        let ways = moving.map { layer in (middle: layer.convert(layer.bounds, to: view.layer).midY - down, offset: layer.settlingOffset) }
        let laid = bands
        for index in bands.indices {
            let way = ways.first { laid[index].top <= $0.middle && $0.middle <= laid[index].bottom }?.offset ?? 0
            bands[index].top += way
            bands[index].bottom += way
        }
        for index in bands.indices.dropLast() { bands[index].bottom = bands[index + 1].top }
        return bands
    }

    private func moves() -> [Move] {
        let now = Self.bands(on: view), down = view.contentOffset.y
        guard let known = now.first(where: { before[$0.offset] != nil }), let old = before[known.offset] else { return [] }
        // A paragraph that was off the screen comes along with its neighbour.
        var shift = old.top - known.top
        return now.map { band in
            let old = before[band.offset]
            let above = old.map { $0.top - band.top } ?? shift
            shift = old.map { $0.bottom - band.bottom } ?? shift
            return Move(top: band.top + down, bottom: band.bottom + down, above: above, below: shift)
        }
    }

    /// How far the paragraph at `height` on the page has to go, by its top
    /// edge and by its bottom one. What is over the text goes with the first
    /// paragraph, what is under it with the last.
    private static func shifts(at height: CGFloat, in moves: [Move]) -> (above: CGFloat, below: CGFloat) {
        guard let move = moves.last(where: { $0.top <= height }) else { return (moves[0].above, moves[0].above) }
        return height > move.bottom ? (move.below, move.below) : (move.above, move.below)
    }

    /// The layers that move, each on its own: the lines, the cards, the rings.
    /// One that holds several paragraphs (`bands`, on the page) gives its own.
    private static func layers(of parent: CALayer, on view: UIView, bands: [(top: CGFloat, bottom: CGFloat)], but resting: [CALayer]) -> [CALayer] {
        (parent.sublayers ?? []).flatMap { layer -> [CALayer] in
            guard !resting.contains(where: { $0 === layer }) else { return [] }
            guard !(layer.delegate is BlockMark), layer.sublayers?.isEmpty == false else { return [layer] }
            let frame = layer.convert(layer.bounds, to: view.layer)
            let held = bands.filter { frame.minY <= $0.top && $0.bottom <= frame.maxY }
            return held.count > 1 ? layers(of: layer, on: view, bands: bands, but: resting) : [layer]
        }
    }
}
