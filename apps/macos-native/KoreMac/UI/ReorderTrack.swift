import Foundation

/// The places a drag can land on, along one axis: where every item sits,
/// which one the dragged item is over, and how far each moves to make room.
struct ReorderTrack<ID: Hashable> {
    var order: [ID] = []
    var spans: [ID: ClosedRange<CGFloat>] = [:]

    /// The item whose centre is nearest the dragged one's (dnd-kit's closestCenter).
    func target(of id: ID, travel: CGFloat) -> ID {
        guard let span = spans[id] else { return id }
        let centre = Self.centre(span) + travel
        func distance(_ other: ID) -> CGFloat { spans[other].map { abs(Self.centre($0) - centre) } ?? .infinity }
        return order.min { distance($0) < distance($1) } ?? id
    }

    /// The dragged item follows the pointer; the ones it passed step into
    /// the room it left.
    func offset(of id: ID, dragging dragged: ID, travel: CGFloat) -> CGFloat {
        if id == dragged { return travel }
        guard let span = spans[dragged], let at = order.firstIndex(of: id), let from = order.firstIndex(of: dragged),
              let to = order.firstIndex(of: target(of: dragged, travel: travel)) else { return 0 }
        let room = span.upperBound - span.lowerBound + gap
        if at > from, at <= to { return -room }
        if at < from, at >= to { return room }
        return 0
    }

    /// The space between two neighbours.
    private var gap: CGFloat {
        guard order.count > 1, let first = spans[order[0]], let second = spans[order[1]] else { return 0 }
        return max(0, second.lowerBound - first.upperBound)
    }

    private static func centre(_ span: ClosedRange<CGFloat>) -> CGFloat { (span.lowerBound + span.upperBound) / 2 }
}
