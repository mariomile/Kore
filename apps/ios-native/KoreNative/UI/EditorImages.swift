import CryptoKit
import ImageIO
import PDFKit
import UIKit

/// The pictures a note's `![[x.png]]` and `![](path)` embeds show, by the
/// source as written. Sizes come from the file's header (cheap, so layout
/// can reserve the room at once); pixels are decoded off the main thread at
/// the width they draw at, and web images are fetched. When something new
/// arrives, `onChange` asks the editor to lay the embeds out again.
final class EditorImages {
    private let vault: Vault
    /// The note's folder: a relative embed is looked for there first.
    private let folder: String
    /// Main thread: an image's size or pixels just became known.
    var onChange: (() -> Void)?

    private var sizes: [String: CGSize] = [:]
    private var missing: Set<String> = []
    private var loading: Set<String> = []
    private var pdfMissing: Set<String> = []
    var displayScale: CGFloat = 1
    private let pixels = NSCache<NSString, UIImage>()
    private var memoryObserver: NSObjectProtocol?
    private var namesObserver: NSObjectProtocol?
    private static let queue = DispatchQueue(label: "app.kore.native.images", qos: .userInitiated, attributes: .concurrent)

    init(vault: Vault, folder: String) {
        self.vault = vault
        self.folder = folder
        pixels.totalCostLimit = 32 * 1024 * 1024
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            self?.pixels.removeAllObjects()
        }
        // A file found once the vault's names are listed: show it.
        namesObserver = NotificationCenter.default.addObserver(forName: AttachmentNames.built, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.missing.isEmpty else { return }
            self.missing.removeAll()
            self.onChange?()
        }
    }

    deinit {
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
        if let namesObserver { NotificationCenter.default.removeObserver(namesObserver) }
    }

    private func cache(_ image: UIImage, forKey key: NSString) {
        let bytes = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        pixels.setObject(image, forKey: key, cost: bytes)
    }

    static func isWeb(_ source: String) -> Bool {
        source.lowercased().hasPrefix("http://") || source.lowercased().hasPrefix("https://")
    }

    /// The file an embed points at (nil for the web or a missing file).
    func fileURL(_ source: String) -> URL? {
        let decoded = source.removingPercentEncoding ?? source
        if !folder.isEmpty, !decoded.hasPrefix("/"), !decoded.contains(".."), !Self.isWeb(source) {
            let beside = vault.url(for: folder + "/" + decoded)
            if FileManager.default.fileExists(atPath: beside.path) { return beside }
        }
        return vault.attachmentURL(source)
    }

    /// The image's size in pixels; nil while unknown (a web image loading)
    /// or when there is no such image.
    func size(_ source: String) -> CGSize? {
        if let size = sizes[source] { return size }
        if missing.contains(source) { return nil }
        if Self.isWeb(source) { fetch(source); return nil }
        guard let url = fileURL(source),
              let image = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              var width = props[kCGImagePropertyPixelWidth] as? CGFloat,
              var height = props[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else {
            missing.insert(source)
            if let url = fileURL(source) { download(source, url) }
            return nil
        }
        // EXIF orientations 5 to 8 turn the picture a quarter.
        if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&width, &height) }
        let size = CGSize(width: width, height: height)
        sizes[source] = size
        return size
    }

    /// The pixels to draw at `width` points, or nil while they decode (the
    /// decode starts here; `onChange` follows).
    func image(_ source: String, width: CGFloat) -> UIImage? {
        let key = source as NSString
        if let image = pixels.object(forKey: key) { return image }
        if Self.isWeb(source) {
            if !missing.contains(source) { fetch(source) }
            return nil
        }
        guard !loading.contains(source), let url = fileURL(source) else { return nil }
        loading.insert(source)
        let maxPixels = width * displayScale * 1.5
        Self.queue.async { [weak self] in
            let image = Self.decode(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixels: maxPixels)
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(source)
                if let image { self.cache(image, forKey: key) } else { self.missing.insert(source) }
                self.onChange?()
            }
        }
        return nil
    }

    /// A PDF's first page to draw `width` points wide, or nil while it
    /// renders (`onChange` follows) or when the file can't be drawn.
    func pdfPage(_ source: String, width: CGFloat) -> UIImage? {
        let key = "pdf:" + source
        if let image = pixels.object(forKey: key as NSString) { return image }
        guard !pdfMissing.contains(source), !loading.contains(key), let url = fileURL(source) else { return nil }
        loading.insert(key)
        let pixelWidth = width * displayScale
        Self.queue.async { [weak self] in
            var image: UIImage?
            if let document = PDFDocument(url: url), !document.isLocked, let page = document.page(at: 0) {
                let box = page.bounds(for: .mediaBox)
                if box.width > 0 { image = page.thumbnail(of: CGSize(width: pixelWidth, height: pixelWidth * box.height / box.width), for: .mediaBox) }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(key)
                if let image { self.cache(image, forKey: key as NSString) } else { self.pdfMissing.insert(source) }
                self.onChange?()
            }
        }
        return nil
    }

    /// A PDF whose first page can't be drawn (locked, damaged): its card folds to the name row.
    func pdfUndrawable(_ source: String) -> Bool { pdfMissing.contains(source) }

    /// The whole picture, for the lightbox.
    func fullImage(_ source: String) -> UIImage? {
        if Self.isWeb(source) { return pixels.object(forKey: source as NSString) }
        guard let url = fileURL(source) else { return nil }
        return Self.decode(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixels: 4096)
    }

    /// A picture still in iCloud (an X avatar saved on the Mac, not yet on
    /// this phone): ask for it, and look again until it lands.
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
        guard !loading.contains(source), let url = URL(string: source) else { return }
        loading.insert(source)
        Self.queue.async { [weak self] in
            let file = Self.diskFile(source)
            if let data = try? Data(contentsOf: file) {
                let image = Self.decode(CGImageSourceCreateWithData(data as CFData, nil), maxPixels: 2048)
                DispatchQueue.main.async { self?.arrived(source, image) }
                return
            }
            guard self != nil else { return }
            URLSession.shared.dataTask(with: url) { [weak self] data, response, _ in
                let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
                let image = data.flatMap { Self.decode(CGImageSourceCreateWithData($0 as CFData, nil), maxPixels: 2048) }
                if ok, image != nil, let data { try? data.write(to: file, options: .atomic) }
                DispatchQueue.main.async { self?.arrived(source, image) }
            }.resume()
        }
    }

    private func arrived(_ source: String, _ image: UIImage?) {
        loading.remove(source)
        if let image {
            cache(image, forKey: source as NSString)
            sizes[source] = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        } else {
            missing.insert(source)
        }
        onChange?()
    }

    private static func decode(_ source: CGImageSource?, maxPixels: CGFloat) -> UIImage? {
        guard let source else { return nil }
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

    /// As a web page shows an image: `width` points wide (its own size or
    /// the one the embed names), never taller than `maxHeight`; `height` when the
    /// embed names one (`|40x30`).
    static func fitted(_ pixels: CGSize, width: CGFloat, height: CGFloat? = nil, maxHeight: CGFloat = 420) -> CGSize {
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
                UIView.animate(springDuration: 0.35, bounce: 0.2) {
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
