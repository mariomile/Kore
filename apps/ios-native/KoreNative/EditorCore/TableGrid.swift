#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The lines of a table in a note, row by row: an outline round at its
/// corners, a line under every row and one between the columns, so an empty
/// row or column shows too. Both editors draw them with this.
struct TableGrid {
    static let line: CGFloat = 1

    /// The row's part of the table.
    let slice: CGRect
    /// The columns' edges from the slice's left, its own two among them;
    /// empty: nothing between the columns.
    let columns: [CGFloat]
    let isFirst: Bool
    let isLast: Bool
    let radius: CGFloat

    /// The outline around this row and those out of its slice, which cuts
    /// them away: only the table's own corners are left round.
    static func outline(of slice: CGRect, isFirst: Bool, isLast: Bool, radius: CGFloat) -> CGRect {
        let past = radius + line
        return CGRect(x: slice.minX, y: slice.minY - (isFirst ? 0 : past), width: slice.width,
                      height: slice.height + (isFirst ? 0 : past) + (isLast ? 0 : past))
    }

    /// `band`: the header's ground, under the first row alone.
    func draw(ink: CGColor, band: CGColor?, in context: CGContext) {
        let width = Self.line
        let outline = Self.outline(of: slice, isFirst: isFirst, isLast: isLast, radius: radius)
        let round = { (inset: CGFloat) in
            CGPath(roundedRect: outline.insetBy(dx: inset, dy: inset), cornerWidth: radius - inset, cornerHeight: radius - inset, transform: nil)
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: slice)
        if isFirst, let band {
            context.setFillColor(band)
            context.addPath(round(0))
            context.fillPath()
        }
        context.setFillColor(ink)
        // Off the outline: two see-through lines would show where they meet.
        if !isLast {
            context.fill(CGRect(x: slice.minX + width, y: slice.maxY - width, width: slice.width - 2 * width, height: width))
        }
        let top = slice.minY + (isFirst ? width : 0)
        for edge in columns.dropFirst().dropLast() {
            context.fill(CGRect(x: slice.minX + edge - width / 2, y: top, width: width, height: slice.maxY - width - top))
        }
        context.setStrokeColor(ink)
        context.setLineWidth(width)
        context.addPath(round(width / 2))
        context.strokePath()
    }
}
