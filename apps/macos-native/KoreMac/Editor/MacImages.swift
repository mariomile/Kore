import AppKit
import ImageIO

/// An image embed on a line of its own: the file and the size it is drawn at.
final class MacImageEmbed: NSObject {
    let url: URL
    let size: CGSize
    init(url: URL, size: CGSize) { self.url = url; self.size = size }
}

/// A fragment that draws a vault image: told when its thumbnail is made.
protocol MacImageWaiter: AnyObject {
    @MainActor func thumbnailReady()
}

/// The vault's images as the editor draws them (Tauri's image node): the
/// size read from the file's header at once, a screen-sized thumbnail made
/// off the main thread, and a redraw of the fragments waiting for it.
final class MacImages: @unchecked Sendable {
    static let shared = MacImages()
    /// The tallest an embed is drawn (Tauri caps an image at the viewport).
    static let maxHeight: CGFloat = 560

    private let lock = NSLock()
    private let sizes = NSCache<NSURL, NSValue>()
    private let thumbs = NSCache<NSURL, NSImage>()
    private var loading: [URL: NSHashTable<AnyObject>] = [:]
    private let queue = DispatchQueue(label: "app.kore.mac.images", qos: .userInitiated)

    private init() {
        sizes.countLimit = 4096
        thumbs.totalCostLimit = 64 * 1024 * 1024
    }

    static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "avif"]

    /// The file's own size in points (pixels, turned upright), nil when it is not an image.
    func size(_ url: URL) -> CGSize? {
        if let known = sizes.object(forKey: url as NSURL) { return known.sizeValue }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat, let h = props[kCGImagePropertyPixelHeight] as? CGFloat,
              w > 0, h > 0 else { return nil }
        let turned = ((props[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
        let size = turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        sizes.setObject(NSValue(size: size), forKey: url as NSURL)
        return size
    }

    /// The size an embed takes in a column: its own width (or the one the
    /// embed asks for), never wider than the column, never taller than the cap.
    static func fitted(_ natural: CGSize, width wanted: CGFloat?, column: CGFloat) -> CGSize {
        var width = min(wanted ?? natural.width, column)
        var height = width * natural.height / natural.width
        if height > maxHeight { height = maxHeight; width = height * natural.width / natural.height }
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// The thumbnail when it is ready; asks for it otherwise.
    func image(_ url: URL, for fragment: MacImageWaiter) -> NSImage? {
        lock.lock(); defer { lock.unlock() }
        if let thumb = thumbs.object(forKey: url as NSURL) { return thumb }
        if let waiting = loading[url] { waiting.add(fragment); return nil }
        let waiting = NSHashTable<AnyObject>.weakObjects()
        waiting.add(fragment)
        loading[url] = waiting
        queue.async { [weak self] in
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 2 * Int(MacTokens.readingWidth)]
            let made = CGImageSourceCreateWithURL(url as CFURL, nil)
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
            guard let self else { return }
            if let made {
                self.thumbs.setObject(NSImage(cgImage: made, size: .zero), forKey: url as NSURL, cost: made.bytesPerRow * made.height)
            }
            self.lock.lock()
            let waiting = self.loading.removeValue(forKey: url)
            self.lock.unlock()
            if made != nil {
                DispatchQueue.main.async { waiting?.allObjects.forEach { ($0 as? MacImageWaiter)?.thumbnailReady() } }
            }
        }
        return nil
    }

    // MARK: Embeds

    private static let markdown = try! NSRegularExpression(pattern: #"^\s*!\[([^\]]*)\]\(<?([^)>\s]+)>?(?:\s+"[^"]*")?\)\s*$"#)
    private static let wiki = try! NSRegularExpression(pattern: #"^\s*!\[\[([^\]|#]+)(?:#[^\]|]*)?(?:\|(\d+)(?:x\d+)?)?\]\]\s*$"#)

    /// The image a line is nothing but, and the width it asks for.
    static func embed(_ raw: String) -> (source: String, width: CGFloat?)? {
        let ns = raw as NSString
        let all = NSRange(location: 0, length: ns.length)
        if let m = wiki.firstMatch(in: raw, range: all) {
            let source = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let width = m.range(at: 2).location != NSNotFound ? Double(ns.substring(with: m.range(at: 2))).map { CGFloat($0) } : nil
            return isImage(source) ? (source, width) : nil
        }
        if let m = markdown.firstMatch(in: raw, range: all) {
            let source = ns.substring(with: m.range(at: 2))
            // `![300](a.png)`: Obsidian's width in the alt text.
            let width = Double(ns.substring(with: m.range(at: 1)).split(separator: "|").last.map(String.init) ?? "").map { CGFloat($0) }
            return isImage(source) ? (source, width) : nil
        }
        return nil
    }

    private static func isImage(_ source: String) -> Bool {
        let path = (source.removingPercentEncoding ?? source).components(separatedBy: "?")[0]
        return extensions.contains((path as NSString).pathExtension.lowercased())
    }
}

/// An image embed's line, drawn as the picture on a rounded edge.
final class MacImageFragment: NSTextLayoutFragment, MacImageWaiter {
    var embed: MacImageEmbed?
    weak var host: NSTextView?

    @MainActor func thumbnailReady() {
        guard let host, let manager = textLayoutManager,
              manager.textLayoutFragment(for: rangeInElement.location) === self else { return }
        let rect = layoutFragmentFrame.offsetBy(dx: host.textContainerOrigin.x, dy: host.textContainerOrigin.y)
        manager.invalidateLayout(for: rangeInElement)
        host.setNeedsDisplay(rect)
    }

    /// The card the picture sits in (an X post's), from the paragraph.
    private var block: MacBlock? {
        (textElement as? NSTextParagraph)?.attributedString.attribute(.macBlock, at: 0, effectiveRange: nil) as? MacBlock
    }

    override var renderingSurfaceBounds: CGRect {
        let frame = layoutFragmentFrame
        let column = textLayoutManager?.textContainer?.size.width ?? frame.width
        return CGRect(x: block == nil ? 0 : -frame.minX, y: 0, width: max(frame.width, column), height: frame.height)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let embed else { return }
        let column = max(0, (textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width))
        var origin = point
        if let block {
            let appearance = host?.effectiveAppearance ?? NSAppearance.currentDrawing()
            block.fill(fragment: self, at: point, column: column, in: context, appearance: appearance)
            // Inside the card: where its words start, under its top padding.
            origin.x += textLineFragments.first?.typographicBounds.minX ?? 0
            origin.y += block.first ? MacBlock.outer + MacBlock.postPad : 0
        }
        let scale = column > 0 ? min(1, column / embed.size.width) : 1
        let size = CGSize(width: embed.size.width * scale, height: embed.size.height * scale)
        let box = CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        let path = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
        guard let image = MacImages.shared.image(embed.url, for: self) else {
            MacTokens.ns(.surfaceApp).setFill()
            path.fill()
            return
        }
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()
    }
}
