import Foundation
import PDFKit
import UniformTypeIdentifiers

// Files in a chat besides photos: PDF, plain text, Markdown, CSV, JSON, the
// same closed set as Kore's attachment-types.ts. Text files travel as an
// `<attached-file>` block for every engine; a PDF travels as a document part
// where the engine reads one, else as the text PDFKit finds in it.
// No UIKit or SwiftUI here: shared with the Mac app.

/// What a message keeps of an attached file: the stored file's name in
/// `ChatFiles.folder`, and the name and media type the user sees.
struct ChatFileRef: Codable, Hashable, Sendable {
    let file: String
    let name: String
    let mediaType: String
}

enum ChatFileError: LocalizedError {
    case unsupported(String), tooLarge(String), unreadable(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let name): "\(name) is not a supported file type."
        case .tooLarge(let name): "\(name) is larger than \(ChatFile.maxBytes / (1024 * 1024)) MB."
        case .unreadable(let name): "Kore couldn't read \(name)."
        }
    }
}

/// A file waiting in the composer, with its bytes.
struct ChatFile: Identifiable, Hashable, Sendable {
    let id = UUID()
    let name: String
    let mediaType: String
    let data: Data

    /// The largest file accepted (Tauri's MAX_ATTACHMENT_BYTES).
    static let maxBytes = 20 * 1024 * 1024
    /// The most characters of a text file inlined into a message
    /// (Tauri's MAX_ATTACHED_TEXT_CHARS); the rest is cut with a marker.
    static let maxTextChars = 200_000
    /// The same cut for the on-device model, whose window is small.
    static let onDeviceTextChars = 4_000

    /// Every attachable media type, its extensions (the first is the one on
    /// disk) and whether it is inlined as text.
    static let kinds: [(mediaType: String, extensions: [String], isText: Bool)] = [
        ("application/pdf", ["pdf"], false),
        ("text/plain", ["txt", "text"], true),
        ("text/markdown", ["md", "markdown"], true),
        ("text/csv", ["csv"], true),
        ("application/json", ["json"], true),
    ]

