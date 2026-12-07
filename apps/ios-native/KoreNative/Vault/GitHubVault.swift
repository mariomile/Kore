import Compression
import Foundation

/// A repository named by `owner/name` or its GitHub address.
struct GitHubRepo: Equatable, Sendable {
    let owner: String
    let name: String

    var fullName: String { "\(owner)/\(name)" }

    /// What a person types into the repository field (Tauri's `parseRepoInput`).
    static func parse(_ input: String) -> GitHubRepo? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:https://github\.com/)?([\w.-]+)/([\w.-]+?)(?:\.git)?/?$"#
        guard let match = trimmed.firstMatch(of: try! Regex(pattern)),
              let owner = match.output[1].substring, let name = match.output[2].substring else { return nil }
        return GitHubRepo(owner: String(owner), name: String(name))
    }

    /// The prefilled "new fine-grained token" page: one repository, a year,
    /// Contents access (Tauri's `newSyncTokenUrl`).
    var tokenURL: URL {
        var parts = URLComponents(string: "https://github.com/settings/personal-access-tokens/new")!
        parts.queryItems = [
            URLQueryItem(name: "name", value: String("Kore sync \(name)".prefix(40))),
            URLQueryItem(name: "description", value: "Kore syncs this vault with \(name)."),
            URLQueryItem(name: "expires_in", value: "366"),
            URLQueryItem(name: "contents", value: "write"),
            URLQueryItem(name: "target_name", value: owner),
        ]
        return parts.url!
    }
}

/// Opening a vault that lives in a GitHub repository: the repository's files
/// come onto the iPhone as a vault. The prototype has no git, so this is one
/// download of the default branch (GitHub's tarball), not a clone: the vault
/// does not keep syncing with the repository afterwards.
enum GitHubVault {
    /// The repository is public: syncing there would publish every note, the
    /// private ones too. Asked once, not refused for good (Tauri's
    /// `PublicRepoRefusedError`).
    struct PublicRepo: Error { let fullName: String }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// `-KoreGitHubAPI http://localhost:8123` points the download at a stand-in
    /// server, for the harness.
    private static var api: URL {
        UserDefaults.standard.string(forKey: "KoreGitHubAPI").flatMap(URL.init(string:)) ?? URL(string: "https://api.github.com")!
    }

