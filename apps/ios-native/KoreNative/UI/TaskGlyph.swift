import CoreGraphics

/// The boxes Obsidian's extra task marks draw as, the same on the Mac and
/// the iPhone (CoreGraphics only): in progress a ring half filled, dropped
/// a cross, deferred an arrow onward, waiting for the user's ok a ring
/// around an open tick. The open and done boxes stay each
/// editor's own (Tauri's ring and ticked circle).
enum TaskGlyph {
    /// Draws `state`'s glyph in `frame`; false for the states it leaves to the editor.
    @discardableResult
    static func draw(_ state: NoteMarks.TaskState, in frame: CGRect, accent: CGColor, muted: CGColor, warning: CGColor, context: CGContext) -> Bool {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch state {
        case .progress:
            context.setStrokeColor(accent)
            context.setLineWidth(1.5)
            let ring = frame.insetBy(dx: 0.75, dy: 0.75)
            context.strokeEllipse(in: ring)
            context.setFillColor(accent)
            context.move(to: CGPoint(x: ring.midX, y: ring.minY))
            context.addArc(center: CGPoint(x: ring.midX, y: ring.midY), radius: ring.width / 2, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
            context.closePath()
            context.fillPath()
        case .cancelled:
            context.setStrokeColor(muted)
            context.setLineWidth(1.5)
            let x = frame.insetBy(dx: frame.width * 0.24, dy: frame.height * 0.24)
            context.move(to: CGPoint(x: x.minX, y: x.minY)); context.addLine(to: CGPoint(x: x.maxX, y: x.maxY))
            context.move(to: CGPoint(x: x.maxX, y: x.minY)); context.addLine(to: CGPoint(x: x.minX, y: x.maxY))
            context.strokePath()
        case .deferred:
            context.setStrokeColor(warning)
            context.setLineWidth(1.6)
            let a = frame.insetBy(dx: frame.width * 0.18, dy: frame.height * 0.24)
            context.move(to: CGPoint(x: a.minX, y: a.midY)); context.addLine(to: CGPoint(x: a.maxX, y: a.midY))
            context.move(to: CGPoint(x: a.maxX - a.height / 2, y: a.minY)); context.addLine(to: CGPoint(x: a.maxX, y: a.midY))
            context.addLine(to: CGPoint(x: a.maxX - a.height / 2, y: a.maxY))
            context.strokePath()
        case .waiting:
            context.setStrokeColor(accent)
            context.setLineWidth(1.5)
            context.strokeEllipse(in: frame.insetBy(dx: 0.75, dy: 0.75))
            let tick = frame.insetBy(dx: frame.width * 0.29, dy: frame.height * 0.33)
            context.move(to: CGPoint(x: tick.minX, y: tick.midY + tick.height * 0.06))
            context.addLine(to: CGPoint(x: tick.minX + tick.width * 0.38, y: tick.maxY))
            context.addLine(to: CGPoint(x: tick.maxX, y: tick.minY))
            context.strokePath()
        case .todo, .done:
            return false
        }
        return true
    }
}
