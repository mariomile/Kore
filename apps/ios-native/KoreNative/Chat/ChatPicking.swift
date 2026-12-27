import Foundation
import ImageIO
import UniformTypeIdentifiers

// What someone picks or pastes for a message, made ready to send: the file
// types the picker offers, and a photo scaled the way the engines read it.

extension ChatImage {
    /// Scales image data so its long edge is at most 1568 px, upright, and
    /// encodes it as JPEG. Nil when it can't be read or encoded.
    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.longEdge,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        self.init(jpeg: out as Data)
    }

    static func make(data: Data) async -> ChatImage? {
        await Task.detached(priority: .userInitiated) { ChatImage(data: data) }.value
    }

    /// Reads a picked file and encodes it, off the main thread.
    static func make(file url: URL) async -> ChatImage? {
        await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return (try? Data(contentsOf: url)).flatMap { ChatImage(data: $0) }
        }.value
    }
}

extension ChatFile {
    /// What the file importer offers besides photos.
    static var pickerTypes: [UTType] {
        [.image, .pdf, .plainText, .json, .commaSeparatedText]
            + ["net.daringfireball.markdown", "public.markdown"].compactMap { UTType($0) }
            + [UTType(filenameExtension: "md")].compactMap { $0 }
    }

    /// Whether a picked file is a photo (it keeps the photo path).
    static func isImage(_ url: URL) -> Bool {
        (UTType(filenameExtension: url.pathExtension) ?? .data).conforms(to: .image)
    }

    /// The media type of a file whose name doesn't tell it.
    private static func mediaType(of contentType: UTType) -> String? {
        if contentType.conforms(to: .pdf) { return "application/pdf" }
        if contentType.conforms(to: .json) { return "application/json" }
        if contentType.conforms(to: .commaSeparatedText) { return "text/csv" }
        if contentType == .plainText { return "text/plain" }
        return nil
    }

    /// Reads a picked file, off the main thread. Throws a sentence for the user.
    static func make(file url: URL) async throws -> ChatFile {
        try await Task.detached(priority: .userInitiated) {
            let name = url.lastPathComponent
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
            guard let mediaType = Self.mediaType(forName: name) ?? type.flatMap(Self.mediaType(of:)) else { throw ChatFileError.unsupported(name) }
            // Refuse a huge file before reading it into memory.
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { throw ChatFileError.tooLarge(name) }
            guard let data = try? Data(contentsOf: url) else { throw ChatFileError.unreadable(name) }
            return try ChatFile(name: name, data: data, as: mediaType)
        }.value
    }
}