    /// The media type for a picked file, or nil when the chat can't carry it.
    /// The extension decides first, as Tauri's chatAttachmentMediaType.
    static func mediaType(forName name: String, contentType: UTType? = nil) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        if let kind = kinds.first(where: { $0.extensions.contains(ext) }) { return kind.mediaType }
        guard let contentType else { return nil }
        if contentType.conforms(to: .pdf) { return "application/pdf" }
        if contentType.conforms(to: .json) { return "application/json" }
        if contentType.conforms(to: .commaSeparatedText) { return "text/csv" }
        if contentType == .plainText { return "text/plain" }
        return nil
    }

    static func isText(_ mediaType: String) -> Bool { kinds.first { $0.mediaType == mediaType }?.isText ?? false }

    /// The short label on a file chip: PDF, TXT, MD, CSV, JSON.
    static func kindLabel(_ mediaType: String) -> String {
        kinds.first { $0.mediaType == mediaType }?.extensions[0].uppercased() ?? "FILE"
    }

    static func fileExtension(_ mediaType: String) -> String {
        kinds.first { $0.mediaType == mediaType }?.extensions[0] ?? "dat"
    }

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

    var kindLabel: String { Self.kindLabel(mediaType) }

    init(name: String, mediaType: String, data: Data) {
        self.name = name
        self.mediaType = mediaType
        self.data = data
    }

    /// A named file's bytes, checked against the supported kinds and the size limit.
    init(name: String, data: Data, contentType: UTType? = nil) throws {
        guard let mediaType = Self.mediaType(forName: name, contentType: contentType) else { throw ChatFileError.unsupported(name) }
        guard data.count <= Self.maxBytes else { throw ChatFileError.tooLarge(name) }
        self.init(name: name, mediaType: mediaType, data: data)
    }

    /// Reads a picked file, off the main thread. Throws a sentence for the user.
    static func make(file url: URL) async throws -> ChatFile {
        try await Task.detached(priority: .userInitiated) {
            let name = url.lastPathComponent
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
            guard mediaType(forName: name, contentType: type) != nil else { throw ChatFileError.unsupported(name) }
            // Refuse a huge file before reading it into memory.
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { throw ChatFileError.tooLarge(name) }
            guard let data = try? Data(contentsOf: url) else { throw ChatFileError.unreadable(name) }
            return try ChatFile(name: name, data: data, contentType: type)
        }.value
    }

    // MARK: What the model reads

    /// A text file decoded as UTF-8; malformed bytes become U+FFFD rather
    /// than failing, so an attached file always reaches the model.
    static func decode(_ data: Data) -> String {
        var text = String(decoding: data, as: UTF8.self)
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    /// The text block one attached text file contributes (Tauri's
    /// attachedFileBlock): the name with quotes made single, the body, and a
    /// visible marker when it was cut at `limit` characters.
    static func attachedBlock(name: String, text: String, limit: Int = maxTextChars) -> String {
        let cut = text.count > limit
        let body = cut ? String(text.prefix(limit)) : text
        let safeName = name.replacingOccurrences(of: "\"", with: "'")
        var lines = ["<attached-file name=\"\(safeName)\">", body]
        if cut { lines.append("[… truncated: the file continues past \(limit) characters]") }
        lines.append("</attached-file>")
        return lines.joined(separator: "\n")
    }

    /// The text PDFKit reads out of a PDF; nil for a scan or a broken file.
    static func pdfText(_ data: Data) -> String? {
        guard let text = PDFDocument(data: data)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}

/// The attached files, as their own folder under Application Support next to
/// the chats (never in the vault), as ChatImages. A message keeps only refs.
enum ChatFiles {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Chats/Files", isDirectory: true)
    }()

    /// Stores the file and returns what the message keeps of it.
    static func save(_ file: ChatFile) -> ChatFileRef? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stored = file.id.uuidString + "." + ChatFile.fileExtension(file.mediaType)
        guard (try? file.data.write(to: folder.appendingPathComponent(stored), options: .atomic)) != nil else { return nil }
        return ChatFileRef(file: stored, name: file.name, mediaType: file.mediaType)
    }

    static func data(_ ref: ChatFileRef) -> Data? {
        // A stored name is ours (a UUID and an extension): never a path that climbs out.
        guard !ref.file.contains("/") else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(ref.file))
    }

    static func remove(_ refs: [ChatFileRef]) {
        for ref in refs where !ref.file.contains("/") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(ref.file))
        }
    }

    /// A copy under the file's own name in the temporary folder, for Quick
    /// Look to title and open (the stored name is a UUID). Nil when gone.
    static func previewURL(_ ref: ChatFileRef) -> URL? {
        guard let bytes = data(ref) else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ChatFiles/" + ref.file, isDirectory: true)
        let name = ref.name.replacingOccurrences(of: "/", with: "_")
        let url = directory.appendingPathComponent(name.isEmpty ? ref.file : name)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard (try? bytes.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }
}

/// What a conversation's files add to a request, engine by engine.
enum ChatFileParts {
    enum Part: Equatable {
        /// Words for the model: an `<attached-file>` block, or a short note.
        case text(String)
        /// A PDF for an engine that reads documents.
        case pdf(name: String, data: Data)

        var words: String? {
            if case .text(let text) = self { text } else { nil }
        }
    }

    /// The most PDF bytes one request carries (the API caps near 32 MB and
    /// every turn resends them): the newest PDFs first, older ones become a note.
    static let pdfBudget = 20 * 1024 * 1024

    /// For each message of `history`, the parts its files contribute, in the
    /// order they were attached. `pdf` says whether the engine reads PDFs
    /// natively; otherwise a PDF becomes the text PDFKit finds in it.
    static func parts(_ history: [ChatMessage], pdf: Bool, textLimit: Int = ChatFile.maxTextChars) -> [[Part]] {
        var budget = pdfBudget
        var out = [[Part]](repeating: [], count: history.count)
        for index in history.indices.reversed() {
            var parts: [Part] = []
            for ref in history[index].files ?? [] {
                guard let data = ChatFiles.data(ref) else {
                    parts.append(.text("(attached file \(ref.name), no longer on this device)"))
                    continue
                }
                if ChatFile.isText(ref.mediaType) {
                    parts.append(.text(ChatFile.attachedBlock(name: ref.name, text: ChatFile.decode(data), limit: textLimit)))
                } else if pdf, data.count <= budget {
                    budget -= data.count
                    parts.append(.pdf(name: ref.name, data: data))
                } else if pdf {
                    parts.append(.text("(attached PDF \(ref.name), left out of this request: too many large files)"))
                } else if let text = ChatFile.pdfText(data) {
                    parts.append(.text(ChatFile.attachedBlock(name: ref.name, text: text, limit: textLimit)))
                } else {
                    parts.append(.text("(attached PDF \(ref.name): no readable text, it may be a scan)"))
                }
            }
            out[index] = parts
        }
        return out
    }
}
