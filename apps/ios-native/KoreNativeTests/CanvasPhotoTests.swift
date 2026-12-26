import XCTest
@testable import Kore_Native

@MainActor
final class CanvasPhotoTests: XCTestCase {
    private func photo(_ width: Int, _ height: Int) throws -> URL {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).jpegData(withCompressionQuality: 0.5) {
            UIColor.gray.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A photo has the pixels its card shows, whatever its shape, and no more.
    func testAPhotoIsReadForItsCard() throws {
        let wide = try XCTUnwrap(EditorImages.decode(photo(4000, 3000), fitting: CGSize(width: 1200, height: 1200)))
        XCTAssertEqual(wide.size, CGSize(width: 1200, height: 900))
        let tall = try XCTUnwrap(EditorImages.decode(photo(1000, 6000), fitting: CGSize(width: 1200, height: 1200)))
        XCTAssertEqual(tall.size, CGSize(width: 200, height: 1200))
        let small = try XCTUnwrap(EditorImages.decode(photo(300, 200), fitting: CGSize(width: 1200, height: 1200)))
        XCTAssertEqual(small.size, CGSize(width: 300, height: 200))
    }

    /// Zoomed in, only the cards in sight are read sharper.
    func testOnlyTheCardsInSightAreReadSharper() {
        let sight = CanvasSight(), near = CGRect(x: 0, y: 0, width: 400, height: 300), far = near.offsetBy(dx: 2000, dy: 0)
        sight.rest(on: CGRect(x: 0, y: 0, width: 393, height: 852), zoom: 1)
        XCTAssertEqual(sight.nearness(of: near), 1)
        sight.rest(on: CGRect(x: 100, y: 0, width: 160, height: 340), zoom: 2.4)
        XCTAssertEqual(sight.nearness(of: near), 3)
        XCTAssertEqual(sight.nearness(of: far), 1)
    }
}
