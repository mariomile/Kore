import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo waiting in the composer: already scaled down and JPEG-encoded,
/// the way it will be sent.
struct ChatImage: Identifiable, Hashable, Sendable {
    let id = UUID()
    let jpeg: Data

    /// The long edge a photo is sent at, at most: what Claude reads without resizing.
    static let longEdge = 1568

    /// An already encoded JPEG (the UI layer scales a picked UIImage).
    init(jpeg: Data) { self.jpeg = jpeg }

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
        jpeg = out as Data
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

/// The photos sent in chats, as JPEG files under Application Support next to
/// the chats (never in the vault). A message keeps only their file names.
enum ChatImages {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Chats/Images", isDirectory: true)
    }()

    /// Stores the photo and returns its file name.
    static func save(_ image: ChatImage) -> String? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = image.id.uuidString + ".jpg"
        guard (try? image.jpeg.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil else { return nil }
        return name
    }

    /// Stores a photo's bytes as they are (one restored from a backup or
    /// brought over from the Kore app) and returns its file name.
    static func store(_ data: Data, ext: String) -> String? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let clean = ext.filter { $0.isLetter || $0.isNumber }
        let name = UUID().uuidString + "." + (clean.isEmpty ? "jpg" : clean)
        guard (try? data.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil else { return nil }
        return name
    }

    static func data(_ name: String) -> Data? {
        // A name is ours (a UUID): never a path that climbs out of the folder.
        guard !name.contains("/") else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(name))
    }

    static func remove(_ names: [String]) {
        for name in names where !name.contains("/") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

/// Notes the chat wrote or changed, newest first: the "Made with AI" page.
/// Kept in UserDefaults; a note deleted since drops out when it is shown.
enum AIWrites {
    struct Entry: Codable, Hashable, Sendable {
        let path: String
        let date: Date
    }

    private static let key = "chat.wrote"
    private static let limit = 200

    static var entries: [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    /// A tool wrote the file: the screens showing it reload. Activity lists
    /// the notes, and a live page is none.
    @MainActor static func landed(_ path: String) {
        guard !LivePageDocument.isWeb(path) else { return Vault.filesChanged([path]) }
        record(path)
        noteChanged(path)
    }

    static func record(_ path: String) {
        var list = entries.filter { $0.path != path }
        list.insert(Entry(path: path, date: .now), at: 0)
        if let data = try? JSONEncoder().encode(Array(list.prefix(limit))) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
