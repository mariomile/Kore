import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Kore_Native

/// What a file's card shows, and the shape it takes before it is drawn.
final class CardFilesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("card-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func file(_ name: String) throws -> CardFile { try XCTUnwrap(CardFile(at: root.appendingPathComponent(name))) }

    private func picture(_ name: String, _ width: Int, _ height: Int, turned: Bool = false) throws -> CardFile {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let out = try XCTUnwrap(CGImageDestinationCreateWithURL(root.appendingPathComponent(name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: turned ? 6 : 1] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        return try file(name)
    }

    /// A page with its top half blue.
    private func pdf(_ name: String, _ width: CGFloat, _ height: CGFloat, password: String? = nil) throws -> CardFile {
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        let locks = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary }
        let context = try XCTUnwrap(CGContext(root.appendingPathComponent(name) as CFURL, mediaBox: &box, locks))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        context.endPDFPage()
        context.closePDF()
        return try file(name)
    }

    func testPicturesTakeTheirOwnShapeAndSmallOnesStaySmall() throws {
        XCTAssertEqual(CardLook.read(try picture("wide.jpg", 800, 400)), .picture(ratio: 2))
        XCTAssertEqual(CardLook.read(try picture("turned.jpg", 800, 400, turned: true)), .picture(ratio: 0.5))
        XCTAssertEqual(CardLook.read(try picture("avatar.jpg", 80, 80)), .icon(CGSize(width: 40, height: 40)))
    }

    func testAFileWithNothingToDrawSaysWhy() throws {
        XCTAssertEqual(CardLook.read(try pdf("locked.pdf", 200, 300, password: "harbor")), .plain(.locked))
        try Data("%PDF-1.4 nothing".utf8).write(to: root.appendingPathComponent("damaged.pdf"))
        XCTAssertEqual(CardLook.read(try file("damaged.pdf")), .plain(.unreadable))
        try Data([1]).write(to: root.appendingPathComponent("parts.zip"))
        XCTAssertEqual(CardLook.read(try file("parts.zip")), .plain(.noPreview))
    }

    func testAPDFDrawsItsFirstPageUpright() async throws {
        let page = try pdf("page.pdf", 200, 300)
        guard case .page(let ratio) = CardLook.read(page) else { return XCTFail("a PDF is a page") }
        XCTAssertEqual(ratio, 200.0 / 300, accuracy: 0.001)
        let drawn = await CardPictures.shared.picture(page)
        let image = try XCTUnwrap(drawn)
        XCTAssertEqual(image.width, CardPictures.side)
        XCTAssertEqual(ink(image, 0.5, 0.25), [0, 0, 255], "the top of the page is on top")
        XCTAssertEqual(ink(image, 0.5, 0.75), [255, 255, 255], "the paper is white")
        XCTAssertNotNil(CardPictures.shared.cached(page))
    }

    func testAWebPageDrawsItsTop() async throws {
        let page = "<!doctype html><body style='margin:0;background:#f00'><div style='height:200px;background:#00f'>"
        // Says why when it cannot; the card only shows that it could not.
        _ = try await WebPagePicture.pdf(of: page)
        try Data(page.utf8).write(to: root.appendingPathComponent("page.html"))
        let drawn = await CardPictures.shared.picture(try file("page.html"))
        let image = try XCTUnwrap(drawn)
        let top = ink(image, 0.5, 0.1)
        XCTAssertGreaterThan(top[2], 200, "the top of the page is on top: \(top)")
        XCTAssertLessThan(top[0], 60, "\(top)")
    }

    func testACSVFileShowsItsFirstRows() throws {
        try Data("Item;Note;Cost;Paid\r\nBoards;\"One; \"\"two\"\"\";1200;yes\r\nLights;;340\r\n".utf8).write(to: root.appendingPathComponent("costs.csv"))
        XCTAssertEqual(CardLook.read(try file("costs.csv")), .table)
        XCTAssertEqual(CardTable.delimited(at: root.appendingPathComponent("costs.csv")),
                       CardTable(columns: ["Item", "Note", "Cost"], rows: [["Boards", "One; \"two\"", "1200"], ["Lights", "", "340"]]))
    }

    /// The colour at a point, measured from the picture's top left.
    private func ink(_ image: CGImage, _ x: CGFloat, _ y: CGFloat) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let width = CGFloat(image.width), height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height))
        return Array(pixel[0..<3])
    }

    func testNotesAndFilesMakeOneStreamInOrder() {
        func note(_ title: String, _ time: TimeInterval) -> NoteSummary {
            NoteSummary(path: title + ".md", title: title, preview: "", modified: Date(timeIntervalSince1970: time), folder: "")
        }
        func pdf(_ title: String, _ time: TimeInterval) -> VaultFile {
            VaultFile(path: title + ".pdf", modified: Date(timeIntervalSince1970: time), bytes: 1)
        }
        XCTAssertEqual(CardItem.merged([note("c", 9), note("a", 2)], [pdf("b", 5), pdf("d", 1)], by: .newest).map(\.id), ["c.md", "b.pdf", "a.md", "d.pdf"])
        XCTAssertEqual(CardItem.merged([note("a", 2), note("c", 9)], [pdf("b", 5)], by: .title).map(\.id), ["a.md", "b.pdf", "c.md"])
    }

    func testATrashedFileKeepsItsKind() throws {
        try Data([1]).write(to: root.appendingPathComponent("Report.pdf"))
        XCTAssertEqual(try Vault(root: root).trash("Report.pdf"), ".trash/Report.pdf")
    }
}
