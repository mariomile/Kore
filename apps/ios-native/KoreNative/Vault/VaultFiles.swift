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
            case "png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "svg": self = .image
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
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            guard VaultPath.classify(path) == .attachment,
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            found.append(VaultFile(path: path, modified: values.contentModificationDate ?? .distantPast, bytes: values.fileSize ?? 0))
        }
        return found.sorted { $0.modified > $1.modified }
    }

    /// The notes `path` links to, resolved the way Kore resolves `[[Name]]`:
    /// by file name, or by vault path for `[[Folder/Name]]`.
    func outgoingLinks(of path: String) -> Set<String> {
        guard let text = try? read(path) else { return [] }
        let pattern = try! NSRegularExpression(pattern: #"\[\[([^\]|#\n]+)"#)
        let ns = text as NSString
        let targets = Set(pattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespaces).lowercased() })
        guard !targets.isEmpty else { return [] }
        var found = Set<String>()
        for file in markdownPaths() where file.path != path {
            let withoutExt = String(file.path.dropLast(3)).lowercased()
            let stem = (withoutExt as NSString).lastPathComponent
            if targets.contains(stem) || targets.contains(withoutExt) { found.insert(file.path) }
        }
        return found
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
