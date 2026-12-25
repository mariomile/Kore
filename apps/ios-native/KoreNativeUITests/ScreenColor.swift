import XCTest

extension XCUIScreenshot {
    /// How much of the picture, 0 to 1, is this sRGB color, give or take what
    /// scaling and compression change.
    func share(of color: (red: Int, green: Int, blue: Int), within tolerance: Int = 10) -> Double {
        guard let picture = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return 0 }
        // A small copy: enough to tell a filled area from none.
        let width = 100, height = max(1, picture.height * width / max(1, picture.width))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        let wanted = [color.red, color.green, color.blue]
        let hits = stride(from: 0, to: bytes.count, by: 4).filter { at in (0..<3).allSatisfy { abs(Int(bytes[at + $0]) - wanted[$0]) <= tolerance } }
        return Double(hits.count) / Double(width * height)
    }
}
