import SwiftUI

// Kore's motion pieces on Apple's own animation APIs (TextRenderer,
// scrollTransition, springs). Each one stands still under Reduce Motion.

// MARK: - Strikethrough sweep

/// A task's text, struck through by a line that sweeps left to right
/// across each line in turn as `progress` goes from 0 to 1.
struct StrikeSweep: TextRenderer, Animatable {
    var progress: Double
    let color: Color

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout { ctx.draw(line) }
        guard progress > 0 else { return }
        let lines = Array(layout)
        var remaining = lines.reduce(0) { $0 + $1.typographicBounds.width } * progress
        for line in lines where remaining > 0 {
            let bounds = line.typographicBounds
            let width = min(bounds.width, remaining)
            remaining -= width
            // Across the middle of the lower-case letters.
            let y = bounds.origin.y - bounds.ascent * 0.3
            ctx.fill(Path(CGRect(x: bounds.origin.x, y: y - 0.6, width: width, height: 1.2)), with: .color(color))
        }
    }
}

// MARK: - Lists

extension View {
    /// Rows and cards ease back as they reach the top or bottom edge of a
    /// scroll view: a touch smaller and lighter, in full at rest. Under
    /// Reduce Motion only the fade remains, lighter.
    func edgeFade() -> some View { modifier(EdgeFade()) }
}

private struct EdgeFade: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.scrollTransition(.interactive, axis: .vertical) { view, phase in
            view
                .scaleEffect(phase.isIdentity || reduceMotion ? 1 : 0.95)
                .opacity(phase.isIdentity ? 1 : reduceMotion ? 0.85 : 0.6)
        }
    }
}
