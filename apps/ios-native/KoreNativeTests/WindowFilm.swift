import UIKit
import XCTest

/// What a window shows, frame by frame, as something on it moves.
@MainActor
enum WindowFilm {
    /// One frame of the window, a pixel a point.
    struct Frame {
        let width: Int
        let height: Int
        let light: [UInt8]

        /// The columns of `area` with dark ink in them, or its rows.
        func ink(in area: CGRect, rows: Bool = false) -> IndexSet {
            var found = IndexSet()
            for row in Int(area.minY)..<min(height, Int(area.maxY)) {
                for column in Int(area.minX)..<min(width, Int(area.maxX)) where light[row * width + column] < 170 { found.insert(rows ? row : column) }
            }
            return found
        }

        /// The darkest point of `area`: words that fade get lighter.
        func darkest(in area: CGRect) -> Int {
            (Int(area.minY)..<min(height, Int(area.maxY))).flatMap { row in
                (Int(area.minX)..<min(width, Int(area.maxX))).map { Int(light[row * width + $0]) }
            }.min() ?? 255
        }
    }

    /// What is on screen before `act`, then every frame until all is at rest.
    /// `each` runs after every one of them. With `KoreShotsDir` set, the
    /// pictures are kept there as `name`.
    static func shoot(_ window: UIWindow, _ name: String, _ act: () -> Void, each: () -> Void = {}) throws -> [Frame] {
        XCTAssertNotNil(window.windowScene, "\(name): a window with no scene draws nothing")
        var pictures = [picture(of: window)]
        act()
        let end = Date().addingTimeInterval(1)
        while Date() < end {
            EditorHarness.spin(0.008)
            pictures.append(picture(of: window))
            each()
        }
        if let dir = ProcessInfo.processInfo.environment["KoreShotsDir"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for (index, picture) in pictures.enumerated() where index < 12 || index == pictures.count - 1 {
                try? picture.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(String(format: "motion-%@-%02d.png", name, index)))
            }
        }
        XCTAssertGreaterThan(pictures.count, 8, "\(name): enough frames to see it move")
        return try pictures.map(frame)
    }

    private static func picture(of window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }

    private static func frame(_ image: UIImage) throws -> Frame {
        let drawn = try XCTUnwrap(image.cgImage)
        let context = try XCTUnwrap(CGContext(data: nil, width: drawn.width, height: drawn.height, bitsPerComponent: 8, bytesPerRow: drawn.width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(drawn, in: CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
        let light = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Frame(width: drawn.width, height: drawn.height, light: Array(UnsafeBufferPointer(start: light, count: drawn.width * drawn.height)))
    }
}
