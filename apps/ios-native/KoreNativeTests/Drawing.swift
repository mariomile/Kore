import UIKit

/// The page as it is drawn, read pixel by pixel.
@MainActor
struct Drawing {
    private let image: UIImage

    init(_ view: UIView) {
        image = UIGraphicsImageRenderer(bounds: view.bounds).image { view.layer.render(in: $0.cgContext) }
    }

    func pixel(_ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        let drawn = image.cgImage!, scale = image.scale
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(drawn, in: CGRect(x: -x * scale, y: -(CGFloat(drawn.height) - y * scale - 1), width: CGFloat(drawn.width), height: CGFloat(drawn.height)))
        let read = context.data!.assumingMemoryBound(to: UInt8.self)
        return [read[0], read[1], read[2]]
    }

    /// Whether anything in `area` is drawn in another colour than its corner.
    func hasInk(in area: CGRect) -> Bool {
        let paper = pixel(area.minX, area.minY)
        return stride(from: area.minX, to: area.maxX, by: 1).contains { x in
            stride(from: area.minY, to: area.maxY, by: 1).contains { pixel(x, $0) != paper }
        }
    }

    /// The first and the last of `rows` with ink at `x`; the first of `rows` is paper.
    func span(at x: CGFloat, in rows: ClosedRange<CGFloat>) -> ClosedRange<CGFloat>? {
        let paper = pixel(x, rows.lowerBound)
        let inked = stride(from: rows.lowerBound, through: rows.upperBound, by: 0.5).filter { pixel(x, $0) != paper }
        return inked.first.map { $0...inked.last! }
    }
}
