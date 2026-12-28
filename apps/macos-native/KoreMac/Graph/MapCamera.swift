import Foundation

/// Where the map sits on screen: points per map unit, and where its origin is.
struct MapCamera: Equatable, Sendable {
    var scale = 1.0
    var origin = CGPoint.zero

    static let closest = 4.0
    /// How close a group is brought: two notes must not fill the screen.
    private static let closestFit = 3.2
    private static let margin = (side: 18.0, top: 30.0, bottom: 6.0)

    init() {}

    /// Shows `box`, in map units, with the ground around its dots, in a view of `room`.
    init(fitting dots: CGRect, in room: CGSize) {
        let box = dots.insetBy(dx: -MapScene.ground, dy: -MapScene.ground)
        let width = max(1, room.width - 2 * Self.margin.side), height = max(1, room.height - Self.margin.top - Self.margin.bottom)
        scale = min(Self.closestFit, width / max(1, box.width), height / max(1, box.height))
        origin = CGPoint(x: room.width / 2 - scale * box.midX, y: Self.margin.top + height / 2 - scale * box.midY)
    }

    func screen(_ place: CGPoint) -> CGPoint { CGPoint(x: place.x * scale + origin.x, y: place.y * scale + origin.y) }
    func place(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale) }

    func screen(_ box: CGRect) -> CGRect {
        CGRect(origin: screen(box.origin), size: CGSize(width: box.width * scale, height: box.height * scale))
    }

    /// Closer by `factor`, what is under `point` staying there. Never much
    /// further than `fitted`, the scale the whole map is shown at.
    func zoomed(by factor: Double, about point: CGPoint, fitted: Double) -> MapCamera {
        let still = place(point)
        var next = self
        next.scale = min(Self.closest, max(fitted * 0.7, scale * factor))
        next.origin = CGPoint(x: point.x - still.x * next.scale, y: point.y - still.y * next.scale)
        return next
    }

    func moved(by step: CGSize) -> MapCamera {
        var next = self
        next.origin.x += step.width
        next.origin.y += step.height
        return next
    }

    /// Part of the way to `end`: the middle of the view goes straight there
    /// while the scale grows evenly.
    func toward(_ end: MapCamera, _ share: Double, in size: CGSize) -> MapCamera {
        guard share < 1 else { return end }
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let from = place(middle), to = end.place(middle)
        var next = self
        next.scale = scale * pow(end.scale / scale, share)
        next.origin = CGPoint(x: middle.x - (from.x + (to.x - from.x) * share) * next.scale, y: middle.y - (from.y + (to.y - from.y) * share) * next.scale)
        return next
    }

    /// Close enough to `other` to be the same view.
    func isNear(_ other: MapCamera) -> Bool {
        abs(other.scale / scale - 1) < 0.01 && hypot(other.origin.x - origin.x, other.origin.y - origin.y) < 3
    }
}

/// A camera on its way from one view to another.
struct MapFlight: Equatable, Sendable {
    let from: MapCamera, to: MapCamera
    let start: Date
    static let length = 0.42

    func isOver(at date: Date) -> Bool { date.timeIntervalSince(start) >= Self.length }

    func camera(at date: Date, in size: CGSize) -> MapCamera {
        let left = 1 - min(1, max(0, date.timeIntervalSince(start) / Self.length))
        return from.toward(to, 1 - left * left * left, in: size)
    }
}
