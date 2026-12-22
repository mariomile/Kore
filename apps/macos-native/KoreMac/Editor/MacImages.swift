import AppKit
import ImageIO

/// The pictures a line draws: a line of pictures stacked above its hidden
/// text (`stacked`), or the one picture a line of an X post's card is
/// (`inLine`, the line as tall as the picture).
final class MacImageEmbed: NSObject {
    struct Picture {
        let url: URL
        let size: CGSize
        /// The embed's characters, from the start of its line.
        let offset: Int
        let length: Int
        /// The name as written, to open it.
        let source: String
    }

    let pictures: [Picture]
    /// Above the line's text, one under the other; false: the line is the picture.
    let stacked: Bool
    let indent: CGFloat
    /// The room between two stacked pictures.
    static let gap: CGFloat = MacTokens.space2

    init(stacked pictures: [Picture], indent: CGFloat) {
        self.pictures = pictures; self.stacked = true; self.indent = indent
    }

    init(inLine picture: Picture) {
        pictures = [picture]; stacked = false; indent = 0
    }

    /// The stack's height, gaps included.
    var height: CGFloat {
        pictures.reduce(0) { $0 + $1.size.height } + CGFloat(max(0, pictures.count - 1)) * Self.gap
    }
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
    /// Main thread, object: the picture's file URL. Its thumbnail is made
    /// (or could not be): the lines showing it lay out and draw again.
    static let ready = Notification.Name("koreMacImageReady")

    private let lock = NSLock()
    private let sizes = NSCache<NSURL, NSValue>()
    private let thumbs = NSCache<NSURL, NSImage>()
    private var loading: [URL: NSHashTable<AnyObject>] = [:]
    private var unreadable: Set<URL> = []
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

    /// The file could not be read as a picture: it draws as a missing one.
    func isUnreadable(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return unreadable.contains(url)
    }

    /// The thumbnail when it is ready; asks for it otherwise. `waiter` is
    /// told when it is made; every editor also hears `ready`.
    func image(_ url: URL, for waiter: MacImageWaiter? = nil) -> NSImage? {
        lock.lock(); defer { lock.unlock() }
        if let thumb = thumbs.object(forKey: url as NSURL) { return thumb }
        if unreadable.contains(url) { return nil }
        if let waiting = loading[url] { if let waiter { waiting.add(waiter) }; return nil }
        let waiting = NSHashTable<AnyObject>.weakObjects()
        if let waiter { waiting.add(waiter) }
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
            if made == nil { self.unreadable.insert(url) }
            self.lock.unlock()
            DispatchQueue.main.async {
                if made != nil { waiting?.allObjects.forEach { ($0 as? MacImageWaiter)?.thumbnailReady() } }
                NotificationCenter.default.post(name: Self.ready, object: url)
            }
        }
        return nil
    }
}

/// A picture line, drawn as its pictures on rounded edges, one under the
/// other above the line's hidden text; the selected one wears the accent
/// ring (Tauri's selected image node). Inside an X post's card, the line
/// is the picture.
final class MacImageFragment: NSTextLayoutFragment {
    var embed: MacImageEmbed?
    weak var host: NSTextView?

    /// A picture on the note's first line keeps the room it is drawn in.
    override var topMargin: CGFloat { max(super.topMargin, openingRoom) }

    /// The card the picture sits in (an X post's), from the paragraph.
    private var block: MacBlock? {
        (textElement as? NSTextParagraph)?.attributedString.attribute(.macBlock, at: 0, effectiveRange: nil) as? MacBlock
    }

    /// Each picture's box, in the fragment's own space.
    var boxes: [CGRect] {
        guard let embed else { return [] }
        if !embed.stacked {
            var origin = CGPoint.zero
            if let block {
                origin.x += textLineFragments.first?.typographicBounds.minX ?? 0
                origin.y += (block.first ? MacBlock.outer + MacBlock.postPad : 0) - openingRoom
            }
            let column = max(1, textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width)
            let size = embed.pictures[0].size
            let scale = min(1, column / max(size.width, 1))
            return [CGRect(origin: origin, size: CGSize(width: size.width * scale, height: size.height * scale))]
        }
        // The stack ends where the line's text begins.
        var y = (textLineFragments.first?.typographicBounds.minY ?? embed.height) - embed.height
        return embed.pictures.map { picture in
            defer { y += picture.size.height + MacImageEmbed.gap }
            return CGRect(x: embed.indent, y: y, width: picture.size.width, height: picture.size.height)
        }
    }

    override var renderingSurfaceBounds: CGRect {
        let frame = layoutFragmentFrame
        let column = textLayoutManager?.textContainer?.size.width ?? frame.width
        let top = min(-openingRoom, boxes.first?.minY ?? 0) - 4
        return CGRect(x: block == nil ? -4 : -frame.minX, y: top, width: max(frame.width, column) + 8, height: frame.height - top + 4)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let embed else { return }
        if let block, !embed.stacked {
            let column = max(0, (textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width))
            let appearance = host?.effectiveAppearance ?? NSAppearance.currentDrawing()
            block.fill(fragment: self, at: point, column: column, in: context, appearance: appearance)
        }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        let selected = (host as? MacNoteTextView)?.selectedPicture
        let start = paragraphStart
        for (picture, local) in zip(embed.pictures, boxes) {
            let box = local.offsetBy(dx: point.x, dy: point.y)
            let path = NSBezierPath(roundedRect: box, xRadius: MacTokens.radiusMd, yRadius: MacTokens.radiusMd)
            if let image = MacImages.shared.image(picture.url) {
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                NSGraphicsContext.restoreGraphicsState()
            } else {
                // Loading: the picture's room in the surface tone; a file
                // that cannot be read says so instead of staying blank.
                MacTokens.ns(.surfaceHover).setFill()
                path.fill()
                if MacImages.shared.isUnreadable(picture.url) { drawMissing(picture.source, in: box) }
            }
            if let start, embed.stacked, selected == NSRange(location: start + picture.offset, length: picture.length) {
                let ring = NSBezierPath(roundedRect: box.insetBy(dx: -3, dy: -3), xRadius: MacTokens.radiusMd + 3, yRadius: MacTokens.radiusMd + 3)
                ring.lineWidth = 2
                MacTokens.ns(.accent).setStroke()
                ring.stroke()
            }
        }
    }

    /// The paragraph's offset in the note.
    var paragraphStart: Int? {
        guard let content = textLayoutManager?.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: rangeInElement.location)
    }

    private func drawMissing(_ source: String, in box: CGRect) {
        let name = ((source.removingPercentEncoding ?? source) as NSString).lastPathComponent
        let label = NSAttributedString(string: name, attributes: [.font: MacTokens.inter(MacTokens.textXs), .foregroundColor: MacTokens.ns(.textMuted)])
        let size = label.size()
        label.draw(at: CGPoint(x: box.midX - min(size.width, box.width - 16) / 2, y: box.midY - size.height / 2))
    }
}
