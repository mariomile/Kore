import CryptoKit
import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// The pictures a note's `![[x.png]]` and `![](path)` embeds show, by the
/// source as written. Sizes come from the file's header (cheap, so layout
/// reserves the room at once); pixels are decoded off the main thread at the
/// size they draw at, the next ones down the page ahead of the scroll, and
/// kept for every note that shows them. Web pictures are fetched once.
final class EditorImages {
    private let vault: Vault
    /// The note's folder: a relative embed is looked for there first.
    private let folder: String
    /// Main thread: a picture's size just became known (or that it has
    /// none): the embeds are laid out again.
    var onChange: (() -> Void)?
    /// Main thread: pixels arrived for a picture whose room was kept: the
    /// page only draws.
    var onPixels: (() -> Void)?

    /// A picture's file, and what its pixels are kept under: an edited file
    /// is another picture.
    private struct File { let url: URL; let key: String; let size: CGSize }
    private var files: [String: File] = [:]
    private var missing: Set<String> = []
    private var fetching: Set<String> = []
    /// Web pictures on their way that the page has no room for yet.
    private var unsized: Set<String> = []
    private var pdfMissing: Set<String> = []
    /// The note's pictures in the order they were laid out, with the room
    /// each fills: drawing one gets the next ones ready.
    private var order: [(source: String, room: CGSize)] = []
    private var redrawing = false
    private var observers: [NSObjectProtocol] = []