    private static func request(_ path: String, token: String) -> URLRequest {
        var request = URLRequest(url: api.appendingPathComponent(path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.timeoutInterval = 60
        return request
    }

    private static func check(_ response: URLResponse?, repo: GitHubRepo) throws {
        guard let http = response as? HTTPURLResponse else { throw Failure(message: "GitHub didn’t answer. Check your connection.") }
        switch http.statusCode {
        case 200..<300: return
        case 401: throw Failure(message: "GitHub didn’t accept that token.")
        case 403: throw Failure(message: "That token can’t read \(repo.fullName), or GitHub is limiting requests. Try again in a moment.")
        case 404: throw Failure(message: "Couldn’t find \(repo.fullName). Check the name, and that the token reaches it.")
        default: throw Failure(message: "GitHub answered \(http.statusCode).")
        }
    }

    /// Downloads the repository into `root` (an empty folder).
    static func download(_ repo: GitHubRepo, token: String, allowPublic: Bool, into root: URL) async throws {
        struct Info: Decodable { let `private`: Bool; let full_name: String }
        do {
            let (data, response) = try await URLSession.shared.data(for: request("repos/\(repo.owner)/\(repo.name)", token: token))
            try check(response, repo: repo)
            let info = try JSONDecoder().decode(Info.self, from: data)
            if !info.private, !allowPublic { throw PublicRepo(fullName: info.full_name) }

            let (file, tarball) = try await URLSession.shared.download(for: request("repos/\(repo.owner)/\(repo.name)/tarball", token: token))
            defer { try? FileManager.default.removeItem(at: file) }
            try check(tarball, repo: repo)
            try await Task.detached(priority: .userInitiated) { try untar(file, into: root) }.value
        } catch let error as URLError {
            throw Failure(message: error.code == .notConnectedToInternet ? "You’re offline." : "Couldn’t reach GitHub: \(error.localizedDescription)")
        }
    }

    // MARK: Tarball

    /// Gunzips `file` and writes the archive's files under `root`, without the
    /// archive's first folder (GitHub wraps everything in `owner-repo-sha/`).
    /// Streamed: the vault is never held in memory whole.
    static func untar(_ file: URL, into root: URL) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let extractor = TarExtractor(root: root)
        let head = try input.read(upToCount: 4096) ?? Data()
        let skip = try gzipHeaderLength(head)

        let scratch = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { scratch.deallocate() }
        var stream = compression_stream(dst_ptr: scratch, dst_size: 0, src_ptr: UnsafePointer(scratch), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw Failure(message: "Couldn’t unpack the download.")
        }
        defer { compression_stream_destroy(&stream) }

        var out = [UInt8](repeating: 0, count: 1 << 16)
        var chunk = head.dropFirst(skip)
        var ended = false
        while !ended {
            let last = chunk.isEmpty
            var failure: Error?
            chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                stream.src_ptr = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(scratch)
                stream.src_size = raw.count
                while true {
                    let status = out.withUnsafeMutableBufferPointer { buffer -> compression_status in
                        stream.dst_ptr = buffer.baseAddress!
                        stream.dst_size = buffer.count
                        return compression_stream_process(&stream, last ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                    }
                    let produced = out.count - stream.dst_size
                    if produced > 0 {
                        do { try extractor.feed(Data(out[0..<produced])) } catch { failure = error; return }
                    }
                    if status == COMPRESSION_STATUS_END { ended = true; return }
                    if status == COMPRESSION_STATUS_ERROR { failure = Failure(message: "The download isn’t a valid archive."); return }
                    if stream.src_size == 0 && stream.dst_size > 0 { return }
                }
            }
            if let failure { throw failure }
            if ended { break }
            if last { throw Failure(message: "The download ended too soon.") }
            chunk = (try input.read(upToCount: 1 << 16)) ?? Data()
        }
        try extractor.finish()
    }

    /// Bytes of the gzip header to skip before the deflate stream.
    private static func gzipHeaderLength(_ data: Data) throws -> Int {
        let bytes = [UInt8](data)
        guard bytes.count >= 10, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else {
            throw Failure(message: "The download isn’t a valid archive.")
        }
        let flags = bytes[3]
        var at = 10
        if flags & 4 != 0, at + 2 <= bytes.count { at += 2 + Int(bytes[at]) + Int(bytes[at + 1]) << 8 }
        for bit: UInt8 in [8, 16] where flags & bit != 0 {
            while at < bytes.count, bytes[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 2 != 0 { at += 2 }
        guard at <= bytes.count else { throw Failure(message: "The download isn’t a valid archive.") }
        return at
    }
}

/// Writes a tar stream's files under a folder as the bytes arrive. Reads the
/// ustar and pax forms GitHub writes (long names in a pax `path` record).
private final class TarExtractor {
    private enum State {
        case header
        case file(FileHandle?, remaining: Int, padding: Int)
        /// A pax or GNU long-name entry: its text names the next entry.
        case meta(kind: UInt8, remaining: Int, padding: Int, text: Data)
        case skip(Int)
    }

    private let root: URL
    private var state = State.header
    private var buffer = Data()
    private var longName: String?

    init(root: URL) { self.root = root }

    func feed(_ data: Data) throws {
        buffer.append(data)
        while try step() {}
    }

    func finish() throws {
        if case .file(let handle, _, _) = state { try handle?.close() }
    }

    /// Takes the next `count` bytes off the buffer.
    private func take(_ count: Int) -> Data {
        let taken = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return taken
    }

    /// One move of the state machine; false when it needs more bytes.
    private func step() throws -> Bool {
        switch state {
        case .header:
            guard buffer.count >= 512 else { return false }
            let block = [UInt8](take(512))
            guard block.contains(where: { $0 != 0 }) else { return true }
            let size = Self.octal(block[124..<136])
            let kind = block[156]
            var name = Self.string(block[0..<100])
            if block[257..<262] == [0x75, 0x73, 0x74, 0x61, 0x72] {
                let prefix = Self.string(block[345..<500])
                if !prefix.isEmpty { name = prefix + "/" + name }
            }
            let padding = (512 - size % 512) % 512
            switch kind {
            case UInt8(ascii: "x"), UInt8(ascii: "L"):
                state = .meta(kind: kind, remaining: size, padding: padding, text: Data())
            case UInt8(ascii: "0"), 0:
                let target = longName ?? name
                longName = nil
                state = .file(try open(target), remaining: size, padding: padding)
            case UInt8(ascii: "5"):
                let target = longName ?? name
                longName = nil
                if let url = destination(target) { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
                state = .skip(size + padding)
            default:
                longName = nil
                state = .skip(size + padding)
            }
            return true
        case .file(let handle, let remaining, let padding):
            guard remaining > 0 else {
                try handle?.close()
                state = .skip(padding)
                return true
            }
            guard !buffer.isEmpty else { return false }
            let piece = take(min(remaining, buffer.count))
            try handle?.write(contentsOf: piece)
            state = .file(handle, remaining: remaining - piece.count, padding: padding)
            return true
        case .meta(let kind, let remaining, let padding, var text):
            guard remaining > 0 else {
                if let name = Self.longName(kind: kind, text: text) { longName = name }
                state = .skip(padding)
                return true
            }
            guard !buffer.isEmpty else { return false }
            let piece = take(min(remaining, buffer.count))
            text.append(piece)
            state = .meta(kind: kind, remaining: remaining - piece.count, padding: padding, text: text)
            return true
        case .skip(let remaining):
            guard remaining > 0 else {
                state = .header
                return true
            }
            guard !buffer.isEmpty else { return false }
            let piece = take(min(remaining, buffer.count))
            state = .skip(remaining - piece.count)
            return true
        }
    }

    /// Where an entry goes: under `root`, without the archive's first folder.
    /// Nil for the folder itself and for any path that tries to leave `root`.
    private func destination(_ entry: String) -> URL? {
        let parts = entry.split(separator: "/", omittingEmptySubsequences: true).dropFirst()
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        return parts.reduce(root) { $0.appendingPathComponent(String($1)) }
    }

    private func open(_ entry: String) throws -> FileHandle? {
        guard let url = destination(entry) else { return nil }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw GitHubVault.Failure(message: "Couldn’t write \(url.lastPathComponent).")
        }
        return try FileHandle(forWritingTo: url)
    }

    private static func string(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func octal(_ bytes: ArraySlice<UInt8>) -> Int {
        Int(string(bytes).trimmingCharacters(in: .whitespaces), radix: 8) ?? 0
    }

    /// `path` from a pax record block (`<length> path=<name>\n`), or the GNU long name.
    private static func longName(kind: UInt8, text: Data) -> String? {
        if kind == UInt8(ascii: "L") { return String(decoding: text.prefix { $0 != 0 }, as: UTF8.self) }
        var rest = text[...]
        while !rest.isEmpty {
            guard let space = rest.firstIndex(of: 0x20), let length = Int(String(decoding: rest[rest.startIndex..<space], as: UTF8.self)),
                  length > 0, length <= rest.count else { return nil }
            let record = rest.prefix(length)
            let body = String(decoding: record[record.index(after: space)...], as: UTF8.self).trimmingCharacters(in: .newlines)
            if body.hasPrefix("path=") { return String(body.dropFirst(5)) }
            rest = rest.dropFirst(length)
        }
        return nil
    }
}
