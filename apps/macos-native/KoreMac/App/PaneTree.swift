import CoreGraphics
import Foundation

/// The free tiling of a split tab (Tauri's packages/core/src/workspace/pane-tree.ts,
/// Mario 2026-12-17: every pane splits right or below, nested as deep as you
/// like). Leaves are panes; an inner node lays its children side by side
/// (`row`) or stacked (`column`), each taking its share of `sizes` (fractions
/// summing to 1). Every operation is pure.
indirect enum PaneTree: Equatable, Codable {
    case pane(UUID)
    case split(id: UUID, axis: Axis, children: [PaneTree], sizes: [CGFloat])

    enum Axis: Equatable, Codable { case row, column }

    /// Where a new pane lands next to an existing one.
    enum Side: Equatable, CaseIterable {
        case left, right, top, bottom
        var axis: Axis { self == .left || self == .right ? .row : .column }
        var before: Bool { self == .left || self == .top }
    }

    /// The space between two children: what you see as the gutter and drag
    /// to resize (`index` is the child before it).
    struct Gap: Equatable {
        let split: UUID
        let index: Int
        let axis: Axis
        let rect: CGRect
        /// The length the split's children share, gaps left out.
        let length: CGFloat
        let sizes: [CGFloat]

        /// The one-point line along its middle, where a look draws one, in the
        /// whole tree's `bounds`. An end that stops at another gap runs on to
        /// that gap's own line: the two touch, and neither covers the other.
        func line(in bounds: CGRect) -> CGRect {
            let row = axis == .row
            let near = (((row ? rect.width : rect.height) - 1) / 2).rounded(.down)
            let far = (row ? rect.width : rect.height) - near - 1
            var start = row ? rect.minY : rect.minX, end = row ? rect.maxY : rect.maxX
            if start > (row ? bounds.minY : bounds.minX) { start -= far }
            if end < (row ? bounds.maxY : bounds.maxX) { end += near }
            return row ? CGRect(x: rect.minX + near, y: start, width: 1, height: end - start)
                       : CGRect(x: start, y: rect.minY + near, width: end - start, height: 1)
        }
    }

    var id: UUID {
        switch self {
        case .pane(let id), .split(let id, _, _, _): id
        }
    }

    /// Every pane, in reading order (left to right, top to bottom).
    var leaves: [UUID] {
        switch self {
        case .pane(let id): [id]
        case .split(_, _, let children, _): children.flatMap(\.leaves)
        }
    }

    static func normalized(_ sizes: [CGFloat]) -> [CGFloat] {
        let usable = sizes.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let total = usable.reduce(0, +)
        guard total > 0 else { return sizes.map { _ in 1 / CGFloat(sizes.count) } }
        return usable.map { $0 / total }
    }

    /// `leaf` on `side` of the node `target`. A target already in a split
    /// along the same axis gives the new pane half its share; otherwise it
    /// becomes a split of two halves named `splitID`.
    func splitting(_ target: UUID, side: Side, with leaf: UUID, splitID: UUID = UUID()) -> PaneTree {
        let axis = side.axis
        let new = PaneTree.pane(leaf)
        if id == target {
            if case .split(let id, axis, let children, let sizes) = self {
                let share = 1 / CGFloat(children.count + 1)
                let rest = sizes.map { $0 * (1 - share) }
                return .split(id: id, axis: axis, children: side.before ? [new] + children : children + [new],
                              sizes: Self.normalized(side.before ? [share] + rest : rest + [share]))
            }
            return .split(id: splitID, axis: axis, children: side.before ? [new, self] : [self, new], sizes: [0.5, 0.5])
        }
        guard case .split(let id, let ownAxis, var children, var sizes) = self else { return self }
        if ownAxis == axis, let index = children.firstIndex(where: { $0.id == target }) {
            let half = sizes[index] / 2
            sizes[index] = half
            let at = side.before ? index : index + 1
            children.insert(new, at: at)
            sizes.insert(half, at: at)
            return .split(id: id, axis: axis, children: children, sizes: Self.normalized(sizes))
        }
        return .split(id: id, axis: ownAxis, children: children.map { $0.splitting(target, side: side, with: leaf, splitID: splitID) }, sizes: sizes)
    }

    /// The tree without pane `leaf`: its share goes to its siblings, a split
    /// left with one child gives way to it, and a child split along its new
    /// parent's axis merges in. Nil when the last pane goes.
    func removing(_ leaf: UUID) -> PaneTree? {
        switch self {
        case .pane(let id): return id == leaf ? nil : self
        case .split(let id, let axis, let children, let sizes):
            var kept: [PaneTree] = []
            var shares: [CGFloat] = []
            for (index, child) in children.enumerated() {
                guard let next = child.removing(leaf) else { continue }
                if case .split(_, axis, let inner, let innerSizes) = next {
                    kept += inner
                    shares += innerSizes.map { $0 * sizes[index] }
                } else {
                    kept.append(next)
                    shares.append(sizes[index])
                }
            }
            if kept.isEmpty { return nil }
            if kept.count == 1 { return kept[0] }
            return .split(id: id, axis: axis, children: kept, sizes: Self.normalized(shares))
        }
    }

    /// One split's shares, normalized.
    func resizing(_ split: UUID, to newSizes: [CGFloat]) -> PaneTree {
        guard case .split(let id, let axis, let children, let sizes) = self else { return self }
        if id == split {
            return newSizes.count == children.count ? .split(id: id, axis: axis, children: children, sizes: Self.normalized(newSizes)) : self
        }
        return .split(id: id, axis: axis, children: children.map { $0.resizing(split, to: newSizes) }, sizes: sizes)
    }

    /// One split's shares, nil when no split has that id.
    func sizes(of split: UUID) -> [CGFloat]? {
        guard case .split(let id, _, let children, let sizes) = self else { return nil }
        return id == split ? sizes : children.lazy.compactMap { $0.sizes(of: split) }.first
    }

    /// Equal shares in every split.
    var equalized: PaneTree {
        guard case .split(let id, let axis, let children, _) = self else { return self }
        return .split(id: id, axis: axis, children: children.map(\.equalized),
                      sizes: children.map { _ in 1 / CGFloat(children.count) })
    }

    /// Two panes trade places.
    func swapping(_ one: UUID, _ two: UUID) -> PaneTree {
        switch self {
        case .pane(let id): id == one ? .pane(two) : id == two ? .pane(one) : self
        case .split(let id, let axis, let children, let sizes):
            .split(id: id, axis: axis, children: children.map { $0.swapping(one, two) }, sizes: sizes)
        }
    }

    /// Every pane's box in `rect`, `gap` points between any two.
    func rects(in rect: CGRect, gap: CGFloat) -> [UUID: CGRect] {
        var out: [UUID: CGRect] = [:]
        visit(rect, gap: gap, panes: { out[$0] = $1 }, gaps: { _ in })
        return out
    }

    /// Every gutter between two children, for resizing.
    func gaps(in rect: CGRect, gap: CGFloat) -> [Gap] {
        var out: [Gap] = []
        visit(rect, gap: gap, panes: { _, _ in }, gaps: { out.append($0) })
        return out
    }

    private func visit(_ rect: CGRect, gap: CGFloat, panes: (UUID, CGRect) -> Void, gaps: (Gap) -> Void) {
        switch self {
        case .pane(let id): panes(id, rect)
        case .split(let id, let axis, let children, let sizes):
            let row = axis == .row
            let length = max(0, (row ? rect.width : rect.height) - gap * CGFloat(children.count - 1))
            var offset = row ? rect.minX : rect.minY
            for (index, child) in children.enumerated() {
                let span = (sizes[index] * length).rounded()
                let box = row ? CGRect(x: offset, y: rect.minY, width: span, height: rect.height)
                              : CGRect(x: rect.minX, y: offset, width: rect.width, height: span)
                child.visit(index == children.count - 1 ? Self.toEnd(box, of: rect, axis: axis) : box,
                            gap: gap, panes: panes, gaps: gaps)
                offset += span
                if index < children.count - 1 {
                    gaps(Gap(split: id, index: index, axis: axis,
                             rect: row ? CGRect(x: offset, y: rect.minY, width: gap, height: rect.height)
                                       : CGRect(x: rect.minX, y: offset, width: rect.width, height: gap),
                             length: length, sizes: sizes))
                    offset += gap
                }
            }
        }
    }

    /// The last child runs to the split's far edge, so rounding never leaves a seam.
    private static func toEnd(_ box: CGRect, of rect: CGRect, axis: Axis) -> CGRect {
        axis == .row ? CGRect(x: box.minX, y: box.minY, width: rect.maxX - box.minX, height: box.height)
                     : CGRect(x: box.minX, y: box.minY, width: box.width, height: rect.maxY - box.minY)
    }

    /// The pane beside `id` toward `side`: of those whose near edge meets this
    /// pane's far edge, the one sharing most of it, the first in reading order
    /// when several share as much. Nil at the border. Boxes are in a square
    /// wide enough that whole points tell thin shares apart, y growing downward.
    func neighbour(of id: UUID, toward side: Side) -> UUID? {
        let boxes = rects(in: CGRect(x: 0, y: 0, width: 100_000, height: 100_000), gap: 0)
        guard let from = boxes[id] else { return nil }
        let epsilon: CGFloat = 0.5
        var best: (id: UUID, overlap: CGFloat)?
        for other in leaves where other != id {
            guard let box = boxes[other] else { continue }
            let touches: Bool
            let overlap: CGFloat
            switch side {
            case .right: touches = abs(box.minX - from.maxX) < epsilon; overlap = min(box.maxY, from.maxY) - max(box.minY, from.minY)
            case .left: touches = abs(box.maxX - from.minX) < epsilon; overlap = min(box.maxY, from.maxY) - max(box.minY, from.minY)
            case .bottom: touches = abs(box.minY - from.maxY) < epsilon; overlap = min(box.maxX, from.maxX) - max(box.minX, from.minX)
            case .top: touches = abs(box.maxY - from.minY) < epsilon; overlap = min(box.maxX, from.maxX) - max(box.minX, from.minX)
            }
            if touches, overlap > epsilon, overlap > best?.overlap ?? 0 { best = (other, overlap) }
        }
        return best?.id
    }
}
