import XCTest

/// The icon as macOS draws it for the Dock and Finder. A format the system does
/// not take is shrunk onto a light grey tile, which no file on disk shows.
@MainActor
final class AppIconTests: XCTestCase {
    func testTheIconFillsItsTile() throws {
        let side = 256
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
            .draw(in: NSRect(x: 0, y: 0, width: side, height: side))

        // Just inside each side of the tile, which starts a tenth of the way in.
        let near = side * 14 / 100, middle = side / 2
        for (column, row) in [(near, middle), (side - near, middle), (middle, near), (middle, side - near)] {
            let color = try XCTUnwrap(bitmap.colorAt(x: column, y: row))
            XCTAssertGreaterThan(color.alphaComponent, 0.95, "the tile reaches \(column), \(row)")
            XCTAssertLessThan(color.brightnessComponent, 0.3, "black, not the system's grey, at \(column), \(row)")
        }
    }
}