    /// Decoded pictures, shared by every note, so a day swiped back to, or
    /// one waiting beside the screen, has them at once.
    private static let pixels: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 << 20
        return cache
    }()
    /// Who waits for a decode under way. Main thread.
    private static var waiting: [String: [(UIImage?) -> Void]] = [:]
    private static let queue = DispatchQueue(label: "app.kore.native.images", qos: .userInitiated, attributes: .concurrent)

    init(vault: Vault, folder: String) {
        self.vault = vault
        self.folder = folder
        // A file found once the vault's names are listed, or one sync brought
        // after its note: show it.
        observers = [AttachmentNames.built, .koreFilesChangedOnDisk].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, !self.missing.isEmpty else { return }
                self.missing.removeAll()
                self.onChange?()
            }
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// The file an embed points at (nil for the web or a missing file).
    func fileURL(_ source: String) -> URL? {
        let decoded = source.removingPercentEncoding ?? source
        if !folder.isEmpty, !decoded.hasPrefix("/"), !decoded.contains(".."), !ImageEmbed.isWeb(source) {
            let beside = vault.url(for: folder + "/" + decoded)
            if FileManager.default.fileExists(atPath: beside.path) { return beside }
        }
        return vault.attachmentURL(source)
    }

    /// The image's size in pixels; nil while unknown (a web image loading)
    /// or when there is no such image.
    func size(_ source: String) -> CGSize? {
        if let file = file(source) { return file.size }
        if fetching.contains(source) { unsized.insert(source) }
        return nil
    }

    private func file(_ source: String) -> File? {
        if let file = files[source] { return file }
        if missing.contains(source) || fetching.contains(source) { return nil }
        let web = ImageEmbed.isWeb(source)
        guard let url = web ? Self.diskFile(source) : fileURL(source), let size = Self.headerSize(url) else {
            if web { fetch(source); return nil }
            missing.insert(source)
            if let url = fileURL(source) { download(source, url) }
            return nil
        }
        let changed = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let file = File(url: url, key: "\(url.path)|\(changed?.timeIntervalSince1970 ?? 0)", size: size)
        files[source] = file
        return file
    }

    private static func headerSize(_ url: URL) -> CGSize? {
        guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              var width = props[kCGImagePropertyPixelWidth] as? CGFloat,
              var height = props[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        // EXIF orientations 5 to 8 turn the picture a quarter.
        if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&width, &height) }
        return CGSize(width: width, height: height)
    }

    /// The pixels to fill `room` with, or nil while they decode (the
    /// decode starts here; `onPixels` follows).
    func image(_ source: String, filling room: CGSize) -> UIImage? {
        if let at = order.firstIndex(where: { $0.source == source }) {
            for next in order[(at + 1)...].prefix(2) { _ = pixels(next.source, filling: next.room) }
        }
        return pixels(source, filling: room)
    }

    /// The page keeps `room` for `source`: the first ones
    /// down it are decoded now, the rest as the scroll nears them.
    func reserve(_ source: String, _ room: CGSize) {
        guard !order.contains(where: { $0.source == source }) else { return }
        order.append((source, room))
        if order.count <= 3 { _ = pixels(source, filling: room) }
    }

    private func pixels(_ source: String, filling room: CGSize) -> UIImage? {
        guard let file = file(source) else { return nil }
        // Its longest side as drawn, never past its own.
        let scale = min(1, max(room.width / file.size.width, room.height / file.size.height) * UIScreen.main.scale)
        let side = (max(file.size.width, file.size.height) * scale).rounded(.up)
        return Self.cached("\(file.key)|\(Int(side))", make: { Self.decode(file.url, maxPixels: side) }) { [weak self] image in
            guard let self else { return }
            if image == nil { self.files[source] = nil; self.missing.insert(source); self.onChange?() } else { self.redraw() }
        }
    }

    /// The picture kept under `key`, or nil while `make` draws it off the
    /// main thread, once however many notes ask.
    private static func cached(_ key: String, make: @escaping () -> UIImage?, then: @escaping (UIImage?) -> Void) -> UIImage? {
        if let image = pixels.object(forKey: key as NSString) { return image }
        if waiting[key] != nil { waiting[key]?.append(then); return nil }
        waiting[key] = [then]
        queue.async {
            let image = make()
            DispatchQueue.main.async {
                if let image { pixels.setObject(image, forKey: key as NSString, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0)) }
                for done in waiting.removeValue(forKey: key) ?? [] { done(image) }
            }
        }
        return nil
    }

    /// Pictures that land together draw together.
    private func redraw() {
        guard !redrawing else { return }
        redrawing = true
        DispatchQueue.main.async { [weak self] in
            self?.redrawing = false
            self?.onPixels?()
        }
    }

    /// A PDF's first page to draw `width` points wide, or nil while it
    /// renders (`onPixels` follows) or when the file can't be drawn.
    func pdfPage(_ source: String, width: CGFloat) -> UIImage? {
        guard !pdfMissing.contains(source) else { return nil }
        guard let url = fileURL(source) else { missing.insert(source); return nil }
        let pixelWidth = width * UIScreen.main.scale
        return Self.cached("pdf:\(url.path)|\(Int(pixelWidth))", make: {
            guard let document = PDFDocument(url: url), !document.isLocked, let page = document.page(at: 0) else { return nil }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 0 else { return nil }
            return page.thumbnail(of: CGSize(width: pixelWidth, height: pixelWidth * box.height / box.width), for: .mediaBox)
        }) { [weak self] image in
            guard let self else { return }
            if image == nil { self.pdfMissing.insert(source); self.onChange?() } else { self.redraw() }
        }
    }

    /// A PDF whose first page can't be drawn (locked, damaged): its card folds to the name row.
    func pdfUndrawable(_ source: String) -> Bool { pdfMissing.contains(source) }

    /// The whole picture, for the lightbox.
    func fullImage(_ source: String) -> UIImage? {
        file(source).flatMap { Self.decode($0.url, maxPixels: 4096) }
    }

    /// Pictures still in iCloud, by how often each was looked for.
    private var downloads: [String: Int] = [:]
    /// A picture still in iCloud: asked for, then looked at every 2 s (for a
    /// minute) until it lands, when the embed draws. Before, a picture not on
    /// the iPhone when the note opened stayed missing until the app restarted.
    private func download(_ source: String, _ url: URL, attempt: Int = 0) {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: url.path), downloads[source, default: 0] == attempt, attempt < 30 else { return }
        if attempt == 0 { try? fm.startDownloadingUbiquitousItem(at: url) }
        downloads[source] = attempt + 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            if !fm.fileExists(atPath: url.path) { self.download(source, url, attempt: attempt + 1); return }
            self.downloads[source] = nil
            self.missing.remove(source)
            self.onChange?()
        }
    }

    /// The picture is on its way from iCloud: its syntax stays out of sight.
    func isComing(_ source: String) -> Bool { downloads[source] != nil }

    /// Web pictures kept on this iPhone (a card's thumbnail, a site's icon,
    /// a post's photo), so cards draw offline and at once. A cache the
    /// system may clear; never in the vault.
    private static let disk: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("kore-web-images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func diskFile(_ source: String) -> URL {
        disk.appendingPathComponent(SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    private func fetch(_ source: String) {
        guard !fetching.contains(source), let url = URL(string: source) else { return }
        fetching.insert(source)
        let file = Self.diskFile(source)
        URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            if ok, let data { try? data.write(to: file, options: .atomic) }
            let drawable = ok && Self.headerSize(file) != nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.fetching.remove(source)
                if !drawable { self.missing.insert(source) }
                if self.unsized.remove(source) != nil { self.onChange?() } else { self.redraw() }
            }
        }.resume()
    }

    /// A picture to carry inside a page: upright, at most 2048 px a side, a
    /// JPEG, or a PNG when it has transparency. Drawings (SVG) go as they
    /// are. Nil when the file is no picture.
    static func dataURI(_ url: URL) -> String? {
        autoreleasepool {
            if UTType(filenameExtension: url.pathExtension) == .svg {
                return (try? Data(contentsOf: url)).map { "data:image/svg+xml;base64," + $0.base64EncodedString() }
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let kind: UTType = properties?[kCGImagePropertyHasAlpha] as? Bool == true ? .png : .jpeg
            let out = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(out, kind.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return "data:\(kind == .png ? "image/png" : "image/jpeg");base64," + (out as Data).base64EncodedString()
        }
    }

    /// The picture in a file, upright, with the pixels to fit in `room`, or
    /// all its own when it has fewer.
    static func decode(_ url: URL, fitting room: CGSize) -> UIImage? {
        guard let size = headerSize(url) else { return nil }
        let fit = min(1, room.width / size.width, room.height / size.height)
        return decode(url, maxPixels: (max(size.width, size.height) * fit).rounded(.up))
    }

    private static func decode(_ url: URL, maxPixels: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixels)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

/// One embed as the editor lays it out: its source and the size it draws at.
struct EmbedImage {
    let source: String
    let size: CGSize

    static let maxHeight: CGFloat = 420
    /// A post's portrait photo reaches both sides of its card, up to the
    /// Mac's cap (`MacImages.maxHeight`).
    static let postMaxHeight: CGFloat = 560

    /// As a web page shows an image: `width` points wide (its own size or
    /// the one the embed names), never taller than `maxHeight`; `height` when the
    /// embed names one (`|40x30`).
    static func fitted(_ pixels: CGSize, width: CGFloat, height: CGFloat? = nil, maxHeight: CGFloat = Self.maxHeight) -> CGSize {
        var w = width
        var h = height ?? w * pixels.height / pixels.width
        if h > maxHeight { h = maxHeight; w = h * pixels.width / pixels.height }
        return CGSize(width: max(1, w.rounded()), height: max(1, h.rounded()))
    }
}

/// A tapped picture full screen over a dark scrim: pinch or double-tap to
/// zoom, drag down to put it away (the page shows through as it goes), as
/// Tauri's image lightbox.
final class ImageLightbox: UIViewController, UIScrollViewDelegate {
    private let image: UIImage
    private let scroll = UIScrollView()
    private let imageView = UIImageView()
    private let close = UIButton(type: .system)

    init(image: UIImage) {
        self.image = image
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows `image` over whatever `view`'s window presents now.
    static func present(_ image: UIImage, from view: UIView) {
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        Haptics.impact(.light)
        top?.present(ImageLightbox(image: image), animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Tokens.scrim.withAlphaComponent(0.92)
        scroll.delegate = self
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 4
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scroll)
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.accessibilityLabel = "Image"
        imageView.isAccessibilityElement = true
        scroll.addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomToggle(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.delegate = self
        scroll.addGestureRecognizer(pan)

        // A round glass button, as the app's other floating controls.
        var config = UIButton.Configuration.glass()
        config.image = UIImage.kore("Close", size: 22)
        config.cornerStyle = .capsule
        close.configuration = config
        close.tintColor = Tokens.textOnAccent
        close.accessibilityLabel = "Close"
        close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(close)
        NSLayoutConstraint.activate([
            close.widthAnchor.constraint(equalToConstant: 44),
            close.heightAnchor.constraint(equalToConstant: 44),
            close.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Tokens.space4),
            close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Tokens.space2),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scroll.zoomScale == 1 else { return }
        imageView.frame = scroll.bounds
        scroll.contentSize = scroll.bounds.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func zoomToggle(_ g: UITapGestureRecognizer) {
        if scroll.zoomScale > 1 {
            scroll.setZoomScale(1, animated: true)
        } else {
            let point = g.location(in: imageView)
            let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
            scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }

    /// Drag down (at rest, not zoomed): the picture follows the finger and
    /// the scrim thins; let go far or fast enough and it is put away.
    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: view)
        let progress = min(1, max(0, t.y / 300))
        switch g.state {
        case .changed:
            imageView.transform = CGAffineTransform(translationX: t.x * 0.5, y: max(0, t.y)).scaledBy(x: 1 - progress * 0.2, y: 1 - progress * 0.2)
            view.backgroundColor = Tokens.scrim.withAlphaComponent(0.92 * (1 - progress))
            close.alpha = 1 - progress
        case .ended, .cancelled:
            if t.y > 120 || g.velocity(in: view).y > 900 {
                dismiss(animated: true)
            } else {
                UIView.koreAnimate(springDuration: 0.35, bounce: 0.2) {
                    self.imageView.transform = .identity
                    self.view.backgroundColor = Tokens.scrim.withAlphaComponent(0.92)
                    self.close.alpha = 1
                }
            }
        default: break
        }
    }
}

extension ImageLightbox: UIGestureRecognizerDelegate {
    /// The drag-to-dismiss only starts at rest and downwards.
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: view)
        return scroll.zoomScale <= 1 && v.y > abs(v.x)
    }
}
