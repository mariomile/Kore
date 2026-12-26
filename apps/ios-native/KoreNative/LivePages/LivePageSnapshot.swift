import CoreGraphics
import Foundation

/// A live page as it stood at one moment, out of the app: what was drawn, with
/// no script, no link and no way to its notes (`live-page-snapshot.js`).
struct LivePageSnapshot: Sendable {
    /// For any screen, in the colours of whoever reads it.
    let web: String
    /// For one long sheet: nothing in it scrolls.
    let sheet: String
    /// The view the page lay in.
    let size: CGSize
    /// The private notes there were (`LivePageDoor.privacy`).
    let privacy: String

    enum Failure: Error { case notStill, noPage, noPicture }

    init(_ made: Any?, privacy: String) throws {
        guard let made = made as? [String: Any], let web = made["web"] as? String, let sheet = made["sheet"] as? String,
              let width = made["width"] as? Double, let height = made["height"] as? Double, width > 0, height > 0 else { throw Failure.noPage }
        (self.web, self.sheet, size, self.privacy) = (web, sheet, CGSize(width: width, height: height), privacy)
    }

    func file(_ format: LivePageFormat) async throws -> Data {
        if format == .web { return Data(web.utf8) }
        let sheet = try await WebPagePicture.sheet(of: sheet, in: size)
        return try await Task.detached(priority: .userInitiated) { try format == .pdf ? Self.paper(sheet) : Self.picture(sheet) }.value
    }

    // MARK: On paper

    /// The longest side a PDF may have, in points; past it some readers show
    /// nothing.
    private static let longestSide: CGFloat = 14_400
    /// Dots for a point, as on the sharpest of these screens, and no more
    /// dots in all than this: some 160 MB while it is drawn.
    private static let sharpness: CGFloat = 3, mostDots: CGFloat = 40_000_000

    private static func onlyPage(of pdf: Data) throws -> (CGPDFPage, CGRect) {
        guard let page = CGDataProvider(data: pdf as CFData).flatMap(CGPDFDocument.init)?.page(at: 1) else { throw Failure.noPicture }
        return (page, page.getBoxRect(.mediaBox))
    }

    /// The sheet as it is, or drawn smaller where it is longer than a PDF may be.
    static func paper(_ pdf: Data) throws -> Data {
        let (page, box) = try onlyPage(of: pdf)
        let scale = longestSide / max(box.width, box.height)
        guard scale < 1 else { return pdf }
        var paper = CGRect(x: 0, y: 0, width: box.width * scale, height: box.height * scale)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &paper, nil) else { throw Failure.noPicture }
        context.beginPDFPage(nil)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// The sheet as a PNG.
    static func picture(_ pdf: Data) throws -> Data {
        let (page, box) = try onlyPage(of: pdf)
        let scale = min(sharpness, (mostDots / (box.width * box.height)).squareRoot())
        let width = Int((box.width * scale).rounded()), height = Int((box.height * scale).rounded())
        guard width > 0, height > 0, let colors = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colors,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.noPicture }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.scaleBy(x: CGFloat(width) / box.width, y: CGFloat(height) / box.height)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
        guard let data = context.makeImage().flatMap(LivePagePicture.data) else { throw Failure.noPicture }
        return data
    }
}
