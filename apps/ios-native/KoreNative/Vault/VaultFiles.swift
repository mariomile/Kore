import Foundation

/// A file in the vault that is not a note: a PDF, an image, a web page.
/// The All notes File type filter and the folder page list them, as Kore's do.
struct VaultFile: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case pdf, image, web, canvas, base, other
        var id: String { rawValue }

        var title: String {
            switch self {
            case .pdf: "PDFs"
            case .image: "Images"
            case .web: "Web pages"
            case .canvas: "Canvases"
            case .base: "Bases"
            case .other: "Other files"
            }
        }

        /// How a count names them: "1 image", "342 PDFs".
        var noun: String {
            switch self {
            case .pdf: "PDF"
            case .image: "image"
            case .web: "web page"
            case .canvas: "canvas"
            case .base: "base"
            case .other: "file"
            }
        }

        var nouns: String { self == .canvas ? "canvases" : noun + "s" }

        var icon: String {
            switch self {
            case .pdf: "Book"
            case .image: "Image"
            case .web: "Globe"
            case .canvas: "BoardView"
            case .base: "TableView"
            case .other: "Paperclip"
            }
        }

        init(extension ext: String) {
            switch ext.lowercased() {
            case "pdf": self = .pdf
            case "png", "jpg", "jpeg", "heic", "gif", "webp", "tif", "tiff", "svg", "avif", "bmp": self = .image
            case "html", "htm": self = .web
            case "canvas": self = .canvas
            case "base": self = .base
            default: self = .other
            }
        }
    }

    let path: String
    let modified: Date
    let bytes: Int
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var kind: Kind { Kind(extension: (path as NSString).pathExtension) }

    /// The name on a card: no extension, the line under it says the kind.
    var title: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// What a card calls this kind of file: "PDF", "Web page", "ZIP".
    var kindName: String {
        let ext = (path as NSString).pathExtension
        switch kind {
        case .pdf: return "PDF"
        case .image: return "Image"
        case .web: return "Web page"
        case .canvas: return "Canvas"
        case .base: return "Base"
        case .other: return VaultMedia.kind(path) == .video ? "Video" : ext.isEmpty ? "File" : ext.uppercased()
        }
    }
}

extension Vault {
    /// Every attachment in the vault (Kore's path rule: PDFs, pictures, web
    /// pages, canvases…), hidden folders and asset descriptions left out,
    /// newest first.
    func files() -> [VaultFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootPath = root.standardizedFileURL.path
        var found: [VaultFile] = []
        for case let url as URL in walker {
            let path = VaultPath.of(url, under: rootPath)
            guard VaultPath.classify(path) == .attachment,
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            found.append(VaultFile(path: path, modified: values.contentModificationDate ?? .distantPast, bytes: values.fileSize ?? 0))
        }
        return found.sorted { $0.modified > $1.modified }
    }

    /// Makes `folder` (and its parents). Returns its vault path.
    func createFolder(_ name: String, in parent: String) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        guard !clean.isEmpty, !clean.hasPrefix(".") else { throw FileError.badName }
        let path = parent.isEmpty ? clean : parent + "/" + clean
        try FileManager.default.createDirectory(at: url(for: path), withIntermediateDirectories: true)
        return path
    }
}
