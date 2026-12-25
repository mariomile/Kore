import AppKit

/// A Preview line (`![](https://x.com/…/status/…)` or a YouTube video, with
/// Tauri's snapshot comment) drawn as the real thing, as Meowdown's embeds
/// draw in Tauri (post-embeds.css): an X post's author, date, words,
/// photos and quoted post on a hairline card, or the video's poster with its
/// title over the top and YouTube's play button. Laid out once per width.
final class MacPostEmbed: NSObject {
    enum Content { case post(PostSnapshot), video(VideoSnapshot) }

    let url: String
    let content: Content
    /// Where the card starts: the list's indent the line sits under.
    let indent: CGFloat
    let size: CGSize
    /// Where its pictures come from: a private note's never leave the device.
    let images: MacWebImages

    /// Tauri's cards take the text column, up to 40rem.
    static let maxWidth: CGFloat = 640
    private static let pad: CGFloat = 16
    private static let face: CGFloat = 40
    private static let quoteFace: CGFloat = 22
    private static let mediaHeight: CGFloat = 320
    private static let quoteMediaHeight: CGFloat = 160

    init(url: String, content: Content, column: CGFloat, indent: CGFloat, remote: Bool) {
        self.url = url
        self.content = content
        self.indent = indent
        images = remote ? .shared : .offline
        let width = max(0, min(Self.maxWidth, column - indent))
        switch content {
        case .video:
            size = CGSize(width: width, height: (width * 9 / 16).rounded())
        case let .post(post):
            size = CGSize(width: width, height: ceil(Self.pad * 2 + 2 + Self.postHeight(post, width - Self.pad * 2 - 2, quoted: false)))
        }
    }

    /// The Preview a line is, or nil when it is not one (or there is
    /// nothing to show yet: the fetch is on its way).
    static func make(_ raw: String, column: CGFloat, indent: CGFloat, remote: Bool) -> MacPostEmbed? {
        guard let found = LinkLooks.preview(raw) else { return nil }
        if let video = VideoSnapshot.of(line: raw, url: found.url, remote: remote) {
            return MacPostEmbed(url: found.url, content: .video(video), column: column, indent: indent, remote: remote)
        }
        guard let post = PostSnapshot.of(line: raw, url: found.url, remote: remote) else { return nil }
        return MacPostEmbed(url: found.url, content: .post(post), column: column, indent: indent, remote: remote)
    }

    /// Every picture the card shows, to redraw it when one arrives.
    var pictures: [String] {
        switch content {
        case let .video(video): [video.poster]
        case let .post(post): [post, post.quote].compactMap { $0 }.flatMap { [$0.avatar].compactMap { $0 } + $0.media.map(\.url) }
        }
    }

    // MARK: Type

    private static var bodySize: CGFloat { MacMarkdownStyler.bodySize }

    private static func words(_ post: PostSnapshot, quoted: Bool) -> NSAttributedString {
        let size = quoted ? (bodySize * 0.9375).rounded() : bodySize
        let p = NSMutableParagraphStyle()
        p.minimumLineHeight = (size * 1.5).rounded(); p.maximumLineHeight = p.minimumLineHeight
        return NSAttributedString(string: post.text, attributes: [.font: MacAppearance.noteFont(size), .foregroundColor: MacTokens.ns(.text), .paragraphStyle: p])
    }

