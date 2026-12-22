import CoreGraphics
import Foundation
import ImageIO
import QuickLookThumbnailing

/// The pictures on cards: a photo scaled down, a PDF's first page, what Quick
/// Look draws of a video or a document, the top of a web page. Three are drawn at a time,
/// off the main thread; a card scrolled away before its turn is dropped; the
/// newest stay in memory up to a limit.
final class CardPictures: @unchecked Sendable {
    static let shared = CardPictures()

    /// The longest side of a drawn picture: a card's width at 2x, with room for a tall one.
    static let side = 768
    private static let quickLookLimit: TimeInterval = 10
    /// A web page over this many bytes is not drawn.
    private static let webPageLimit = 8 << 20

    private let cache = NSCache<NSString, CGImage>()
    private let queue = OperationQueue()
    /// Quick Look can sit on a file for seconds: it never holds up a photo or a PDF.
    private let quickLookQueue = OperationQueue()

    init() {
        #if os(iOS)
        cache.totalCostLimit = 48 << 20
        #else
        cache.totalCostLimit = 128 << 20
        #endif
        for lanes in [queue, quickLookQueue] {
            lanes.maxConcurrentOperationCount = 3
            lanes.qualityOfService = .userInitiated
        }
    }

    private func key(_ file: CardFile) -> NSString {
        "\(file.modified.timeIntervalSinceReferenceDate):\(file.bytes):\(file.url.path)" as NSString
    }

    /// The file's picture when it is still in memory.
    func cached(_ file: CardFile) -> CGImage? { cache.object(forKey: key(file)) }

    /// The file's picture; nil when there is none, or when the task was cancelled.
    func picture(_ file: CardFile) async -> CGImage? {
        if let hit = cached(file) { return hit }
        var image = await drawn(file)
        if image == nil, file.kind == .web, !Task.isCancelled { image = await Self.webPage(file) }
        if let image { cache.setObject(image, forKey: key(file), cost: image.bytesPerRow * image.height) }
        return image
    }

    private func drawn(_ file: CardFile) async -> CGImage? {
        let drawing = Drawing(file)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Runs for a cancelled drawing too, so the wait always ends.
                drawing.completionBlock = { [unowned drawing] in continuation.resume(returning: drawing.image) }
                (Self.usesQuickLook(file) ? quickLookQueue : queue).addOperation(drawing)
            }
        } onCancel: {
            drawing.cancel()
        }
    }

    private final class Drawing: Operation, @unchecked Sendable {
        let file: CardFile
        private(set) var image: CGImage?
        /// Ends a wait for Quick Look: its answer, or the card's leaving.
        private let stop = DispatchSemaphore(value: 0)

        init(_ file: CardFile) { self.file = file }

        override func main() {
            guard !isCancelled else { return }
            image = CardPictures.draw(file, stop: stop)
        }

        override func cancel() {
            super.cancel()
            stop.signal()
        }
    }

    // MARK: Drawing

    private static func usesQuickLook(_ file: CardFile) -> Bool {
        switch file.kind {
        case .pdf: false
        case .image: file.url.pathExtension.lowercased() == "svg"
        default: true
        }
    }

    private static func draw(_ file: CardFile, stop: DispatchSemaphore) -> CGImage? {
        guard file.isOnDisk else { return nil }
        if usesQuickLook(file) { return quickLook(file.url, stop: stop) }
        return file.kind == .pdf ? CGPDFDocument(file.url as CFURL).flatMap(pdf) : photo(file.url)
    }

    private static func photo(_ url: URL) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }

    /// The first page on white paper, as wide as the card.
    private static func pdf(_ document: CGPDFDocument) -> CGImage? {
        guard document.isUnlocked || document.unlockWithPassword(""),
              let page = document.page(at: 1), let size = page.shownSize else { return nil }
        // A page far taller than it is wide (a receipt, a long print) keeps its width.
        let scale = CGFloat(side) / size.width
        let canvas = CGSize(width: CGFloat(side), height: min(size.height * scale, CGFloat(side) * 1.5).rounded())
        guard let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: canvas))
        context.interpolationQuality = .high
        // The page's top stays when its bottom does not fit. The page is scaled
        // here, not by `getDrawingTransform`, which only ever shrinks.
        context.translateBy(x: 0, y: canvas.height - size.height * scale)
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.clip(to: page.getBoxRect(.cropBox))
        context.drawPDFPage(page)
        return context.makeImage()
    }

    /// The top of a page Quick Look has no picture of.
    private static func webPage(_ file: CardFile) async -> CGImage? {
        guard file.isOnDisk, file.bytes <= webPageLimit else { return nil }
        let html = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: file.url)).flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) }
        }.value
        guard let html, let page = await WebPagePicture.pdf(of: html) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            CGDataProvider(data: page as CFData).flatMap { CGPDFDocument($0) }.flatMap(pdf)
        }.value
    }

    /// Quick Look's own thumbnail, waited for on its lane until it answers,
    /// `stop` is signalled or time is up.
    private static func quickLook(_ url: URL, stop: DispatchSemaphore) -> CGImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side / 2, height: side / 2), scale: 2, representationTypes: .thumbnail)
        let answer = Answer()
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
            answer.image = thumbnail?.cgImage
            stop.signal()
        }
        if stop.wait(timeout: .now() + quickLookLimit) == .timedOut || answer.image == nil { QLThumbnailGenerator.shared.cancel(request) }
        return answer.image
    }

    /// Quick Look answers on its own thread, maybe after the wait ended.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: CGImage?
        var image: CGImage? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }
}
