import UIKit
import XCTest
@testable import Kore_Native

/// ChatImage scales a photo to a 1568 px long edge and sends it as JPEG,
/// from raw data (Chat/, shared with the Mac) or a UIImage (UI/).
final class ChatImageTests: XCTestCase {
    private func png(_ width: CGFloat, _ height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func pixels(_ jpeg: Data) -> CGSize? {
        UIImage(data: jpeg).map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) }
    }

    func testDataIsScaledToTheLongEdge() throws {
        let image = try XCTUnwrap(ChatImage(data: try XCTUnwrap(png(3000, 1500).pngData())))
        XCTAssertEqual(pixels(image.jpeg), CGSize(width: 1568, height: 784))
        XCTAssertEqual(image.jpeg.prefix(2), Data([0xFF, 0xD8]), "sent as JPEG")
    }

    func testSmallDataKeepsItsSize() throws {
        let image = try XCTUnwrap(ChatImage(data: try XCTUnwrap(png(400, 300).pngData())))
        XCTAssertEqual(pixels(image.jpeg), CGSize(width: 400, height: 300))
    }

    func testUIImageMatchesTheDataPath() throws {
        let image = try XCTUnwrap(ChatImage(png(1500, 3000)))
        XCTAssertEqual(pixels(image.jpeg), CGSize(width: 784, height: 1568))
    }

    func testNotAnImage() {
        XCTAssertNil(ChatImage(data: Data("hello".utf8)))
    }
}
