import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// A file shared into Kore: a photo or a PDF (any other file too), copied to
/// the extension's own temporary folder so a big one is never held in memory.
/// It goes into the vault's attachments when the share is saved.
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
    let isImage: Bool
    let isPDF: Bool
    let thumbnail: UIImage?
    /// A PDF's page count.
    let pages: Int?
    let bytes: Int

    var name: String { url.lastPathComponent }
    var ext: String { url.pathExtension.lowercased() }

    static let maxFiles = 10
    static let maxBytes = 100 * 1024 * 1024

    /// The temporary folder the copies live in; emptied when the sheet closes.
    static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("kore-share", isDirectory: true) }

    static func isFile(_ provider: NSItemProvider) -> Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
            || provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }

    /// Copies what the provider holds into `folder`, with a thumbnail for the
    /// sheet decoded small, off the main thread. Nil when it cannot be read.
    static func load(_ provider: NSItemProvider) async -> SharedFile? {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let type = types.first { $0.conforms(to: .image) } ?? types.first { $0.conforms(to: .pdf) }
        let copy: URL? = if let type {
            await copyRepresentation(provider, of: type)
        } else {
            await copyFile(provider)
        }
        guard let copy else { return nil }
        let bytes = (try? copy.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let utType = UTType(filenameExtension: copy.pathExtension)
        let isImage = utType?.conforms(to: .image) ?? false
        let isPDF = utType?.conforms(to: .pdf) ?? false
        return await Task.detached(priority: .userInitiated) {
            let pages = isPDF ? CGPDFDocument(copy as CFURL)?.numberOfPages : nil
            return SharedFile(url: copy, isImage: isImage, isPDF: isPDF, thumbnail: isImage ? thumbnail(copy, maxPixels: 400) : nil, pages: pages, bytes: bytes)
        }.value
    }

    /// A photo or PDF from Photos, Files or Mail.
    private static func copyRepresentation(_ provider: NSItemProvider, of type: UTType) async -> URL? {
        await withCheckedContinuation { done in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { return done.resume(returning: nil) }
                var name = provider.suggestedName ?? url.deletingPathExtension().lastPathComponent
                if let ext = type.preferredFilenameExtension, (name as NSString).pathExtension.lowercased() != ext { name += "." + ext }
                done.resume(returning: copy(url, as: name))
            }
        }
    }

    /// Any other file shared by its address.
    private static func copyFile(_ provider: NSItemProvider) async -> URL? {
        let source: URL? = await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
        }
        guard let source, source.isFileURL else { return nil }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        return copy(source, as: source.lastPathComponent)
    }

    /// Into its own subfolder, keeping the file's name.
    private static func copy(_ source: URL, as name: String) -> URL? {
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: target)
            return target
        } catch {
            return nil
        }
    }

    static func thumbnail(_ url: URL, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(UIImage.init(cgImage:))
    }

    static func discardAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// The shared files as they will land: photos as the images they are, a PDF
/// or other file as a chip with its name, kind and size.
struct FilesPreview: View {
    let files: [SharedFile]
    let leftOut: Int

    /// Photos past this show as a "+N" on the last tile.
    private static let maxTiles = 6

    var body: some View {
        let images = files.filter(\.isImage)
        let documents = files.filter { !$0.isImage }
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if images.count == 1, let image = images.first?.thumbnail {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
            } else if !images.isEmpty {
                PhotoGrid(images: images, maxTiles: Self.maxTiles)
            }
            if !documents.isEmpty {
                VStack(spacing: Tokens.space1) {
                    ForEach(documents) { FileRow(file: $0) }
                }
                .padding(Tokens.space1)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
            }
            if leftOut > 0 {
                Text("Kore saves the first \(SharedFile.maxFiles) of \(SharedFile.maxFiles + leftOut).")
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label(images: images.count, documents: documents.count))
        .accessibilityIdentifier("share-files-preview")
    }

    private func label(images: Int, documents: Int) -> String {
        var parts: [String] = []
        if images > 0 { parts.append(images == 1 ? "1 photo" : "\(images) photos") }
        if documents > 0 { parts.append(documents == 1 ? "1 file" : "\(documents) files") }
        return "Preview, " + parts.joined(separator: " and ")
    }
}

/// Square tiles, three to a row, the last one counting what does not fit.
private struct PhotoGrid: View {
    let images: [SharedFile]
    let maxTiles: Int

    var body: some View {
        let shown = Array(images.prefix(maxTiles))
        let hidden = images.count - shown.count
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.space1), count: 3), spacing: Tokens.space1) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, file in
                Color(token: Tokens.surfaceActive)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image = file.thumbnail {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                    .overlay {
                        if hidden > 0, index == shown.count - 1 {
                            ZStack {
                                Color(token: Tokens.scrim).opacity(0.45)
                                Text("+\(hidden)").font(.inter(20, .semibold)).foregroundStyle(.white)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
            }
        }
    }
}

/// A PDF or other file: icon, name, then its kind, size and pages.
private struct FileRow: View {
    let file: SharedFile

    var body: some View {
        HStack(spacing: Tokens.space3) {
            KoreIcon(name: "Paperclip", size: 22)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color(token: Tokens.surfaceActive)))
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name)
                    .font(.kore(.row, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(2)
                Text(detail)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: 56)
    }

    private var detail: String {
        var parts = [file.isPDF ? "PDF" : file.ext.uppercased()]
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file))
        if let pages = file.pages, pages > 0 { parts.append(pages == 1 ? "1 page" : "\(pages) pages") }
        return parts.joined(separator: " · ")
    }
}
