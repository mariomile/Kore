import CryptoKit
import Foundation

// Attachments (PDFs, images, audio) in Kore Cloud, the wire side of Kore's
// file sync (apps/cloud/src/files.ts, packages/core/src/cloud/client.ts):
// each file's bytes are a blob named by its SHA-256 in the user's R2 bucket,
// and one row per path points at the blob it holds now.

/// One entry of the file feed; `hash == nil` is a deletion.
struct CloudFileChange: Decodable, Sendable {
    let path: String
    let hash: String?
    let size: Int
    let version: Int
    /// A deletion that is half of a move: where the file went (Worker 0.8.7).
    var movedTo: String? = nil
}

struct CloudFileChangePage: Decodable, Sendable {
    let changes: [CloudFileChange]
    let cursor: Int
    let more: Bool
}

/// Point `path` at a stored blob, or delete it (`hash == nil`).
struct CloudFileWrite: Encodable, Sendable {
    let path: String
    let hash: String?
    let size: Int
    var baseVersion: Int

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(path, forKey: .path)
        try c.encode(hash, forKey: .hash) // a deletion sends `null`
        try c.encode(size, forKey: .size)
        try c.encode(baseVersion, forKey: .baseVersion)
    }

    private enum CodingKeys: String, CodingKey { case path, hash, size, baseVersion }
}

enum CloudFileWriteResult: Decodable, Sendable {
    case ok(version: Int)
    case conflict(version: Int, hash: String?, size: Int)
    case rejected(reason: String)

    private enum CodingKeys: String, CodingKey { case status, version, hash, size, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .status) {
        case "ok": self = .ok(version: try c.decode(Int.self, forKey: .version))
        case "conflict":
            self = .conflict(version: try c.decode(Int.self, forKey: .version),
                             hash: try c.decodeIfPresent(String.self, forKey: .hash),
                             size: (try? c.decode(Int.self, forKey: .size)) ?? 0)
        default: self = .rejected(reason: (try? c.decode(String.self, forKey: .reason)) ?? "unknown")
        }
    }
}

struct CloudFilePushResult: Decodable, Sendable {
    let results: [CloudFileWriteResult]
    let paused: CloudPushResult.Paused?
}

/// The file rules Kore Cloud shares with the Mac (file-rules.ts, graph/paths.ts).
enum CloudFileRules {
    /// Largest attachment Kore Cloud stores; a larger file stays on the device.
    static let maxBytes = 95_000_000
    /// The Worker's own words for a file past it (apps/cloud/src/files.ts).
    static let tooLarge = "larger than Kore Cloud stores (95 MB)"

    /// Kore's attachment extensions (`ATTACHMENT_EXTENSIONS`, identical on every platform).
    static let extensions: Set<String> = [
        "3gp", "7z", "avif", "base", "bmp", "canvas", "csv", "doc", "docx", "epub", "flac", "gif", "gz", "heic",
        "htm", "html", "ics", "jpeg", "jpg", "json", "key", "log", "m4a", "mkv", "mov", "mp3", "mp4", "numbers",
        "odp", "ods", "odt", "ogg", "ogv", "pages", "pdf", "png", "ppt", "pptx", "rtf", "svg", "tar", "tif",
        "tiff", "tsv", "txt", "wav", "webm", "webp", "xls", "xlsx", "xml", "yaml", "yml", "zip",
    ]

    /// A visible, relative path with a supported attachment extension.
    static func isSyncedFilePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
              let name = path.split(separator: "/").last, let dot = name.lastIndex(of: "."), dot != name.index(before: name.endIndex)
        else { return false }
        let ext = name[name.index(after: dot)...]
        return ext != "md" && extensions.contains(String(ext).lowercased())
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension CloudClient {
    /// File writes after `since`, or nil while attachments are off on the
    /// Worker (503: no R2; 404: a Worker from before files).
    func fileChanges(since: Int, limit: Int = 200) async throws -> CloudFileChangePage? {
        let (data, response) = try await raw("/sync/files/changes?since=\(since)&limit=\(limit)")
        let path = "/sync/files/changes"
        if response.statusCode == 503 || response.statusCode == 404 { return nil }
        guard response.statusCode == 200 else { throw CloudError.http(response.statusCode, String(decoding: data.prefix(8000), as: UTF8.self), path: path) }
        return try JSONDecoder().decode(CloudFileChangePage.self, from: data)
    }

    /// Compare-and-swap file writes; every named blob is uploaded first.
    func pushFiles(_ writes: [CloudFileWrite], confirmDeletions: Bool) async throws -> CloudFilePushResult {
        struct Body: Encodable { let writes: [CloudFileWrite]; let confirmDeletions: Bool? }
        let body = try JSONEncoder().encode(Body(writes: writes, confirmDeletions: confirmDeletions ? true : nil))
        let (data, response) = try await raw("/sync/files/push", method: "POST", body: body, type: "application/json")
        let path = "/sync/files/push"
        guard response.statusCode == 200 else { throw CloudError.http(response.statusCode, String(decoding: data.prefix(8000), as: UTF8.self), path: path) }
        return try JSONDecoder().decode(CloudFilePushResult.self, from: data)
    }

    /// Stores a file's bytes under their SHA-256; one already stored is not sent again.
    func uploadBlob(_ hash: String, _ bytes: Data) async throws {
        let (_, stored) = try await raw("/sync/files/blob/\(hash)", method: "HEAD")
        if stored.statusCode == 200 { return }
        let (data, response) = try await raw("/sync/files/blob/\(hash)", method: "PUT", body: bytes, type: "application/octet-stream")
        let path = "/sync/files/blob"
        guard response.statusCode == 200 else { throw CloudError.http(response.statusCode, String(decoding: data.prefix(8000), as: UTF8.self), path: path) }
    }

    func downloadBlob(_ hash: String) async throws -> Data {
        let (data, response) = try await raw("/sync/files/blob/\(hash)")
        guard response.statusCode == 200 else { throw CloudError.http(response.statusCode, "", path: "/sync/files/blob") }
        return data
    }
}
