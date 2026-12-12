import UIKit

/// A picked or pasted UIImage into a chat photo: the UIKit half of
/// ChatImage, kept out of Chat/ so the Mac app compiles that folder.
extension ChatImage {
    /// Scales `image` so its long edge is at most 1568 px (what Claude reads
    /// without resizing) and encodes it. Nil when it can't be encoded.
    init?(_ image: UIImage) {
        let longEdge = max(image.size.width, image.size.height) * image.scale
        let factor = min(1, CGFloat(Self.longEdge) / max(longEdge, 1))
        let size = CGSize(width: (image.size.width * image.scale * factor).rounded(),
                          height: (image.size.height * image.scale * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = scaled.jpegData(compressionQuality: 0.8) else { return nil }
        self.init(jpeg: data)
    }

    /// The scaling and encoding above, off the main thread.
    static func make(_ image: UIImage) async -> ChatImage? {
        await Task.detached(priority: .userInitiated) { ChatImage(image) }.value
    }
}
