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

extension CardLook {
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
        if url.pathExtension.lowercased() == "svg" { return .picture(ratio: svgHead(url).flatMap(svgRatio) ?? 1) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let header = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = header[kCGImagePropertyPixelWidth] as? CGFloat, let height = header[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0 else { return .plain(.unreadable) }
        // Orientations 5 to 8 lie on their side.
        let turned = (header[kCGImagePropertyOrientation] as? UInt32 ?? 1) >= 5
        let size = turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        return CardLook(pixels: size)
    }

    private static func svgHead(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4096) else { return nil }
        return String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1)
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
