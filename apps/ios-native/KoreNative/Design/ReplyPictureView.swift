import ImageIO
import SwiftUI

/// A line of vault pictures in a reply, on both apps, one above the other.
struct ReplyPicturesView: View {
    let pictures: [ImageAtoms.Atom]
    let radius: CGFloat
    let font: Font
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: CGFloat(KoreTokensGen.Space.s2)) {
            ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
                ReplyPicture(picture: picture, radius: radius, font: font, ink: ink)
                    // Another file in its place starts afresh.
                    .id(picture.source)
            }
        }
    }
}

/// One picture: its own size at most, never wider than the page nor taller
/// than `tallest`. A file that isn't there says so by its name.
private struct ReplyPicture: View {
    let picture: ImageAtoms.Atom
    let radius: CGFloat
    let font: Font
    let ink: Color
    @Environment(VaultStore.self) private var store
    @State private var shown: Shown?
    /// Goes up when the vault's files are listed: a name not found looks again.
    @State private var listed = 0

    private static let tallest: CGFloat = 360

    private enum Shown { case image(CGImage), missing }

    private final class Drawn {
        let image: CGImage
        let modified: Date?
        init(image: CGImage, modified: Date?) { (self.image, self.modified) = (image, modified) }
    }

    /// Pictures already drawn, so one scrolled back to keeps its room while
    /// its file is looked at again.
    @MainActor private static let drawn: NSCache<NSString, Drawn> = {
        let cache = NSCache<NSString, Drawn>()
        cache.totalCostLimit = 48 << 20
        return cache
    }()

    private var key: NSString { "\(store.vault.root.path)|\(picture.source)" as NSString }

    var body: some View {
        Group {
            switch shown ?? Self.drawn.object(forKey: key).map({ Shown.image($0.image) }) {
            case .image(let image): draw(image)
            case .missing: Text(name).font(font).foregroundStyle(ink)
            case nil: Color.clear.frame(height: 160)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("chat.picture")
        .onReceive(NotificationCenter.default.publisher(for: AttachmentNames.built)) { _ in listed += 1 }
        .task(id: listed) { await load() }
    }

    private var name: String { ((picture.source.removingPercentEncoding ?? picture.source) as NSString).lastPathComponent }

    private func draw(_ image: CGImage) -> some View {
        let own = CGSize(width: image.width, height: image.height)
        let scale = min(1, Self.tallest / own.height, (picture.width ?? own.width) / own.width)
        return Image(decorative: image, scale: 1).resizable().scaledToFit()
            .frame(maxWidth: own.width * scale, maxHeight: own.height * scale)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private func load() async {
        let vault = store.vault, source = picture.source, known = Self.drawn.object(forKey: key)
        let date = known?.modified
        let (isKnown, modified, image) = await Task.detached(priority: .userInitiated) { () -> (Bool, Date?, CGImage?) in
            guard let url = vault.attachmentURL(source) else { return (false, nil, nil) }
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return modified != nil && modified == date ? (true, modified, nil) : (false, modified, Self.read(url))
        }.value
        guard !Task.isCancelled else { return }
        if isKnown, let known {
            shown = .image(known.image)
        } else if let image {
            Self.drawn.setObject(Drawn(image: image, modified: modified), forKey: key, cost: image.bytesPerRow * image.height)
            shown = .image(image)
        } else {
            Self.drawn.removeObject(forKey: key)
            shown = .missing
        }
    }

    /// The picture, upright, no larger than a page shows it.
    private nonisolated static func read(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
            ] as CFDictionary)
        }
    }
}