    private static func measure(_ s: NSAttributedString, _ width: CGFloat) -> CGFloat {
        guard s.length > 0, width > 0 else { return 0 }
        return ceil(s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    /// The header row: the face, the name over the handle, the date.
    private static func headerHeight(quoted: Bool) -> CGFloat {
        quoted ? max(quoteFace, (bodySize * 1.3).rounded()) : face
    }

    private static func mediaRect(_ media: [PostSnapshot.Media], _ width: CGFloat, quoted: Bool) -> CGSize {
        guard let first = media.first else { return .zero }
        let height = quoted ? quoteMediaHeight : mediaHeight
        if media.count == 1 {
            // One photo keeps its own ratio at a readable height, never wider than the card.
            let w = min(width, height * first.ratio)
            return CGSize(width: w.rounded(), height: (w / first.ratio).rounded())
        }
        return CGSize(width: min(width, height * 2), height: height)
    }

    private static func postHeight(_ post: PostSnapshot, _ width: CGFloat, quoted: Bool) -> CGFloat {
        var h = headerHeight(quoted: quoted)
        if post.replyTo != nil, !quoted { h += 10 + (bodySize * 0.875 * 1.45).rounded() }
        let text = words(post, quoted: quoted)
        if text.length > 0 { h += (quoted ? 6 : 12) + measure(text, width) }
        if !post.media.isEmpty { h += 12 + mediaRect(post.media, width, quoted: quoted).height }
        if let quote = post.quote, !quoted { h += 12 + 12 * 2 + 2 + postHeight(quote, width - 24 - 2, quoted: true) }
        return h
    }

    // MARK: Drawing

    /// Draws the card with its top-left at `origin` (a flipped context).
    func draw(at origin: CGPoint, images: MacWebImages) {
        let box = CGRect(x: origin.x + indent, y: origin.y, width: size.width, height: size.height)
        switch content {
        case let .video(video): drawVideo(video, in: box, images: images)
        case let .post(post):
            let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
            path.lineWidth = 1
            Self.hairline.setStroke()
            path.stroke()
            Self.drawPost(post, in: box.insetBy(dx: Self.pad + 1, dy: Self.pad + 1), quoted: false, images: images)
        }
    }

    /// Meowdown's hairline: the text colour at 14%.
    private static var hairline: NSColor { MacTokens.ns(.text).withAlphaComponent(0.14) }
    private static var muted: NSColor { MacTokens.ns(.text).withAlphaComponent(0.55) }

    static func picture(_ source: String?, in frame: CGRect, radius: CGFloat, images: MacWebImages) {
        let path = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
        MacTokens.ns(.text).withAlphaComponent(0.05).setFill()
        path.fill()
        guard let source, let image = images.image(source) else { return }
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        let scale = max(frame.width / max(image.size.width, 1), frame.height / max(image.size.height, 1))
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2, width: drawn.width, height: drawn.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// An author with no picture (or one still loading): a person's glyph
    /// on the surface tone, never an empty circle that reads as broken.
    private static func noFace(in frame: CGRect) {
        MacTokens.ns(.surfaceActive).setFill()
        NSBezierPath(ovalIn: frame).fill()
        let side = (frame.width * 0.55).rounded()
        guard let glyph = NSImage(named: KoreIcon.asset("User", size: 16)) else { return }
        let ink = MacTokens.ns(.textMuted)
        let tinted = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            glyph.draw(in: rect)
            ink.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private static func line(_ text: String, _ font: NSFont, _ color: NSColor, in rect: CGRect) {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    }

    private static func drawPost(_ post: PostSnapshot, in inner: CGRect, quoted: Bool, images: MacWebImages) {
        let size = bodySize
        let face = quoted ? quoteFace : Self.face
        let header = headerHeight(quoted: quoted)
        let faceRect = CGRect(x: inner.minX, y: inner.minY + (header - face) / 2, width: face, height: face)
        if let avatar = post.avatar, images.image(avatar) != nil {
            picture(avatar, in: faceRect, radius: face / 2, images: images)
        } else {
            noFace(in: faceRect)
        }
        // The date sits top right, the name and handle take what is left.
        let dateFont = MacAppearance.noteFont((size * 0.8125).rounded())
        var right = inner.maxX
        if let created = post.created {
            let date = PostSnapshot.dateLabel(created)
            let w = ceil((date as NSString).size(withAttributes: [.font: dateFont]).width)
            line(date, dateFont, muted, in: CGRect(x: inner.maxX - w, y: inner.minY + (quoted ? (header - size * 1.3) / 2 : 0) + 2, width: w, height: size * 1.3))
            right -= w + 4
        }
        let x = faceRect.maxX + 10
        let nameFont = MacAppearance.noteFont(quoted ? (size * 0.9375).rounded() : size, .semibold)
        let handleFont = MacAppearance.noteFont((size * 0.9375).rounded())
        let room = max(0, right - x)
        if quoted {
            // One line: the name, then the handle beside it.
            let y = inner.minY + (header - size * 1.3) / 2
            let nameWidth = min(room, ceil((post.name as NSString).size(withAttributes: [.font: nameFont]).width))
            line(post.name, nameFont, MacTokens.ns(.text), in: CGRect(x: x, y: y, width: nameWidth, height: size * 1.3))
            if let handle = post.handle {
                line("@" + handle, handleFont, muted, in: CGRect(x: x + nameWidth + 4, y: y, width: max(0, room - nameWidth - 4), height: size * 1.3))
            }
        } else {
            let rows = (size * 1.3).rounded()
            let top = inner.minY + (header - rows * (post.handle == nil ? 1 : 2)) / 2
            line(post.name, nameFont, MacTokens.ns(.text), in: CGRect(x: x, y: top, width: room, height: rows))
            if let handle = post.handle { line("@" + handle, handleFont, muted, in: CGRect(x: x, y: top + rows, width: room, height: rows)) }
        }
        var y = inner.minY + header
        if let reply = post.replyTo, !quoted {
            y += 10
            let h = (size * 0.875 * 1.45).rounded()
            line("Replying to @" + reply, MacAppearance.noteFont((size * 0.875).rounded()), muted, in: CGRect(x: inner.minX, y: y, width: inner.width, height: h))
            y += h
        }
        let text = words(post, quoted: quoted)
        if text.length > 0 {
            y += quoted ? 6 : 12
            let h = measure(text, inner.width)
            text.draw(with: CGRect(x: inner.minX, y: y, width: inner.width, height: h), options: [.usesLineFragmentOrigin, .usesFontLeading])
            y += h
        }
        if !post.media.isEmpty {
            y += 12
            let area = mediaRect(post.media, inner.width, quoted: quoted)
            let frame = CGRect(x: inner.minX, y: y, width: area.width, height: area.height)
            // The grid is one rounded block, a single photo its own.
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: frame, xRadius: 8, yRadius: 8).addClip()
            for (media, rect) in zip(post.media, tiles(post.media.count, in: frame)) {
                picture(media.url, in: rect, radius: 0, images: images)
                if media.video { play(in: rect) }
            }
            NSGraphicsContext.restoreGraphicsState()
            y = frame.maxY
        }
        if let quote = post.quote, !quoted {
            y += 12
            let h = 12 * 2 + 2 + postHeight(quote, inner.width - 24 - 2, quoted: true)
            let frame = CGRect(x: inner.minX, y: y, width: inner.width, height: h)
            let path = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            path.lineWidth = 1
            hairline.setStroke()
            path.stroke()
            drawPost(quote, in: frame.insetBy(dx: 13, dy: 13), quoted: true, images: images)
        }
    }

    /// Meowdown's photo grid: two columns, a third photo's first tile two rows tall.
    private static func tiles(_ count: Int, in frame: CGRect) -> [CGRect] {
        let gap: CGFloat = 2
        let half = (frame.width - gap) / 2, halfH = (frame.height - gap) / 2
        let left = CGRect(x: frame.minX, y: frame.minY, width: half, height: frame.height)
        let rightX = frame.minX + half + gap
        switch count {
        case 1: return [frame]
        case 2: return [left, CGRect(x: rightX, y: frame.minY, width: half, height: frame.height)]
        case 3: return [left, CGRect(x: rightX, y: frame.minY, width: half, height: halfH), CGRect(x: rightX, y: frame.minY + halfH + gap, width: half, height: halfH)]
        default:
            return (0..<4).map { i in
                CGRect(x: i % 2 == 0 ? frame.minX : rightX, y: frame.minY + CGFloat(i / 2) * (halfH + gap), width: half, height: halfH)
            }
        }
    }

    private static func play(in rect: CGRect) {
        let d: CGFloat = 36
        let disc = CGRect(x: rect.midX - d / 2, y: rect.midY - d / 2, width: d, height: d)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(ovalIn: disc).fill()
        let t = NSBezierPath()
        t.move(to: CGPoint(x: disc.midX - 4, y: disc.midY - 6))
        t.line(to: CGPoint(x: disc.midX + 6, y: disc.midY))
        t.line(to: CGPoint(x: disc.midX - 4, y: disc.midY + 6))
        t.close()
        NSColor.white.setFill()
        t.fill()
    }

    private func drawVideo(_ video: VideoSnapshot, in box: CGRect, images: MacWebImages) {
        let radius: CGFloat = 16
        Self.picture(video.poster, in: box, radius: radius, images: images)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).addClip()
        // The details hang over the poster's top on YouTube's dark fade.
        let size = Self.bodySize
        let titleFont = MacAppearance.noteFont((size * 1.0625).rounded(), .bold)
        let channelFont = MacAppearance.noteFont((size * 0.875).rounded())
        let textWidth = box.width - 32
        let title = NSAttributedString(string: video.title, attributes: [.font: titleFont, .foregroundColor: NSColor.white])
        let titleHeight = min(Self.measure(title, textWidth), ceil(titleFont.boundingRectForFont.height * 2))
        let channelHeight: CGFloat = video.channel == nil ? 0 : (size * 0.875 * 1.35).rounded() + 2
        let fade = CGRect(x: box.minX, y: box.minY, width: box.width, height: 14 + titleHeight + channelHeight + 40)
        NSGradient(starting: NSColor.black.withAlphaComponent(0.72), ending: NSColor.black.withAlphaComponent(0))?
            .draw(from: CGPoint(x: fade.midX, y: fade.minY), to: CGPoint(x: fade.midX, y: fade.maxY), options: [])
        if !video.title.isEmpty {
            title.draw(with: CGRect(x: box.minX + 16, y: box.minY + 14, width: textWidth, height: titleHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if let channel = video.channel {
            Self.line(channel, channelFont, NSColor.white.withAlphaComponent(0.82), in: CGRect(x: box.minX + 16, y: box.minY + 14 + titleHeight + 2, width: textWidth, height: channelHeight))
        }
        NSGraphicsContext.restoreGraphicsState()
        // YouTube's own play button: its red mark, the triangle white.
        let mark = CGRect(x: box.midX - 34, y: box.midY - 24, width: 68, height: 48)
        // The 24 pt mark's shape is 24 wide and 17 tall: drawn in a 68 pt square it fills the button.
        let square = CGRect(x: mark.minX, y: mark.midY - 34, width: 68, height: 68)
        NSColor.white.setFill()
        NSBezierPath(rect: mark.insetBy(dx: 22, dy: 14)).fill()
        if let logo = NSImage(named: "BrandYouTube") {
            let red = NSImage(size: square.size, flipped: false) { rect in
                logo.draw(in: rect)
                Self.youTubeRed.set()
                rect.fill(using: .sourceAtop)
                return true
            }
            red.draw(in: square, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    /// YouTube's brand red (its play button is a real logo, not a Kore ink).
    private static let youTubeRed = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
}

/// A Preview's line, drawn as its post or video.
final class MacPostFragment: NSTextLayoutFragment {
    var embed: MacPostEmbed?

    /// Where the post draws, in the text container.
    var drawnRect: CGRect {
        CGRect(origin: CGPoint(x: layoutFragmentFrame.minX + (embed?.indent ?? 0), y: layoutFragmentFrame.minY), size: embed?.size ?? .zero)
    }

    override var renderingSurfaceBounds: CGRect {
        let frame = layoutFragmentFrame
        return CGRect(x: 0, y: 0, width: max(frame.width, textLayoutManager?.textContainer?.size.width ?? frame.width), height: max(frame.height, embed?.size.height ?? 0))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let embed else { return }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.current = previous }
        embed.draw(at: point, images: embed.images)
    }
}

/// Pictures from the web a Preview shows (faces, photos, posters): fetched
/// once, decoded off the main thread, kept for every note.
final class MacWebImages: @unchecked Sendable {
    static let shared = MacWebImages()
    /// A private note's: it asks the web for nothing.
    static let offline = MacWebImages(asks: false)
    /// Main thread, object: the picture's address. Lines showing it draw again.
    static let arrived = Notification.Name("koreMacWebImageArrived")

    private let lock = NSLock()
    private let images = NSCache<NSString, NSImage>()
    private var asked: Set<String> = []

    private let asks: Bool

    private init(asks: Bool = true) { self.asks = asks; images.totalCostLimit = 48 << 20 }

    /// The picture when it is here; asks for it otherwise.
    func image(_ source: String) -> NSImage? {
        lock.lock(); defer { lock.unlock() }
        if let image = images.object(forKey: source as NSString) { return image }
        guard asks, !asked.contains(source), let url = URL(string: source), url.scheme == "https" else { return nil }
        asked.insert(source)
        Task.detached(priority: .utility) { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let made = CGImageSourceCreateWithData(data as CFData, nil).flatMap({
                      CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                  kCGImageSourceCreateThumbnailWithTransform: true,
                                                                  kCGImageSourceShouldCacheImmediately: true,
                                                                  kCGImageSourceThumbnailMaxPixelSize: 2 * Int(MacPostEmbed.maxWidth)] as CFDictionary)
                  }), let self else { return }
            self.lock.lock()
            self.images.setObject(NSImage(cgImage: made, size: .zero), forKey: source as NSString, cost: made.bytesPerRow * made.height)
            self.lock.unlock()
            await MainActor.run { NotificationCenter.default.post(name: Self.arrived, object: source) }
        }
        return nil
    }
}
