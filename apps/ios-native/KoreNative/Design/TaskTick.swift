import SwiftUI

/// The tick of a done task, as a line that draws itself: the one shape every
/// box of both apps draws. Its points are the icons' own, in their 24-point square.
struct TaskTick: Shape {
    enum Form {
        /// The Check icon's, in a filled disc.
        case disc
        /// The CheckCircle icon's, inside its ring.
        case ring
    }
    var form = Form.disc

    private var points: [CGPoint] {
        switch form {
        case .disc: [CGPoint(x: 4, y: 12.5), CGPoint(x: 9.5, y: 18), CGPoint(x: 20, y: 6.5)]
        case .ring: [CGPoint(x: 8.5, y: 12.5), CGPoint(x: 10.5, y: 14.5), CGPoint(x: 15.5, y: 9.5)]
        }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in path.addLines(points.map { CGPoint(x: rect.minX + $0.x * rect.width / 24, y: rect.minY + $0.y * rect.height / 24) }) }
    }

    /// The icons' line at `size` (`KoreIcon.asset`).
    static func line(_ size: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: size * (size < 20 ? 2 : size > 30 ? 1 : 1.5) / 24, lineCap: .round, lineJoin: .round)
    }

    // MARK: In a note, where the text draws it frame by frame

    /// How long a box in a note moves for after a tick.
    static let duration: CFTimeInterval = 0.5

    /// How much of the tick is there `age` seconds after the click.
    static func drawn(_ age: CFTimeInterval?) -> CGFloat {
        guard let age else { return 1 }
        let left = 1 - min(1, max(0, age) / 0.25)
        return 1 - left * left
    }

    /// The box's size `age` seconds after the click: squeezed, a touch over, then still.
    static func scale(_ age: CFTimeInterval?) -> CGFloat {
        age.map { 1 - 0.3 * exp(-7 * $0) * cos(12 * $0) } ?? 1
    }
}
