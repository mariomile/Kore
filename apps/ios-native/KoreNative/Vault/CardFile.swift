import CoreGraphics
import Foundation
import ImageIO

/// One version of a file in the vault, as a card draws it.
struct CardFile: Hashable, Sendable {
    let url: URL
    let modified: Date
    let bytes: Int

    init(_ file: VaultFile, in vault: Vault) {
        url = vault.url(for: file.path)
        modified = file.modified
        bytes = file.bytes
    }

    /// A file a note names (its picture, a post's avatar); nil when it is gone.
    init?(at url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
        self.url = url
        modified = values.contentModificationDate ?? .distantPast
        bytes = values.fileSize ?? 0
    }

    var kind: VaultFile.Kind { VaultFile.Kind(extension: url.pathExtension) }

    /// False for a file iCloud keeps in the cloud: opening it would download it.
    var isOnDisk: Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & UInt32(SF_DATALESS) == 0
    }
}

extension VaultFile {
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

/// The shape a file takes on its card, known from the file's header alone,
/// so a card has its final height before its picture is drawn.
enum CardLook: Hashable, Sendable {
    enum Reason: Hashable, Sendable { case locked, notDownloaded, unreadable, noPreview }

    /// A picture, edge to edge; `ratio` is width over height.
    case picture(ratio: CGFloat)
    /// A picture too small to fill a card, at the size it is sharp.
    case icon(CGSize)
    /// The first page of a PDF or a document; `ratio` is width over height.
    case page(ratio: CGFloat)
    case webPage
    case video
    case canvas
    case base
    /// Rows of cells in a text file.
    case table
    /// Nothing to draw, and why.
    case plain(Reason)

    /// The card is the picture alone, with no room for its name.
    var isPicture: Bool {
        switch self {
        case .picture, .icon: true
        default: false
        }
    }

    /// False for a file still in the cloud: it may arrive, so it is asked again.
    var isSettled: Bool { self != .plain(.notDownloaded) }

    /// A picture whose longest side is this or less is an icon or an avatar.
    static let smallSide: CGFloat = 120
    private static let a4: CGFloat = 210 / 297

    private static let documents: Set<String> = [
        "doc", "docx", "epub", "ics", "json", "key", "log", "numbers", "odp", "ods", "odt", "pages",
        "ppt", "pptx", "rtf", "txt", "xls", "xlsx", "xml", "yaml", "yml",
    ]
    private static let tables: Set<String> = ["csv", "tsv"]
    private static let videos: Set<String> = ["3gp", "m4v", "mov", "mp4"]

    /// What the file's name promises, for the moment before `read` answers.
    init(named url: URL) {
        let ext = url.pathExtension.lowercased()
        switch VaultFile.Kind(extension: ext) {
        case .image: self = .picture(ratio: 1)
        case .pdf: self = .page(ratio: Self.a4)
        case .web: self = .webPage
        case .canvas: self = .canvas
        case .base: self = .base
        case .other:
            if Self.videos.contains(ext) { self = .video }
            else if Self.tables.contains(ext) { self = .table }
            else if Self.documents.contains(ext) { self = .page(ratio: Self.a4) }
            else { self = .plain(.noPreview) }
        }
    }

    /// Reads the file's header. Never opens a file iCloud keeps in the
    /// cloud: that would download it.
    static func read(_ file: CardFile) -> CardLook {
        guard file.isOnDisk else { return .plain(.notDownloaded) }
        guard file.bytes > 0 else { return .plain(.unreadable) }
        switch CardLook(named: file.url) {
        case .picture: return picture(file.url)
        case .page(let ratio): return file.kind == .pdf ? pdf(file.url) : .page(ratio: ratio)
        case let look: return look
        }
    }

    private static func picture(_ url: URL) -> CardLook {
        if url.pathExtension.lowercased() == "svg" { return .picture(ratio: svgRatio(url) ?? 1) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let header = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = header[kCGImagePropertyPixelWidth] as? CGFloat, let height = header[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else { return .plain(.unreadable) }
        // Orientations 5 to 8 lie on their side.
        let turned = (header[kCGImagePropertyOrientation] as? UInt32 ?? 1) >= 5
        let size = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        let side = max(size.width, size.height)
        guard side <= smallSide else { return .picture(ratio: size.width / size.height) }
        // Two pixels a point, and never smaller than a thing you can recognise.
        let scale = max(side / 2, min(side, 40)) / side
        return .icon(CGSize(width: size.width * scale, height: size.height * scale))
    }

    /// An SVG's shape, from its `viewBox` or its width and height.
    private static func svgRatio(_ url: URL) -> CGFloat? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4096), let text = String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1),
              let tag = text.firstMatch(of: #/<svg[^>]*/#) else { return nil }
        func ratio(_ width: Double?, _ height: Double?) -> CGFloat? {
            guard let width, let height, width > 0, height > 0 else { return nil }
            return width / height
        }
        if let box = tag.output.firstMatch(of: #/viewBox\s*=\s*["']([^"']+)/#) {
            let numbers = box.1.split(whereSeparator: { " ,\n\t".contains($0) }).compactMap { Double($0) }
            if numbers.count == 4 { return ratio(numbers[2], numbers[3]) }
        }
        return ratio(tag.output.firstMatch(of: #/\swidth\s*=\s*["']([\d.]+)/#).flatMap { Double($0.1) },
                     tag.output.firstMatch(of: #/\sheight\s*=\s*["']([\d.]+)/#).flatMap { Double($0.1) })
    }

    private static func pdf(_ url: URL) -> CardLook {
        guard let document = CGPDFDocument(url as CFURL) else { return .plain(.unreadable) }
        guard document.isUnlocked || document.unlockWithPassword("") else { return .plain(.locked) }
        guard let size = document.page(at: 1)?.shownSize else { return .plain(.unreadable) }
        return .page(ratio: size.width / size.height)
    }
}

extension CGPDFPage {
    /// The page as a reader shows it: its crop box, turned by its rotation.
    var shownSize: CGSize? {
        let box = getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }
        return rotationAngle % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }
}

/// The looks read so far, one per version of a file.
final class CardLooks: @unchecked Sendable {
    static let shared = CardLooks()
    private let lock = NSLock()
    private var known: [CardFile: CardLook] = [:]

    /// The file's look when it was read before, without touching the disk.
    func known(_ file: CardFile) -> CardLook? { lock.withLock { known[file] } }

    /// Reads a look once. Off the main thread.
    @discardableResult
    func read(_ file: CardFile) -> CardLook {
        if let look = known(file), look.isSettled { return look }
        let look = CardLook.read(file)
        lock.withLock { known[file] = look }
        return look
    }
}
