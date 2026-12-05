import Foundation
import UIKit

/// A photo waiting in the composer: already scaled down and JPEG-encoded,
/// the way it will be sent.
struct ChatImage: Identifiable, Hashable, Sendable {
    let id = UUID()
    let jpeg: Data

    /// Scales `image` so its long edge is at most 1568 px (what Claude reads
    /// without resizing) and encodes it. Nil when it can't be encoded.
    init?(_ image: UIImage) {
        let longEdge = max(image.size.width, image.size.height) * image.scale
        let factor = min(1, 1568 / max(longEdge, 1))
        let size = CGSize(width: (image.size.width * image.scale * factor).rounded(),
                          height: (image.size.height * image.scale * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = scaled.jpegData(compressionQuality: 0.8) else { return nil }
        jpeg = data
    }

    init?(data: Data) {
        guard let image = UIImage(data: data) else { return nil }
        self.init(image)
    }

    /// The scaling and encoding above, off the main thread.
    static func make(_ image: UIImage) async -> ChatImage? {
        await Task.detached(priority: .userInitiated) { ChatImage(image) }.value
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

    static func record(_ path: String) {
        var list = entries.filter { $0.path != path }
        list.insert(Entry(path: path, date: .now), at: 0)
        if let data = try? JSONEncoder().encode(Array(list.prefix(limit))) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
